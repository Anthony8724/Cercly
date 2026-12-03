#!/usr/bin/env python3
"""Bloque 8, FASES 2a (41 -> 51) y 2b (51 -> 54) en Staging. Requiere autorización expresa.

Cada paso se detiene ante cualquier diferencia o error, sin reintentar, sin reversión
y sin migration repair:

  0. Guardas de entorno (ref de Producción, refs coincidentes) y versión del servidor.
     Un único intento de conexión: si falla, se detiene.
  1. Solo lectura: historial exactamente igual a las 41 y comprobaciones «antes»
     comparadas con las de la fase 1 (sin el tamaño en disco, que no es un dato pedido).
  2. Fase 2a: plan 41 -> 51 regenerado, con la huella del ensayo; una transacción.
  3. Comprobaciones tras 2a comparadas con las del ensayo, más los objetos del lote 1.0.3.
  4. Solo si todo coincide, fase 2b: plan 51 -> 54 con la huella del ensayo.
  5. Comprobaciones «despues» comparadas con el ensayo, prueba HTTP de esquemas
     expuestos y vacuum (analyze) fuera de la transacción.
  6. Rendimiento en SOLO LECTURA como anon (EXPLAIN ANALYZE con el volumen real).

La conexión sale de URL_STAGING y va a psql en variables PG* (nunca en la línea de
órdenes ni en archivos). Toda salida pasa por tapar().

Uso: python3 scripts/sql_local_pg/bloque8_fase2_staging.py CARPETA_FASE1 CARPETA_ENSAYO
"""

from __future__ import annotations

import io
import json
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bloque8_fase1_staging import (COMPROBACIONES, RAIZ, ErrorSeguro, entorno_conexion,  # noqa: E402
                                   guardas_de_entorno, sha256, tapar)
from generar_plan_staging_41_51 import prior as VERSIONES_41  # noqa: E402

HUELLA_2A = "ac8c9e811685a109e0fcdfc39cb76957d2bf8a91c742a2483e32fbd8f7769552"
HUELLA_2B = "1220742e24b90ac8c7e8ce065d355feb125831c78782e6d97edd34a15c5c3f80"
HTTP = RAIZ / "scripts" / "sql_local_pg" / "bloque8_esquemas_expuestos_http.sh"

OBJETOS_103 = """
begin read only;
select
  (select count(*) from pg_extension where extname in ('btree_gist', 'pg_cron')) as extensiones_2a,
  to_regnamespace('cercly_comercial_privado') is not null as esquema_comercial,
  to_regnamespace('cercly_difusion_privado') is null as sin_difusion,
  to_regprocedure('public.cercly_actualizacion_103()') is not null as barreras_103,
  to_regprocedure('public.admin_usuarios_activos_detalle(integer,integer,integer)') is not null as admin_detalle,
  (select count(*) from cron.job where jobname = 'cercly-retencion-metricas') as trabajo_cron,
  (select count(*) from cron.job) as trabajos_cron_total;
rollback;
"""

CONSULTAS_RENDIMIENTO = [
    ("v2 «farmacia» con ubicación (Tulcán)", "public.buscar_establecimientos_v2('farmacia', 0.812, -77.717)"),
    ("v2 «farmacia» sin ubicación", "public.buscar_establecimientos_v2('farmacia')"),
    ("v2 «hamburguesas» con ubicación", "public.buscar_establecimientos_v2('hamburguesas', 0.812, -77.717)"),
    ("v2 «Hamburgesa» (error ortográfico)", "public.buscar_establecimientos_v2('Hamburgesa', 0.812, -77.717)"),
    ("v2 «cortarme el pelo»", "public.buscar_establecimientos_v2('cortarme el pelo', 0.812, -77.717)"),
    ("v2 «xyzzyqq» sin resultados", "public.buscar_establecimientos_v2('xyzzyqq')"),
    ("v2 listado sin texto, 5 km", "public.buscar_establecimientos_v2('', 0.812, -77.717, 5000)"),
    ("v2 listado sin texto ni ubicación", "public.buscar_establecimientos_v2('')"),
    ("antiguo cercanos «hamburguesa» 5 km",
     "public.buscar_establecimientos_cercanos(0.812, -77.717, 5000, null, null, false, 'hamburguesa', 20, 0)"),
    ("sugerencias «far»", "public.sugerencias_busqueda('far')"),
]
REPETICIONES = 7


def normalizar(texto: str) -> list[str]:
    """Líneas comparables: sin etiquetas de orden, sin tamaños en disco y con espacios unificados."""
    lineas = []
    for linea in texto.splitlines():
        linea = re.sub(r"\s+", " ", linea).strip()
        if not linea or linea in ("BEGIN", "SET", "ROLLBACK", "RESET", "Pager usage is off.", "El paginador no se usará."):
            continue
        linea = re.sub(r"^\((\d+) filas?\)$", lambda m: f"({m.group(1)} row{'' if m.group(1) == '1' else 's'})",
                       linea)  # psql en español frente al del contenedor
        # Tamaño en disco y filas estimadas (estadísticas del planificador): no son datos.
        linea = re.sub(r"^(\S+) \| -?\d+ \| \d+ (bytes|kB|MB|GB)$", r"\1 | <estimadas> | <tamaño>", linea)
        lineas.append(linea)
    return lineas


def diferencias(a: str, b: str) -> list[str]:
    import difflib
    return [d for d in difflib.unified_diff(normalizar(a), normalizar(b), "esperado", "staging", n=0, lineterm="")
            if not d.startswith(("---", "+++", "@@"))]


def registro_ensayo(carpeta: Path, nombre: str) -> str:
    """Lee un registro del ensayo desde registros.tar.gpg en memoria (no se escribe en claro)."""
    frase = os.environ.get("CERCLY_RESPALDO_FRASE", "")
    if not frase:
        raise ErrorSeguro("Falta CERCLY_RESPALDO_FRASE para leer el ensayo")
    with tempfile.TemporaryDirectory() as g:
        r = subprocess.run(["gpg", "--batch", "--no-tty", "--pinentry-mode", "loopback", "--no-symkey-cache",
                            "--passphrase-fd", "0", "--decrypt", str(carpeta / "registros.tar.gpg")],
                           input=frase.encode() + b"\n", capture_output=True,
                           env={"PATH": os.environ["PATH"], "GNUPGHOME": g}, timeout=120)
    if r.returncode:
        raise ErrorSeguro("No se pudieron descifrar los registros del ensayo")
    with tarfile.open(fileobj=io.BytesIO(r.stdout)) as tar:
        return tar.extractfile(nombre).read().decode()


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    os.umask(0o077)
    fase1, ensayo = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    carpeta = fase1.parent / (time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()) + "-bloque8-fase2")
    carpeta.mkdir(mode=0o700)
    informe: dict[str, object] = {"carpeta": str(carpeta)}
    sensibles: list[str] = []

    def guardar() -> None:
        (carpeta / "informe.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False) + "\n")

    def parar(motivo: str) -> None:
        informe["DETENIDO"] = motivo
        guardar()
        print(json.dumps(informe, indent=2, ensure_ascii=False))
        sys.exit(1)

    try:
        informe["guardas"] = guardas_de_entorno()
        base, sensibles = entorno_conexion()
        lectura = base | {"PGAPPNAME": "cercly-bloque8-fase2-lectura"}
        escritura = {k: v for k, v in base.items() if k != "PGOPTIONS"} | {"PGAPPNAME": "cercly-bloque8-fase2"}

        # Registros del ensayo y planes, antes de conectar.
        esperado_2a = registro_ensayo(ensayo, "comprobaciones-2a.txt")
        esperado_2b = registro_ensayo(ensayo, "comprobaciones-2b.txt")
        antes_fase1 = (fase1 / "comprobaciones-antes-2.txt").read_text()
        planes = {}
        for fase, generador, huella in (("2a", "generar_plan_staging_41_51.py", HUELLA_2A),
                                        ("2b", "generar_plan_bloque8.py", HUELLA_2B)):
            plan = carpeta / f"plan-{fase}.sql"
            subprocess.run([sys.executable, str(RAIZ / "scripts" / "sql_local_pg" / generador), str(plan)],
                           check=True, capture_output=True)
            informe[f"huella_plan_{fase}"] = sha256(plan)
            if sha256(plan) != huella:
                parar(f"La huella del plan {fase} no es la del ensayo")
            planes[fase] = plan
        guardar()

        def psql(etiqueta: str, args: list[str], entorno: dict[str, str], entrada: str | None = None,
                 limite: int = 600) -> tuple[int, str]:
            r = subprocess.run(["psql", "-X", "-w", *args], input=(entrada or "").encode(), capture_output=True,
                               env=entorno, timeout=limite)
            salida = tapar(r.stdout.decode("utf-8", "replace"), sensibles)
            error = tapar(r.stderr.decode("utf-8", "replace"), sensibles)
            (carpeta / f"{etiqueta}.txt").write_text(salida)
            (carpeta / f"{etiqueta}.stderr").write_text(error)
            return r.returncode, salida + ("\n" + error if error.strip() else "")

        # 0. Servidor (único intento de conexión inicial).
        codigo, salida = psql("servidor", ["-qAt", "-v", "ON_ERROR_STOP=1", "-c", "show server_version"], lectura)
        if codigo:
            parar("Falló la conexión inicial (no se reintenta): " + salida.strip().splitlines()[-1][:200])
        informe["servidor"] = salida.strip().splitlines()[0]
        if not informe["servidor"].startswith("17."):
            parar("El servidor no es 17.x")

        # 1. Historial y comprobaciones previas.
        codigo, salida = psql("historial-previo", ["-qAt", "-v", "ON_ERROR_STOP=1", "-c",
                                                   "select version from supabase_migrations.schema_migrations "
                                                   "order by 1"], lectura)
        versiones = salida.split()
        informe["historial_previo"] = {"total": len(versiones), "identico_a_las_41": versiones == VERSIONES_41}
        if codigo or versiones != VERSIONES_41:
            parar("El historial previo no es exactamente el de las 41")
        codigo, salida = psql("comprobaciones-antes", ["-v", "fase=antes", "-f", str(COMPROBACIONES)], lectura)
        dif = diferencias(antes_fase1, salida)
        informe["comprobaciones_antes_vs_fase1"] = dif or "idénticas (sin contar el tamaño en disco)"
        tamanos = [x for x in salida.splitlines() if re.search(r"\|\s*-?\d+\s*\|\s*\d+ (bytes|kB|MB)\s*$", x)]
        informe["tamanos_antes"] = [re.sub(r"\s+", " ", x).strip() for x in tamanos]
        guardar()
        if codigo or dif:
            parar("Las comprobaciones previas difieren de la fase 1: no se aplica nada")

        # 2. Fase 2a.
        inicio = time.monotonic()
        codigo, salida = psql("aplicacion-2a", ["-qAt", "-v", "ON_ERROR_STOP=1", "-f", str(planes["2a"])],
                              escritura, limite=1800)
        informe["aplicacion_2a"] = {"codigo": codigo, "marca": "CERCly_51_PASS" in salida,
                                    "segundos": round(time.monotonic() - inicio, 1)}
        guardar()
        if codigo or "CERCly_51_PASS" not in salida:
            parar("La fase 2a falló (transacción revertida): " +
                  next((x for x in salida.splitlines() if "ERROR" in x), "sin marca")[:200])

        # 3. Comprobaciones tras 2a.
        codigo, salida = psql("comprobaciones-tras-2a", ["-v", "fase=antes", "-f", str(COMPROBACIONES)], lectura)
        dif = diferencias(esperado_2a, salida)
        informe["comprobaciones_2a_vs_ensayo"] = dif or "idénticas al ensayo (sin contar el tamaño en disco)"
        codigo_obj, obj = psql("objetos-103", ["-v", "ON_ERROR_STOP=1"], lectura, entrada=OBJETOS_103)
        informe["objetos_lote_103"] = [re.sub(r"\s+", " ", x).strip() for x in obj.splitlines() if "|" in x]
        fila = obj.splitlines()
        valores = next((re.sub(r"\s+", "", x).split("|") for x in fila if re.match(r"^\s*\d+\s*\|", x)), [])
        objetos_ok = valores[:6] == ["2", "t", "t", "t", "t", "1"]
        informe["objetos_lote_103_ok"] = objetos_ok
        guardar()
        if codigo or dif or codigo_obj or not objetos_ok:
            parar("Las comprobaciones tras 2a no coinciden con el ensayo: NO se ejecuta 2b")

        # 4. Fase 2b.
        inicio = time.monotonic()
        codigo, salida = psql("aplicacion-2b", ["-qAt", "-v", "ON_ERROR_STOP=1", "-f", str(planes["2b"])],
                              escritura, limite=1800)
        informe["aplicacion_2b"] = {"codigo": codigo, "marca": "CERCLY_BLOQUE8_54_PASS" in salida,
                                    "segundos": round(time.monotonic() - inicio, 1)}
        guardar()
        if codigo or "CERCLY_BLOQUE8_54_PASS" not in salida:
            parar("La fase 2b falló (transacción revertida): " +
                  next((x for x in salida.splitlines() if "ERROR" in x), "sin marca")[:200])

        # 5. Comprobaciones posteriores, HTTP y vacuum.
        codigo, salida = psql("comprobaciones-despues", ["-v", "fase=despues", "-f", str(COMPROBACIONES)], lectura)
        dif = diferencias(esperado_2b, salida)
        informe["comprobaciones_2b_vs_ensayo"] = dif or "idénticas al ensayo (sin contar el tamaño en disco)"
        codigo, salida = psql("historial-final", ["-qAt", "-v", "ON_ERROR_STOP=1", "-c",
                                                  "select version from supabase_migrations.schema_migrations "
                                                  "order by 1"], lectura)
        informe["historial_final"] = salida.split()
        r = subprocess.run([str(HTTP)], capture_output=True, timeout=60,
                           env={k: v for k, v in os.environ.items() if k not in ("URL_STAGING",)})
        informe["prueba_http"] = {"codigo": r.returncode,
                                  "salida": tapar(r.stdout.decode(), sensibles).strip().splitlines()}
        guardar()
        vacuum = []
        for tabla in ("public.establecimientos", "public.promociones", "public.ofertas_establecimiento"):
            codigo, salida = psql("vacuum-" + tabla.split(".")[1],
                                  ["-q", "-v", "ON_ERROR_STOP=1", "-c", f"vacuum (analyze) {tabla}"], escritura)
            vacuum.append(f"{tabla}: {'ok' if codigo == 0 else 'ERROR ' + salida.strip()[:150]}")
        informe["vacuum_analyze"] = vacuum
        guardar()

        # 6. Rendimiento en solo lectura como anon.
        sql = ["begin read only;", "set local statement_timeout = '30s';",
               "select count(*) filter (where estado = 'aprobado' and publicable) as publicos, count(*) as total "
               "from public.establecimientos;",
               "select count(*) as promociones_activas from public.promociones where activa;",
               "select count(*) as ofertas from public.ofertas_establecimiento;",
               "set local role anon;"]
        for etiqueta, llamada in CONSULTAS_RENDIMIENTO:
            sql.append(f"\\echo '## {etiqueta}'")
            sql += [f"explain (analyze, costs off, timing off, summary on) select * from {llamada};"] * REPETICIONES
            sql.append(f"select count(*) as filas from {llamada};")
        sql.append("rollback;")
        codigo, salida = psql("rendimiento", ["-v", "ON_ERROR_STOP=1"], lectura, entrada="\n".join(sql) + "\n")
        medidas = {}
        for bloque in salida.split("## ")[1:]:
            nombre = bloque.splitlines()[0].strip()
            tiempos = sorted(float(x) for x in re.findall(r"Execution Time: ([\d.]+) ms", bloque))
            filas = re.findall(r"^\s*filas\s*\n-+\n\s*(\d+)", bloque, re.M)
            if tiempos:
                medidas[nombre] = {"mediana_ms": tiempos[len(tiempos) // 2], "min_ms": tiempos[0],
                                   "max_ms": tiempos[-1], "repeticiones": len(tiempos),
                                   "filas": int(filas[0]) if filas else None}
        volumen = re.findall(r"^\s*(\d+)\s*\|\s*(\d+)\s*$", salida, re.M)
        informe["rendimiento"] = {"codigo": codigo, "volumen_publicos_total": volumen[:1],
                                  "medidas": medidas,
                                  "condiciones": "Staging real, solo lectura, rol anon, EXPLAIN ANALYZE "
                                                 f"{REPETICIONES} veces por consulta (incluye la primera, en frío); "
                                                 "tiempo de servidor, sin red ni PostgREST"}
        guardar()
        print(json.dumps(informe, indent=2, ensure_ascii=False))
    except ErrorSeguro as e:
        parar(str(e))
    except Exception as e:  # nunca imprimir el traceback: podría llevar valores
        parar(f"{type(e).__name__}: " + tapar(str(e), sensibles)[:200])


if __name__ == "__main__":
    main()
