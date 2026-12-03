#!/usr/bin/env python3
"""Bloque 8, FASE 1 en Staging: respaldo y comprobaciones de SOLO LECTURA.

No escribe nada en la base. Todas las sesiones se abren con
default_transaction_read_only=on y además en transacciones READ ONLY.

Hace, en este orden:
  1. Historial: lee supabase_migrations.schema_migrations y lo compara con las
     51 versiones esperadas de Producción (las del repositorio menos las 5 que
     Producción no tiene y menos las 3 del lote).
  2. Respaldo completo: pg_dump --format=custom (instantánea REPEATABLE READ READ
     ONLY propia de pg_dump) y pg_dumpall --roles-only --no-role-passwords.
     Comprueba la tabla de contenidos con pg_restore --list.
  3. Comprobaciones «antes»: supabase/recuperacion/bloque8_comprobaciones_solo_lectura.sql.
  4. Huellas SHA-256 de todo y manifest.json.

Conexión: variable de entorno URL_STAGING (postgresql://...). Nunca se imprime,
no se escribe en disco y no viaja en la línea de órdenes: se descompone en
PGHOST, PGPORT, PGUSER, PGPASSWORD, PGDATABASE y PGSSLMODE para los procesos hijos.
Los mensajes de error se guardan en la carpeta privada con host, usuario y
contraseña sustituidos.

Destino (fuera del repositorio, permisos 0700):
  ~/RespaldosPrivados/Cercly/STAGING/<UTC>-bloque8-fase1/

Uso: python3 scripts/sql_local_pg/bloque8_fase1_staging.py
"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

RAIZ = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from generar_plan_bloque8 import ESPERADAS_PRODUCCION, FUERA_DE_PRODUCCION, LOTE  # noqa: E402

COMPROBACIONES = RAIZ / "supabase" / "recuperacion" / "bloque8_comprobaciones_solo_lectura.sql"
TOC_OBLIGATORIO = (
    "TABLE DATA auth users",
    "TABLE DATA public establecimientos",
    "TABLE DATA public promociones",
    "TABLE DATA supabase_migrations schema_migrations",
)


def entorno_conexion() -> tuple[dict[str, str], list[str]]:
    url = os.environ.get("URL_STAGING", "")
    if not url:
        sys.exit("Falta la variable de entorno URL_STAGING.")
    partes = urlsplit(url)
    if partes.scheme not in ("postgres", "postgresql") or not partes.hostname:
        sys.exit("URL_STAGING no es una URI postgresql:// válida (no se muestra).")
    entorno = {k: v for k, v in os.environ.items() if not k.startswith("PG") and k != "URL_STAGING"}
    entorno.update(
        PGHOST=partes.hostname,
        PGPORT=str(partes.port or 5432),
        PGUSER=unquote(partes.username or "postgres"),
        PGDATABASE=unquote(partes.path.lstrip("/") or "postgres"),
        PGSSLMODE=parse_qs(partes.query).get("sslmode", ["require"])[0],
        PGAPPNAME="cercly-bloque8-fase1-solo-lectura",
        PGOPTIONS="-c default_transaction_read_only=on",
        PGCONNECT_TIMEOUT="20",
    )
    if partes.password:
        entorno["PGPASSWORD"] = unquote(partes.password)
    # Textos que nunca deben aparecer en lo que se guarda o se muestra.
    sensibles = [s for s in (url, partes.hostname, partes.password and unquote(partes.password),
                             partes.username and unquote(partes.username)) if s]
    return entorno, sorted(set(sensibles), key=len, reverse=True)


def tapar(texto: str, sensibles: list[str]) -> str:
    for s in sensibles:
        texto = texto.replace(s, "<oculto>")
    return texto


def sha256(ruta: Path) -> str:
    with ruta.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def esperadas() -> list[str]:
    versiones = sorted(p.name.split("_", 1)[0] for p in (RAIZ / "supabase" / "migrations").glob("*.sql"))
    lista = [v for v in versiones if v not in FUERA_DE_PRODUCCION and v not in LOTE]
    if len(lista) != ESPERADAS_PRODUCCION:
        sys.exit(f"El repositorio no da {ESPERADAS_PRODUCCION} versiones esperadas.")
    return lista


def main() -> None:
    os.umask(0o077)
    entorno, sensibles = entorno_conexion()
    # CERCLY_RESPALDO_BASE solo para la prueba local del propio script.
    base = Path(os.environ.get("CERCLY_RESPALDO_BASE") or Path.home() / "RespaldosPrivados" / "Cercly" / "STAGING")
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(base, 0o700)
    carpeta = base / (time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-bloque8-fase1")
    carpeta.mkdir(mode=0o700)
    informe: dict[str, object] = {"carpeta": str(carpeta), "escrituras_en_staging": "ninguna (solo lectura)"}

    def ejecutar(nombre: str, args: list[str], *, salida: Path | None = None, entrada: Path | None = None,
                 limite: int = 1800) -> bool:
        err = carpeta / f"{nombre}.stderr"
        with (salida.open("xb") if salida else open(os.devnull, "wb")) as out, \
             (entrada.open("rb") if entrada else open(os.devnull, "rb")) as inp:
            r = subprocess.run(args, env=entorno, stdin=inp, stdout=out, stderr=subprocess.PIPE, timeout=limite)
        err.write_text(tapar(r.stderr.decode("utf-8", "replace"), sensibles))
        if salida and salida.exists():
            # pg_dump no escribe la conexión, pero se revisa por si acaso.
            if salida.suffix in (".txt", ".sql") and any(s in salida.read_text("utf-8", "replace") for s in sensibles):
                salida.write_text(tapar(salida.read_text("utf-8", "replace"), sensibles))
        return r.returncode == 0

    # 1. Historial --------------------------------------------------------------
    historial = carpeta / "historial.txt"
    ok = ejecutar("historial", ["psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1", "-c",
                                "begin read only; select version from supabase_migrations.schema_migrations "
                                "order by version; rollback;"], salida=historial)
    if not ok:
        informe["historial"] = "ERROR (ver historial.stderr)"
        versiones: list[str] = []
    else:
        versiones = [l.strip() for l in historial.read_text().splitlines() if l.strip()]
        esperado = esperadas()
        informe["historial"] = {
            "total": len(versiones),
            "coincide_exactamente_con_las_51": versiones == esperado,
            "faltan": [v for v in esperado if v not in versiones],
            "sobran": [v for v in versiones if v not in esperado],
            "ultima": versiones[-1] if versiones else None,
        }

    # 2. Respaldo ---------------------------------------------------------------
    volcado = carpeta / "staging-database.dump"
    informe["pg_dump"] = "PASS" if ejecutar("pg_dump", ["pg_dump", "-w", "--format=custom"], salida=volcado) else "ERROR"
    roles = carpeta / "staging-roles-no-passwords.sql"
    informe["pg_dumpall_roles"] = "PASS" if ejecutar(
        "pg_dumpall_roles", ["pg_dumpall", "-w", "--roles-only", "--no-role-passwords"], salida=roles) else "ERROR"
    if informe["pg_dump"] == "PASS":
        toc = carpeta / "staging-database.toc.txt"
        ejecutar("toc", ["pg_restore", "--list", str(volcado)], salida=toc)
        listado = toc.read_text("utf-8", "replace")
        informe["toc"] = {
            "entradas": sum(1 for l in listado.splitlines() if l and not l.startswith(";")),
            "table_data": sum(1 for l in listado.splitlines() if " TABLE DATA " in l),
            "faltan_obligatorias": [n for n in TOC_OBLIGATORIO if n not in listado],
        }

    # 3. Comprobaciones «antes» -------------------------------------------------
    antes = carpeta / "comprobaciones-antes.txt"
    informe["comprobaciones_antes"] = "PASS" if ejecutar(
        "comprobaciones_antes", ["psql", "-X", "-w", "-v", "fase=antes", "-f", str(COMPROBACIONES)],
        salida=antes, limite=300) else "ERROR"

    # 4. Huellas ----------------------------------------------------------------
    archivos = sorted(p for p in carpeta.iterdir() if p.is_file() and p.name != "manifest.json")
    informe["sha256"] = {p.name: sha256(p) for p in archivos}
    informe["bytes"] = {p.name: p.stat().st_size for p in archivos}
    (carpeta / "manifest.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False) + "\n")
    informe["manifest_sha256"] = sha256(carpeta / "manifest.json")
    print(json.dumps(informe, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
