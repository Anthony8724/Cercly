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
import re
import shutil
import os
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote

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


PRODUCCION_REF = "aimubazregckmjchnszf"
# Misma imagen local que scripts/sql_local_pg/suites_supabase_pg17.sh (PostgreSQL 17.11).
IMAGEN_PG = "public.ecr.aws/supabase/postgres@sha256:0450166354dc9c1d25f0322ac8b580774d4fb0184d2b087f6e4fe9499c66cf53"


class ErrorSeguro(Exception):
    """Error cuyo mensaje nunca contiene valores de la conexión."""


def _partes_url(url: str) -> dict[str, str]:
    """Análisis manual de postgresql://usuario:clave@host:puerto/base?consulta.

    urllib rechaza contraseñas con corchetes y su traza mostraría el host; aquí
    cualquier fallo se convierte en ErrorSeguro sin valores.
    """
    try:
        esquema, separador, resto = url.partition("://")
        if not separador or esquema not in ("postgres", "postgresql"):
            raise ErrorSeguro("URL_STAGING no es una URI postgresql://")
        autoridad, _, ruta = resto.partition("/")
        base, _, consulta = ruta.partition("?")
        userinfo, arroba, hostport = autoridad.rpartition("@")
        if not arroba:
            raise ErrorSeguro("URL_STAGING no tiene usuario")
        usuario, _, clave = userinfo.partition(":")
        host, dos_puntos, puerto = hostport.rpartition(":")
        if not dos_puntos:
            host, puerto = hostport, "5432"
        if not host or not puerto.isdigit():
            raise ErrorSeguro("URL_STAGING sin host o puerto válidos")
        parametros = dict(par.partition("=")[::2] for par in consulta.split("&") if par)
        return {"usuario": unquote(usuario), "clave": unquote(clave), "host": host, "puerto": puerto,
                "base": unquote(base) or "postgres", "sslmode": parametros.get("sslmode", "require")}
    except ErrorSeguro:
        raise
    except Exception:  # noqa: BLE001 - nunca propagar trazas con valores
        raise ErrorSeguro("URL_STAGING no se pudo analizar") from None


def ref_de_base(partes: dict[str, str]) -> str | None:
    m = re.fullmatch(r"db\.([a-z0-9]{20})\.supabase\.co", partes["host"])
    if m:
        return m.group(1)
    m = re.fullmatch(r"postgres\.([a-z0-9]{20})", partes["usuario"])
    return m.group(1) if m else None


def ref_de_api(url: str) -> str | None:
    m = re.fullmatch(r"https://([a-z0-9]{20})\.supabase\.co/?", url)
    return m.group(1) if m else None


def guardas_de_entorno() -> list[str]:
    """Guardas previas a cualquier conexión. Devuelve líneas sin valores."""
    url = os.environ.get("URL_STAGING", "")
    api = os.environ.get("SUPABASE_URL_STAGING", "")
    if not url or not api:
        raise ErrorSeguro("Faltan URL_STAGING o SUPABASE_URL_STAGING")
    if PRODUCCION_REF in url or PRODUCCION_REF in api:
        raise ErrorSeguro("ABORTADO: una variable apunta a Producción")
    partes = _partes_url(url)
    rb, ra = ref_de_base(partes), ref_de_api(api)
    if not rb or not ra:
        raise ErrorSeguro("No se reconoce el ref de alguna de las dos variables")
    if rb != ra:
        raise ErrorSeguro("ABORTADO: los ref de URL_STAGING y SUPABASE_URL_STAGING no coinciden")
    return ["Producción: ninguna variable la contiene", "Ref de base y de API: coinciden"]


def entorno_conexion() -> tuple[dict[str, str], list[str]]:
    url = os.environ.get("URL_STAGING", "")
    partes = _partes_url(url)
    entorno = {k: v for k, v in os.environ.items()
               if not k.startswith("PG") and k not in ("URL_STAGING", "CERCLY_RESPALDO_FRASE",
                                                       "SUPABASE_ANON_KEY_STAGING")}
    entorno.update(
        PGHOST=partes["host"],
        PGPORT=partes["puerto"],
        PGUSER=partes["usuario"] or "postgres",
        PGDATABASE=partes["base"],
        PGSSLMODE=partes["sslmode"],
        PGAPPNAME="cercly-bloque8-fase1-solo-lectura",
        PGOPTIONS="-c default_transaction_read_only=on",
        PGCONNECT_TIMEOUT="20",
    )
    if partes["clave"]:
        entorno["PGPASSWORD"] = partes["clave"]
    sensibles = [s for s in (url, partes["host"], partes["clave"], partes["usuario"],
                             os.environ.get("SUPABASE_URL_STAGING", ""),
                             os.environ.get("SUPABASE_ANON_KEY_STAGING", ""),
                             os.environ.get("CERCLY_RESPALDO_FRASE", "")) if s]
    ref = ref_de_base(partes)
    if ref:
        sensibles.append(ref)
    return entorno, sorted(set(sensibles), key=len, reverse=True)


def tapar(texto: str, sensibles: list[str]) -> str:
    for s in sensibles:
        texto = texto.replace(s, "<oculto>")
    # Direcciones IP resueltas del host (los mensajes de libpq las incluyen).
    return re.sub(r"\b\d{1,3}(?:\.\d{1,3}){3}\b", "<ip>", texto)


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
    try:
        for linea in guardas_de_entorno():
            print(linea, flush=True)
        entorno, sensibles = entorno_conexion()
    except ErrorSeguro as e:
        sys.exit(str(e))
    frase = os.environ.get("CERCLY_RESPALDO_FRASE", "")
    if not frase:
        sys.exit("Falta CERCLY_RESPALDO_FRASE.")
    # CERCLY_RESPALDO_BASE solo para la prueba local del propio script.
    base = Path(os.environ.get("CERCLY_RESPALDO_BASE") or Path.home() / "RespaldosPrivados" / "Cercly" / "STAGING")
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(base, 0o700)
    carpeta = base / (time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-bloque8-fase1")
    carpeta.mkdir(mode=0o700)
    informe: dict[str, object] = {"carpeta": str(carpeta), "escrituras_en_staging": "ninguna (solo lectura)"}

    def ejecutar(nombre: str, args: list[str], *, salida: Path | None = None, entrada: bytes | None = None,
                 limite: int = 1800, env: dict[str, str] | None = None) -> bool:
        with (salida.open("xb") if salida else open(os.devnull, "wb")) as out:
            r = subprocess.run(args, env=env or entorno, input=entrada if entrada is not None else b"",
                               stdout=out, stderr=subprocess.PIPE, timeout=limite)
        (carpeta / f"{nombre}.stderr").write_text(tapar(r.stderr.decode("utf-8", "replace"), sensibles))
        if salida and salida.suffix in (".txt", ".sql", ".json") and salida.exists():
            texto = salida.read_text("utf-8", "replace")
            if any(x in texto for x in sensibles):
                salida.write_text(tapar(texto, sensibles))
        return r.returncode == 0

    def terminar(motivo: str) -> None:
        informe["detenido"] = motivo
        (carpeta / "manifest.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False) + "\n")
        print(json.dumps(informe, indent=2, ensure_ascii=False))
        sys.exit(1)

    # 0. Versión del servidor (misma conexión de solo lectura) -------------------
    # El volcado usa el pg_dump de la imagen supabase/postgres local (17.11) en un
    # contenedor efímero; solo se continúa si el servidor es 17.x.
    imagen = os.environ.get("CERCLY_PG_IMAGEN", IMAGEN_PG)
    vd = subprocess.run(["podman", "--remote=false", "run", "--rm", "--pull=never", "--network", "none",
                         "--entrypoint", "pg_dump", imagen, "--version"], capture_output=True, text=True)
    m = re.search(r"(\d+)\.(\d+)", vd.stdout)
    if vd.returncode or not m:
        terminar("no se pudo leer la versión de pg_dump de la imagen local")
    mayor_pg_dump = int(m.group(1))
    servidor = carpeta / "servidor.txt"
    if not ejecutar("servidor", ["psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1",
                                 "-c", "begin read only", "-c", "show server_version",
                                 "-c", "show transaction_read_only", "-c", "rollback"],
                    salida=servidor, limite=60):
        informe["conexion"] = "ERROR: " + (carpeta / "servidor.stderr").read_text().strip()[:300]
        terminar("no se pudo conectar en solo lectura (un único intento; no se reintenta)")
    lineas = [l.strip() for l in servidor.read_text().splitlines() if l.strip()]
    version_servidor, solo_lectura = lineas[0], lineas[1]
    mayor_servidor = int(re.match(r"(\d+)", version_servidor).group(1))
    informe["version"] = {"servidor": version_servidor, "pg_dump_contenedor": vd.stdout.strip(),
                          "mayor_servidor": mayor_servidor, "mayor_pg_dump": mayor_pg_dump,
                          "sesion_solo_lectura": solo_lectura}
    if solo_lectura != "on":
        terminar("la sesión no quedó en solo lectura")
    if mayor_servidor != 17:
        terminar("el servidor no es 17.x: autorizado solo el pg_dump 17 de la imagen local")
    if mayor_pg_dump != mayor_servidor:
        terminar("la versión mayor de pg_dump no coincide con la del servidor")

    def volcar_en_contenedor(nombre: str, programa: str, argumentos: list[str]) -> bool:
        """pg_dump/pg_dumpall 17 en un contenedor efímero.

        - --rm y red de salida solo durante este proceso;
        - la conexión llega por variables PG* con «-e NOMBRE» sin valor (podman
          las toma de su propio entorno): nada visible en ps ni en la salida;
        - solo se monta la carpeta privada del respaldo;
        - sistema de archivos de solo lectura, sin capacidades.
        """
        variables = ["PGHOST", "PGPORT", "PGUSER", "PGPASSWORD", "PGDATABASE", "PGSSLMODE",
                     "PGAPPNAME", "PGOPTIONS", "PGCONNECT_TIMEOUT"]
        args = ["podman", "--remote=false", "run", "--rm", "--pull=never",
                "--read-only", "--tmpfs", "/tmp", "--cap-drop", "all",
                "--security-opt", "no-new-privileges", "--user", "0:0",
                "-v", f"{carpeta}:/respaldo:Z", "--entrypoint", programa]
        if os.environ.get("CERCLY_RESPALDO_BASE") and os.environ.get("CERCLY_PRUEBA_RED_HOST") == "1":
            args += ["--network", "host"]  # solo prueba local: alcanzar 127.0.0.1 del anfitrión
        for v in variables:
            if v in entorno:
                args += ["-e", v]
        args += [imagen, "-w", *argumentos]
        return ejecutar(nombre, args, limite=3600)

    # 1. Historial --------------------------------------------------------------
    historial = carpeta / "historial.txt"
    if not ejecutar("historial", ["psql", "-X", "-w", "-qAt", "-v", "ON_ERROR_STOP=1", "-c",
                                  "begin read only; select version from supabase_migrations.schema_migrations "
                                  "order by version; rollback;"], salida=historial):
        informe["historial"] = "ERROR (ver historial.stderr)"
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
    roles = carpeta / "staging-roles-no-passwords.sql"
    informe["pg_dump"] = "PASS" if volcar_en_contenedor(
        "pg_dump", "pg_dump", ["--format=custom", "--file=/respaldo/" + volcado.name]) else "ERROR"
    informe["pg_dumpall_roles"] = "PASS" if volcar_en_contenedor(
        "pg_dumpall_roles", "pg_dumpall", ["--roles-only", "--no-role-passwords",
                                           "--file=/respaldo/" + roles.name]) else "ERROR"
    for f in (volcado, roles):
        if f.exists():
            os.chmod(f, 0o600)
    listado = ""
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

    # 4. Prueba HTTP de esquemas expuestos ---------------------------------------
    http = carpeta / "esquemas-http.txt"
    env_http = {k: v for k, v in os.environ.items() if k not in ("URL_STAGING", "CERCLY_RESPALDO_FRASE")
                and not k.startswith("PG")}
    ok_http = ejecutar("esquemas_http", [str(Path(__file__).with_name("bloque8_esquemas_expuestos_http.sh"))],
                       salida=http, limite=60, env=env_http)
    informe["esquemas_http"] = {"veredicto": "PGRST106: no expuesto" if ok_http else "NO DESPLEGAR",
                                "salida": http.read_text("utf-8", "replace").strip().splitlines()}

    # 5. Cifrado, verificación y borrado seguro ----------------------------------
    sin_cifrar = [f for f in (volcado, roles) if f.exists() and f.stat().st_size > 0]
    informe["sha256_sin_cifrar"] = {f.name: sha256(f) for f in sin_cifrar}
    cifrados: dict[str, str] = {}
    (carpeta / ".gnupg").mkdir(mode=0o700, exist_ok=True)
    env_gpg = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(Path.home()),
               "GNUPGHOME": str(carpeta / ".gnupg"), "LANG": "C.UTF-8"}
    verificados = True
    for f in sin_cifrar:
        destino = f.with_name(f.name + ".gpg")
        if not ejecutar(f"gpg_{f.stem}", ["gpg", "--batch", "--no-tty", "--pinentry-mode", "loopback",
                                          "--no-symkey-cache", "--passphrase-fd", "0", "--symmetric",
                                          "--cipher-algo", "AES256", "--output", str(destino), str(f)],
                        entrada=frase.encode() + b"\n", env=env_gpg):
            verificados = False
            continue
        prueba = f.with_name(f.name + ".verificacion")
        ok = ejecutar(f"gpg_verificar_{f.stem}", ["gpg", "--batch", "--no-tty", "--pinentry-mode", "loopback",
                                                  "--no-symkey-cache", "--passphrase-fd", "0", "--decrypt",
                                                  "--output", str(prueba), str(destino)],
                      entrada=frase.encode() + b"\n", env=env_gpg)
        ok = ok and sha256(prueba) == informe["sha256_sin_cifrar"][f.name]
        if ok and f is volcado:
            ok = ejecutar("toc_descifrado", ["pg_restore", "--list", str(prueba)]) and bool(listado)
        verificados = verificados and ok
        cifrados[destino.name] = sha256(destino)
        subprocess.run(["shred", "-u", "-z", str(prueba)], check=False)
    informe["sha256_cifrados"] = cifrados
    informe["descifrado_y_toc_verificados"] = verificados
    if verificados and len(cifrados) == len(sin_cifrar):
        for f in sin_cifrar:
            subprocess.run(["shred", "-u", "-z", str(f)], check=True)
        informe["volcados_sin_cifrar"] = "borrados con shred tras verificar"
    else:
        informe["volcados_sin_cifrar"] = "CONSERVADOS: la verificación falló"
    shutil.rmtree(carpeta / ".gnupg", ignore_errors=True)

    # 6. Huellas ----------------------------------------------------------------
    archivos = sorted(p for p in carpeta.iterdir() if p.is_file() and p.name != "manifest.json")
    informe["sha256"] = {p.name: sha256(p) for p in archivos}
    informe["bytes"] = {p.name: p.stat().st_size for p in archivos}
    (carpeta / "manifest.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False) + "\n")
    informe["manifest_sha256"] = sha256(carpeta / "manifest.json")
    print(json.dumps(informe, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
