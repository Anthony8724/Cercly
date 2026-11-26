#!/usr/bin/env python3
"""Prueba Auth, PostgREST y papel del trabajador en un Supabase local nuevo."""

import argparse
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile

RAIZ = Path(__file__).resolve().parents[1]
PROYECTO = "cercly_b93_aislado"
CONTENEDOR = f"supabase_db_{PROYECTO}"
ROL = "cercly_play_license_login"
PODMAN = ["podman", "--remote=false"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("estado", type=Path, help="JSON privado de supabase status -o json")
    estado = parser.parse_args().estado.resolve()
    ficha_servidor = json.loads(estado.read_text(encoding="utf-8"))
    if (ficha_servidor.get("API_URL") != "http://127.0.0.1:54321"
            or ficha_servidor.get("DB_URL") != "postgresql://postgres:postgres@127.0.0.1:54322/postgres"):
        raise SystemExit("La prueba requiere exclusivamente el Supabase de loopback.")
    entorno = {k: v for k, v in os.environ.items()
               if k not in ("CONTAINER_HOST", "CONTAINER_CONNECTION", "DOCKER_HOST")}
    etiqueta = subprocess.check_output(
        PODMAN + ["inspect", CONTENEDOR, "--format", '{{index .Config.Labels "com.supabase.cli.project"}}'],
        text=True, env=entorno,
    ).strip()
    if etiqueta != PROYECTO:
        raise SystemExit("El contenedor carece de la etiqueta del proyecto desechable.")

    def psql(query):
        resultado = subprocess.run(
            PODMAN + ["exec", "-i", CONTENEDOR, "psql", "-XAtq", "-U",
                      "supabase_admin", "-d", "postgres", "-v", "ON_ERROR_STOP=1"],
            text=True, input=query, capture_output=True, env=entorno,
        )
        if resultado.returncode:
            raise RuntimeError("Falló una operación del arnés PostgreSQL local.")
        return resultado.stdout.strip()

    if psql(f"select to_regrole('{ROL}') is null and not exists ("
            "select 1 from cercly_comercial_privado.play_trabajos where estado='en_cola');") != "t":
        raise SystemExit("La prueba requiere un proyecto sin LOGIN de prueba ni cola pendiente.")
    clave = secrets.token_hex(32)
    psql(f"begin; create role {ROL} login inherit nosuperuser nocreatedb nocreaterole "
         f"noreplication nobypassrls password '{clave}'; "
         f"grant cercly_play_worker to {ROL} with inherit true, set false; commit;")
    try:
        with tempfile.TemporaryDirectory(prefix="cercly-ficha-licencia-") as carpeta:
            ficha = str(Path(carpeta) / "cuentas.json")
            subprocess.run(["node", "scripts/test_cercly_monetizacion_integral_local.mjs",
                            str(estado), "--preparar-android", ficha], cwd=RAIZ,
                           env=dict(entorno, CERCLY_TEST_LOCAL_PROJECT=PROYECTO), check=True)
            subprocess.run(["deno", "run", "--no-lock", "--cached-only",
                            "--node-modules-dir=none", f"--allow-read={estado},{ficha}",
                            "--allow-net=127.0.0.1:54321,127.0.0.1:54322", "--allow-env",
                            "scripts/test_cercly_play_licencia_local.ts", str(estado), ficha],
                           cwd=RAIZ, env=dict(entorno, CERCLY_TEST_PLAY_WORKER_PASSWORD=clave),
                           check=True)
    finally:
        psql(f"drop role {ROL};")


if __name__ == "__main__":
    main()
