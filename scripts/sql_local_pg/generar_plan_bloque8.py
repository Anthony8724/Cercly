#!/usr/bin/env python3
"""Genera el plan SQL de lista cerrada del Bloque 8 (51 de Producción + 3).

Mismo método que el lote 1.0.3 de Producción: una sola transacción que
  1. bloquea y exige que el historial sea EXACTAMENTE el de las 51 migraciones
     de Producción (si no, aborta sin tocar nada);
  2. ejecuta 20261203090000, 20261203120000 y 20261203150000 en ese orden;
  3. registra las 3 versiones en supabase_migrations.schema_migrations;
  4. exige que el historial final sea exactamente 51 + 3 y hace commit.

No se conecta a nada: solo escribe un archivo. Ejecutarlo contra Staging o
Producción requiere autorización expresa del titular.

Uso: python3 scripts/sql_local_pg/generar_plan_bloque8.py SALIDA.sql
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
MIGRACIONES = RAIZ / "supabase" / "migrations"

# Presentes en el repositorio pero NO aplicadas en Producción (lote 1.0.3 del
# 28/11 excluyó las 4 primeras; la quinta registra sus FK). Fuera del Bloque 8.
FUERA_DE_PRODUCCION = {
    "20261125214746",
    "20261126022222",
    "20261126122041",
    "20261128085703",
    "20261202230000",
}
LOTE = ["20261203090000", "20261203120000", "20261203150000"]
ESPERADAS_PRODUCCION = 51


def version(archivo: Path) -> str:
    return archivo.name.split("_", 1)[0]


def cuerpo(archivo: Path) -> str:
    """Quita el begin;/commit; propios: el plan es una única transacción."""
    texto = archivo.read_text(encoding="utf-8")
    lineas = texto.splitlines()
    controles = [i for i, l in enumerate(lineas) if re.fullmatch(r"\s*(begin|commit);\s*", l, re.I)]
    if len(controles) != 2 or not re.fullmatch(r"\s*begin;\s*", lineas[controles[0]], re.I):
        raise SystemExit(f"{archivo.name}: se esperaba exactamente un begin; y un commit;")
    for i in reversed(controles):
        lineas[i] = f"-- (plan) {lineas[i].strip()} omitido: transacción única"
    return "\n".join(lineas) + "\n"


def lista(versiones: list[str]) -> str:
    return "array[" + ",".join(f"'{v}'" for v in versiones) + "]::text[]"


def guarda(nombre: str, versiones: list[str], mensaje: str) -> str:
    return f"""do ${nombre}$
begin
  if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
       is distinct from {lista(versiones)} then
    raise exception '{mensaje}';
  end if;
end;
${nombre}$;
"""


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    archivos = sorted(MIGRACIONES.glob("*.sql"))
    produccion = [version(a) for a in archivos if version(a) not in FUERA_DE_PRODUCCION and version(a) not in LOTE]
    if len(produccion) != ESPERADAS_PRODUCCION:
        raise SystemExit(f"Se esperaban {ESPERADAS_PRODUCCION} migraciones de Producción y hay {len(produccion)}")
    lote = {version(a): a for a in archivos if version(a) in LOTE}
    if list(lote) != LOTE:
        raise SystemExit(f"Faltan migraciones del lote: {set(LOTE) - set(lote)}")

    partes = [
        "-- Cercly Bloque 8, lista cerrada: 3 migraciones sobre las 51 de Producción.",
        "-- Generado por scripts/sql_local_pg/generar_plan_bloque8.py. Solo con autorización.",
        "\\set ON_ERROR_STOP on",
        "begin;",
        "set local role postgres;",
        "set local lock_timeout = '5s';",
        "set local statement_timeout = '120s';",
        "lock table supabase_migrations.schema_migrations in share row exclusive mode;",
        guarda("inicial", produccion, "historial inicial inesperado: no es el de las 51 de Producción"),
    ]
    for v in LOTE:
        archivo = lote[v]
        sha = hashlib.sha256(archivo.read_bytes()).hexdigest()
        partes.append(f"-- ===== {archivo.name} (sha256 {sha})")
        partes.append(cuerpo(archivo))
        # La guarda de 20261203090000 contiene set local; restablecer los límites del plan.
        partes.append("set local lock_timeout = '5s';\nset local statement_timeout = '120s';")
        nombre = archivo.stem.split("_", 1)[1]
        etiqueta = f"cercly_{v}"
        partes.append(
            "insert into supabase_migrations.schema_migrations(version, name, statements) "
            f"values ('{v}', '{nombre}', array[${etiqueta}${archivo.read_text(encoding='utf-8')}${etiqueta}$]);"
        )
    partes.append(guarda("final", produccion + LOTE, "historial final inesperado"))
    partes.append("commit;")
    partes.append("select 'CERCLY_BLOQUE8_54_PASS';")
    Path(sys.argv[1]).write_text("\n".join(partes) + "\n", encoding="utf-8")
    print(f"Plan escrito: {sys.argv[1]} ({len(produccion)} + {len(LOTE)} migraciones)")


if __name__ == "__main__":
    main()
