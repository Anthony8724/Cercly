#!/usr/bin/env python3
"""Plan de lista cerrada Staging 41 -> 51 (fase 2a del Bloque 8).

Reproduce EXACTAMENTE el plan aprobado del expediente del 28/11
(~/Cercly-rescate-2026-11-28/tmp-scripts/cercly-staging-103-plan.py), pero lee las
migraciones del árbol de trabajo en lugar del commit f0ee9ad. Con --comparar
verifica que el resultado es idéntico byte a byte al plan del expediente.

Una sola transacción:
  1. exige que el historial sea exactamente el de las 41 versiones actuales de Staging;
  2. aplica las 10 migraciones que tiene Producción (cuerpo sin begin/commit) y
     registra cada una con su archivo completo en statements;
  3. exige 51 versiones, las puertas 1.0.3 apagadas, los privilegios esperados
     y que NO exista cercly_difusion_privado; commit.

No se conecta a nada. Ejecutarlo en Staging requiere autorización expresa.

Uso: python3 scripts/sql_local_pg/generar_plan_staging_41_51.py SALIDA.sql [--comparar PLAN_EXPEDIENTE.sql]
"""

import json
import pathlib
import re
import sys

RAIZ = pathlib.Path(__file__).resolve().parents[2]
MIGRACIONES = RAIZ / "supabase" / "migrations"

# Historial de Staging leído el 03/12 en la fase 1 (idéntico al del 28/11).
prior = """20260912000438 20260912001054 20260912005223 20260912024346 20260912043748
20260912061744 20260913010000 20260913060000 20260914010000 20260914120000 20261017233138
20261018000337 20261022033531 20261025225101 20261026033929 20261026064908 20261026072156
20261027001121 20261027001217 20261028071611 20261029025918 20261029032754 20261029085433
20261029183540 20261106034310 20261107121537 20261108165118 20261109005658 20261109033653
20261111090000 20261112033320 20261115120000 20261115235248 20261116020650 20261116061117
20261117041814 20261117042746 20261117044632 20261117050715 20261117050834 20261119001108""".split()
allowed = "20261119231916 20261120034446 20261125180000 20261125213337 20261125213338 20261125215900 20261126001850 20261126005705 20261126024942 20261128145952".split()
assert len(prior) == 41 and len(set(prior + allowed)) == 51 and sorted(prior + allowed) == prior + allowed


def quoted(value):
    return "'" + value.replace("'", "''") + "'"


def expected(v):
    return "array[" + ",".join(map(quoted, v)) + "]::text[]"


before=f"""-- Cercly Staging 1.0.3 lista cerrada
begin;
set local role postgres;
set local lock_timeout='5s';
set local statement_timeout='60s';
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
       is distinct from {expected(prior)} then
   raise exception 'unexpected initial migration history';
 end if;
end;
$guard$;
"""
after=f"""
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
      is distinct from {expected(prior+allowed)} then
   raise exception 'unexpected final migration history';
 end if;
 if public.cercly_actualizacion_103() is distinct from
     '{{"comercial":false,"radar":false,"geofencing":false,"fcm":false}}'::jsonb then
   raise exception 'unexpected release gates';
 end if;
 if has_function_privilege('anon','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or not has_function_privilege('authenticated','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or has_schema_privilege('authenticated','cercly_comercial_privado','USAGE')
 or to_regnamespace('cercly_difusion_privado') is not null then
   raise exception 'unexpected privileges or sponsored notification schema';
 end if;
end;
$guard$;
commit;
select 'CERCly_51_PASS';
"""


def main():
    if len(sys.argv) not in (2, 4) or (len(sys.argv) == 4 and sys.argv[2] != "--comparar"):
        sys.exit(__doc__)
    units = []
    for version in allowed:
        (path,) = [p for p in sorted(MIGRACIONES.glob("*.sql")) if p.name.startswith(version + "_")]
        name = path.stem.split("_", 1)[1]
        original = path.read_text()
        assert len(re.findall(r"^begin;\s*$", original, re.M | re.I)) == 1
        assert len(re.findall(r"^commit;\s*$", original, re.M | re.I)) == 1
        assert re.search(r"^commit;\s*\Z", original, re.M | re.I)
        assert not re.search(r"^\\", original, re.M)
        body = re.sub(r"^(?:begin|commit);[^\S\n]*$", "", original, flags=re.M | re.I)
        marker = "$cercly_history_" + version + "$"
        assert marker not in original
        units.append(body + "\ninsert into supabase_migrations.schema_migrations(version,name,statements) values ("
                     + quoted(version) + "," + quoted(name) + ",array[" + marker + original + marker + "]);\n")
    texto = before + "".join(units) + after
    pathlib.Path(sys.argv[1]).write_text(texto)
    print(len(units), "migraciones exactas, en una transacción:", sys.argv[1])
    if len(sys.argv) == 4:
        igual = pathlib.Path(sys.argv[3]).read_text() == texto
        print("Idéntico al plan del expediente:", igual)
        sys.exit(0 if igual else 1)


if __name__ == "__main__":
    main()
