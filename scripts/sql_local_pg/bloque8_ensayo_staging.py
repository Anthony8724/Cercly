#!/usr/bin/env python3
"""Ensayo LOCAL de las fases 2a (41 -> 51) y 2b (51 -> 54) sobre el respaldo real de Staging.

Los datos no salen del equipo:
  - el respaldo se descifra en una subcarpeta privada (0700) de la carpeta de la fase 1;
  - se restaura en un contenedor supabase/postgres 17.11 efímero (--rm), SIN RED,
    que solo monta esa subcarpeta en modo lectura;
  - al terminar se detiene el contenedor y se borran con shred los archivos sin cifrar;
  - por pantalla solo salen agregados (recuentos, nombres de objetos de esquema,
    veredictos). Los registros completos se quedan en la carpeta privada.

Pasos:
  1. Base de referencia: las 41 migraciones del repositorio que tiene Staging, en un
     contenedor sin red (suites_supabase_pg17.sh con MANTENER=1), y su huella de esquema.
  2. Restauración del respaldo en la base cercly_restore (pg_cron con los trabajos
     desactivados), igual que la restauración aislada del 28/11.
  3. Deriva: compara las huellas en los esquemas de la aplicación (public, staging,
     cercly_*), los disparadores sobre auth.users y las extensiones. Si hay
     cualquier diferencia, se DETIENE antes de aplicar nada.
  4. Sin deriva: plan 41 -> 51, comprobaciones y suites; plan 51 -> 54, comprobaciones
     y suites.

Uso: python3 scripts/sql_local_pg/bloque8_ensayo_staging.py CARPETA_FASE1
     (necesita CERCLY_RESPALDO_FRASE en el entorno; nunca se imprime)
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from bloque8_fase1_staging import IMAGEN_PG  # noqa: E402
from generar_plan_staging_41_51 import prior as VERSIONES_41  # noqa: E402

PODMAN = ["podman", "--remote=false"]
HUELLA = RAIZ / "supabase" / "recuperacion" / "huella_esquema.sql"
COMPROBACIONES = RAIZ / "supabase" / "recuperacion" / "bloque8_comprobaciones_solo_lectura.sql"
OPERADOR = "cercly_ensayo_local"
BASE = "cercly_restore"


def sha256(ruta: Path) -> str:
    with ruta.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def run(args: list[str], *, entrada: bytes | None = None, limite: int = 1800, check: bool = True):
    r = subprocess.run(args, input=entrada if entrada is not None else b"", capture_output=True, timeout=limite)
    if check and r.returncode:
        raise RuntimeError(f"Falló: {' '.join(args[:4])}… (código {r.returncode})")
    return r


def limpio(texto: str) -> str:
    """Primera línea de error sin DETAIL/CONTEXT (que pueden contener valores)."""
    for linea in texto.splitlines():
        if "ERROR" in linea:
            return linea.strip()[:160]
    return ""


def es_app(clave: str, nombre: str) -> bool:
    if clave == "ext":
        return nombre != "pgtap"  # pgtap lo instala el arranque local de las suites, no la aplicación
    esquema = nombre.split(".", 1)[0]
    if clave == "trg" and nombre.startswith("auth.users."):
        return True
    return esquema in ("public", "staging") or esquema.startswith("cercly_")


def huella(contenedor: str, base: str) -> dict[tuple[str, str], str]:
    r = run(PODMAN + ["exec", "-i", contenedor, "psql", "-X", "-h", "127.0.0.1", "-U", "supabase_admin",
                      "-d", base, "-At", "-F", "\x1f", "-v", "ON_ERROR_STOP=1"], entrada=HUELLA.read_bytes())
    filas = {}
    for linea in r.stdout.decode().splitlines():
        partes = linea.split("\x1f")
        if len(partes) == 3:
            filas[(partes[0], partes[1])] = partes[2]
    return filas


def esperar(contenedor: str, usuario: str = "supabase_admin") -> None:
    for _ in range(240):
        r = run(PODMAN + ["exec", contenedor, "psql", "-X", "-h", "127.0.0.1", "-U", usuario, "-d", "postgres",
                          "-Atc", "select 1"], check=False)
        if r.returncode == 0:
            return
        time.sleep(0.5)
    raise RuntimeError("PostgreSQL local no arrancó")


def suites(contenedor: str, base: str, carpeta: Path, etiqueta: str) -> list[dict]:
    resultado = []
    destino = carpeta / f"suites-{etiqueta}"
    destino.mkdir(mode=0o700, exist_ok=True)
    for suite in sorted((RAIZ / "supabase" / "tests").glob("*_test.sql")):
        r = run(PODMAN + ["exec", "-i", contenedor, "psql", "-X", "-h", "127.0.0.1", "-U", "supabase_admin",
                          "-d", base, "-At", "-v", "ON_ERROR_STOP=1"], entrada=suite.read_bytes(), check=False,
                limite=600)
        log = r.stdout.decode("utf-8", "replace") + r.stderr.decode("utf-8", "replace")
        (destino / (suite.stem + ".tap")).write_text(log)
        plan = re.search(r"^1\.\.(\d+)", log, re.M)
        ok = len(re.findall(r"^ok \d+", log, re.M))
        nok = len(re.findall(r"^not ok \d+", log, re.M))
        error = limpio(log)
        estado = "PASS" if plan and int(plan.group(1)) == ok and not nok and not error else "FAIL"
        resultado.append({"suite": suite.stem, "plan": int(plan.group(1)) if plan else None, "ok": ok,
                          "not_ok": nok, "error": error, "estado": estado})
    (carpeta / f"suites-{etiqueta}.json").write_text(json.dumps(resultado, indent=2, ensure_ascii=False) + "\n")
    return resultado


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    os.umask(0o077)
    fase1 = Path(sys.argv[1]).resolve()
    frase = os.environ.get("CERCLY_RESPALDO_FRASE", "")
    if not frase:
        sys.exit("Falta CERCLY_RESPALDO_FRASE.")
    manifest = json.loads((fase1 / "manifest.json").read_text())
    ensayo = fase1 / ("ensayo-" + time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()))
    ensayo.mkdir(mode=0o700)
    datos = ensayo / "datos"  # lo único que ve el contenedor (solo lectura)
    datos.mkdir(mode=0o700)
    informe: dict[str, object] = {"carpeta": str(ensayo), "red_del_contenedor": "none"}
    sin_cifrar: list[Path] = []
    contenedores: list[str] = []

    def guardar() -> None:
        (ensayo / "informe.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False) + "\n")

    env_gpg = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(Path.home()),
               "GNUPGHOME": str(ensayo / ".gnupg"), "LANG": "C.UTF-8"}
    (ensayo / ".gnupg").mkdir(mode=0o700)
    try:
        # 0. Descifrar y comprobar huellas ------------------------------------------
        for cifrado in ("staging-database.dump.gpg", "staging-roles-no-passwords.sql.gpg"):
            origen = fase1 / cifrado
            if sha256(origen) != manifest["sha256_cifrados"][cifrado]:
                raise RuntimeError(f"La huella de {cifrado} no coincide con el manifest")
            destino = datos / cifrado.removesuffix(".gpg")
            sin_cifrar.append(destino)
            r = subprocess.run(["gpg", "--batch", "--no-tty", "--pinentry-mode", "loopback", "--no-symkey-cache",
                                "--passphrase-fd", "0", "--decrypt", "--output", str(destino), str(origen)],
                               input=frase.encode() + b"\n", capture_output=True, env=env_gpg, timeout=300)
            if r.returncode:
                raise RuntimeError(f"No se pudo descifrar {cifrado}")
            if sha256(destino) != manifest["sha256_sin_cifrar"][destino.name]:
                raise RuntimeError(f"El descifrado de {cifrado} no reproduce la huella original")
        informe["descifrado"] = "PASS (huellas de cifrado y de contenido verificadas)"

        # 1. Referencia: 41 migraciones del repositorio ------------------------------
        arbol = Path(tempfile.mkdtemp(prefix="cercly-41-"))
        (arbol / "supabase" / "migrations").mkdir(parents=True)
        (arbol / "supabase" / "tests").mkdir()
        shutil.copytree(RAIZ / "scripts" / "sql", arbol / "scripts" / "sql")
        for archivo in sorted((RAIZ / "supabase" / "migrations").glob("*.sql")):
            if archivo.name.split("_", 1)[0] in VERSIONES_41:
                shutil.copy2(archivo, arbol / "supabase" / "migrations" / archivo.name)
        n41 = len(list((arbol / "supabase" / "migrations").glob("*.sql")))
        if n41 != 41:
            raise RuntimeError(f"La referencia tiene {n41} migraciones, no 41")
        r = subprocess.run([str(RAIZ / "scripts" / "sql_local_pg" / "suites_supabase_pg17.sh"), str(arbol),
                            str(ensayo / "referencia-41")], capture_output=True, text=True,
                           env=os.environ | {"MANTENER": "1", "USUARIO_SUITES": "supabase_admin"}, timeout=1800)
        ref = re.search(r"MANTENIDO=(\S+)", r.stdout)
        if not ref:
            raise RuntimeError("No arrancó la base de referencia de 41 migraciones")
        contenedores.append(ref.group(1))
        huella_41_directa = huella(ref.group(1), "postgres")
        # La referencia pasa por el mismo pg_dump/pg_restore que el respaldo de Staging:
        # pg_dump omite los ACL iguales al valor por defecto y la restauración vuelve a
        # analizar las expresiones CHECK. Sin este paso, esos artefactos parecen deriva.
        e = PODMAN + ["exec", "-i", ref.group(1)]
        run(e + ["pg_dump", "-h", "127.0.0.1", "-U", "supabase_admin", "-d", "postgres", "-Fc", "-f", "/tmp/ref.dump"])
        run(e + ["psql", "-X", "-h", "127.0.0.1", "-U", "supabase_admin", "-d", "postgres", "-qc",
                 "create database referencia_volcada template template0 owner postgres"])
        r = run(e + ["pg_restore", "-h", "127.0.0.1", "-U", "supabase_admin", "-d", "referencia_volcada",
                     "/tmp/ref.dump"], check=False)
        errores_rt = r.stderr.decode("utf-8", "replace").count("ERROR")
        huella_41 = huella(ref.group(1), "referencia_volcada")
        run(PODMAN + ["stop", "-t", "2", ref.group(1)], check=False)
        contenedores.remove(ref.group(1))
        shutil.rmtree(arbol, ignore_errors=True)

        # 2. Restauración aislada --------------------------------------------------
        nombre = f"cercly-ensayo-staging-{int(time.time())}"
        run(PODMAN + ["run", "-d", "--rm", "--pull=never", "--log-driver=none", "--network", "none",
                      "--name", nombre, "-v", f"{datos}:/backup:ro,Z", "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
                      IMAGEN_PG, "postgres", "-D", "/etc/postgresql", "-c", f"cron.database_name={BASE}", "-c", "cron.launch_active_jobs=off",
                      "-c", "logging_collector=off", "-c", "log_min_error_statement=panic"])
        contenedores.append(nombre)
        red = run(PODMAN + ["inspect", nombre, "--format", "{{.HostConfig.NetworkMode}}"]).stdout.decode().strip()
        if red != "none":
            raise RuntimeError("El contenedor de restauración tiene red")
        time.sleep(2)
        esperar(nombre)
        time.sleep(3)
        esperar(nombre)

        def psql(sql: str, base: str = "postgres", usuario: str = OPERADOR, parar: bool = True):
            return run(PODMAN + ["exec", "-i", nombre, "psql", "-X", "-h", "127.0.0.1", "-U", usuario, "-d", base,
                                 "-At", "-v", f"ON_ERROR_STOP={1 if parar else 0}"], entrada=sql.encode(),
                       check=parar, limite=1800)

        psql(f"create role {OPERADOR} login superuser;", usuario="supabase_admin")
        roles_sql = (datos / "staging-roles-no-passwords.sql").read_text()
        patron = r'^CREATE ROLE ((?:"(?:[^"\n]|"")*"|[A-Za-z_][A-Za-z_0-9$]*));\s*$'
        origen_roles = {m.group(1) for m in re.finditer(patron, roles_sql, re.M)}
        presentes = set(psql("select quote_ident(rolname) from pg_roles;").stdout.decode().split())
        for rol in sorted(origen_roles - presentes):
            psql(f"create role {rol};")
        psql(f"create database {BASE} with template template0 owner postgres;")
        r = run(PODMAN + ["exec", nombre, "pg_restore", "-h", "127.0.0.1", "-U", OPERADOR, "-d", BASE,
                          "--single-transaction", "--exit-on-error", "/backup/staging-database.dump"],
                check=False, limite=1800)
        (ensayo / "pg_restore.log").write_text(r.stderr.decode("utf-8", "replace"))
        if r.returncode:
            informe["restauracion"] = "ERROR: " + limpio(r.stderr.decode("utf-8", "replace"))
            raise RuntimeError("pg_restore falló")
        resto = re.sub(patron, "", roles_sql, flags=re.M)
        r = psql(resto, parar=False)
        errores_roles = len(re.findall(r"^ERROR", r.stderr.decode("utf-8", "replace"), re.M))
        (ensayo / "roles.log").write_text(r.stderr.decode("utf-8", "replace"))
        versiones = psql("select version from supabase_migrations.schema_migrations order by 1;", base=BASE)
        versiones = versiones.stdout.decode().split()
        ctx = psql("select coalesce(current_setting('supautils.privileged_role', true), '') <> '', "
                   "pg_has_role('postgres', 'supabase_privileged_role', 'member'), "
                   "(select rolsuper from pg_roles where rolname = 'postgres');", base=BASE)
        informe["contexto_postgres"] = dict(zip(("supautils_cargado", "postgres_en_supabase_privileged_role",
                                                 "postgres_superusuario"), ctx.stdout.decode().strip().split("|")))
        informe["restauracion"] = {"pg_restore": "PASS (una transacción)", "roles_creados": len(origen_roles - presentes),
                                   "errores_al_aplicar_atributos_de_roles": errores_roles,
                                   "historial_restaurado": len(versiones),
                                   "historial_igual_a_las_41": versiones == VERSIONES_41}
        guardar()

        # 3. Deriva del esquema ----------------------------------------------------
        huella_stg = huella(nombre, BASE)
        claves = set(huella_41) | set(huella_stg)
        deriva = []
        for clave in sorted(claves):
            if not es_app(*clave):
                continue
            a, b = huella_41.get(clave), huella_stg.get(clave)
            if a != b:
                deriva.append({"tipo": clave[0], "objeto": clave[1],
                               "cambio": "solo en Staging" if a is None else "solo en el repositorio" if b is None
                               else "distinto",
                               # Metadatos de esquema (ACL, definiciones), nunca filas de datos.
                               "repositorio": a, "staging": b})
        (ensayo / "deriva.json").write_text(json.dumps(deriva, indent=2, ensure_ascii=False) + "\n")
        directas = sum(1 for c in set(huella_41_directa) | set(huella_stg)
                       if es_app(*c) and huella_41_directa.get(c) != huella_stg.get(c))
        informe["deriva"] = {"objetos_comparados": sum(1 for c in claves if es_app(*c)),
                             "referencia": "41 migraciones tras pg_dump/pg_restore (errores de restauración: "
                                           f"{errores_rt})",
                             "diferencias_frente_a_referencia_sin_volcar": directas,
                             "diferencias": len(deriva), "detalle": deriva}
        guardar()
        if deriva:
            informe["detenido"] = "hay deriva de esquema: no se aplica ningún plan"
            return

        # 4. Fases 2a y 2b sobre la copia ------------------------------------------
        psql("create extension if not exists pgtap with schema extensions;", base=BASE)
        planes = Path(tempfile.mkdtemp(prefix="cercly-planes-"))
        run([sys.executable, str(RAIZ / "scripts/sql_local_pg/generar_plan_staging_41_51.py"), str(planes / "2a.sql")])
        run([sys.executable, str(RAIZ / "scripts/sql_local_pg/generar_plan_bloque8.py"), str(planes / "2b.sql")])
        for fase, plan, marca, fase_chk in (("2a", planes / "2a.sql", "CERCly_51_PASS", "antes"),
                                            ("2b", planes / "2b.sql", "CERCLY_BLOQUE8_54_PASS", "despues")):
            # Como en Staging real: sesión iniciada como postgres (usuario del pooler), no
            # superusuario con SET ROLE. supautils solo concede a supabase_privileged_role
            # (p. ej. políticas sobre storage.objects) en sesiones que no son de superusuario.
            r = run(PODMAN + ["exec", "-i", nombre, "psql", "-X", "-h", "127.0.0.1", "-U", "postgres", "-d", BASE,
                              "-At", "-v", "ON_ERROR_STOP=1"], entrada=plan.read_bytes(), check=False, limite=1800)
            salida = r.stdout.decode("utf-8", "replace")
            (ensayo / f"plan-{fase}.log").write_text(salida + r.stderr.decode("utf-8", "replace"))
            informe[f"plan_{fase}"] = {"sha256_plan": sha256(plan),
                                       "resultado": marca if marca in salida and r.returncode == 0
                                       else "ERROR: " + limpio(r.stderr.decode("utf-8", "replace"))}
            if marca not in salida:
                informe["detenido"] = f"falló el plan {fase}"
                return
            chk = run(PODMAN + ["exec", "-i", nombre, "psql", "-X", "-h", "127.0.0.1", "-U", "postgres", "-d", BASE,
                                "-v", f"fase={fase_chk}"], entrada=COMPROBACIONES.read_bytes(), check=False)
            texto = chk.stdout.decode("utf-8", "replace")
            (ensayo / f"comprobaciones-{fase}.txt").write_text(texto + chk.stderr.decode("utf-8", "replace"))
            revision = re.search(r"revision_global\s*\n-+\n\s*(\S+)", texto)
            hist = re.search(r"== 1\..*?\n.*?\n[-+]+\n\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)", texto, re.S)
            fk = re.search(r"== 9\..*?\((\d+) (?:rows?|filas?)\)", texto, re.S)
            informe[f"comprobaciones_{fase}"] = {
                "codigo_salida": chk.returncode,
                "historial": dict(zip(("migraciones", "ultima", "lote_bloque8", "fuera_de_produccion"),
                                      hist.groups())) if hist else None,
                "fk_privadas_sin_reconocer": int(fk.group(1)) if fk else None,
                "revision_global": revision.group(1) if revision else None,
            }
            res = suites(nombre, BASE, ensayo, fase)
            informe[f"suites_{fase}"] = {
                "PASS": sum(1 for x in res if x["estado"] == "PASS"),
                "FAIL": sum(1 for x in res if x["estado"] == "FAIL"),
                "ok": sum(x["ok"] for x in res), "not_ok": sum(x["not_ok"] for x in res),
                "por_suite": {x["suite"]: f"{x['estado']} {x['ok']}/{x['plan']}" + (f" | {x['error']}" if x["error"] else "")
                              for x in res},
            }
            guardar()
        shutil.rmtree(planes, ignore_errors=True)
    finally:
        for c in contenedores:
            run(PODMAN + ["stop", "-t", "2", c], check=False)
        informe["contenedores_detenidos"] = contenedores[:]
        for f in sin_cifrar:
            if f.exists():
                subprocess.run(["shred", "-u", "-z", str(f)], check=False)
        informe["sin_cifrar_borrados_con_shred"] = [f.name for f in sin_cifrar if not f.exists()]
        informe["quedan_sin_cifrar"] = [f.name for f in sin_cifrar if f.exists()]
        # Registros que pueden contener valores de Staging: se cifran y se borran.
        conservar = {"informe.json", "deriva.json"}
        registros = [x for x in ensayo.rglob("*") if x.is_file() and x.name not in conservar
                     and ".gnupg" not in x.parts and x.parent != datos]
        if registros:
            paquete = ensayo / "registros.tar"
            subprocess.run(["tar", "-cf", str(paquete), "-C", str(ensayo),
                            *[str(x.relative_to(ensayo)) for x in registros]], check=True)
            cifrado = ensayo / "registros.tar.gpg"
            r = subprocess.run(["gpg", "--batch", "--no-tty", "--pinentry-mode", "loopback", "--no-symkey-cache",
                                "--passphrase-fd", "0", "--symmetric", "--cipher-algo", "AES256",
                                "--output", str(cifrado), str(paquete)],
                               input=frase.encode() + b"\n", capture_output=True, env=env_gpg, timeout=300)
            if r.returncode == 0 and cifrado.exists():
                for x in registros + [paquete]:
                    subprocess.run(["shred", "-u", "-z", str(x)], check=False)
                for d in sorted((x for x in ensayo.rglob("*") if x.is_dir()), reverse=True):
                    if ".gnupg" not in d.parts:
                        try:
                            d.rmdir()
                        except OSError:
                            pass
                informe["registros_cifrados"] = {"archivo": cifrado.name, "sha256": sha256(cifrado),
                                                 "archivos": len(registros)}
            else:
                informe["registros_cifrados"] = "ERROR al cifrar: se conservan en la carpeta privada"
        shutil.rmtree(ensayo / ".gnupg", ignore_errors=True)
        guardar()
        print(json.dumps(informe, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
