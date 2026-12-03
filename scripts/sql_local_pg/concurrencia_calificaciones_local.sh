#!/usr/bin/env bash
# Prueba de concurrencia real de calificaciones con sesiones psql paralelas.
# Solo base LOCAL desechable con datos sintéticos (crea y destruye su propia base).
#
# Modos:
#   PGHOST=/tmp PGPORT=54329 ...   PostgreSQL local de host (crea y borra su base).
#   CERCLY_CONTENEDOR=<nombre> ... contenedor supabase/postgres 17 sin red ya
#                                  migrado por suites_supabase_pg17.sh (MANTENER=1);
#                                  usa su base postgres y no la borra.
set -euo pipefail
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
ERRORES="$(mktemp -t cercly-conc-err-XXXXXX)"
if [ -n "${CERCLY_CONTENEDOR:-}" ]; then
  unset CONTAINER_HOST CONTAINER_CONNECTION DOCKER_HOST
  PSQL=(podman --remote=false exec -i "$CERCLY_CONTENEDOR" psql -X -q -tA -v ON_ERROR_STOP=1 -h 127.0.0.1 -U postgres -d postgres)
else
  HOST="${PGHOST:-/tmp}"
  case "$HOST" in /*|localhost|127.0.0.1) ;; *) echo "Rechazado: host no local" >&2; exit 2 ;; esac
  BASE=cercly_concurrencia
  PSQL=(psql -X -q -tA -v ON_ERROR_STOP=1 -h "$HOST" -p "${PGPORT:-5432}" -U postgres -d "$BASE")
  "$RAIZ/scripts/sql_local_pg/aplicar_migraciones_local.sh" "$BASE" >/dev/null
fi

PARALELO=${PARALELO:-40}
"${PSQL[@]}" <<SQL
insert into auth.users(id, email) select ('cc100000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
  'conc-' || i || '@cercly.test' from generate_series(1, $PARALELO + 1) i;
insert into auth.sessions(id, user_id) select id, id from auth.users;
insert into public.usuarios(id, nombre) select id, 'Concurrente' from auth.users on conflict do nothing;
insert into public.establecimientos(id, propietario_id, categoria_id, nombre, direccion, latitud, longitud, estado, publicable)
values ('cc200000-0000-0000-0000-000000000001', ('cc100000-0000-0000-0000-' || lpad(($PARALELO + 1)::text, 12, '0'))::uuid,
  (select id from public.categorias limit 1), 'Negocio concurrente', 'Sintética', 0.8, -77.7, 'aprobado', true);
SQL

llamar() { # usuario estrellas
  "${PSQL[@]}" -c "set role authenticated; select set_config('request.jwt.claims', json_build_object('sub','$1','session_id','$1')::text, false); select public.calificar_establecimiento('cc200000-0000-0000-0000-000000000001', $2)" >/dev/null 2>>"$ERRORES" || true
}

# A) La misma persona envía $PARALELO solicitudes a la vez con valores distintos.
U1=cc100000-0000-0000-0000-000000000001
for i in $(seq 1 "$PARALELO"); do llamar "$U1" $(( (i % 5) + 1 )) & done; wait
FILAS=$("${PSQL[@]}" -c "select count(*) from cercly_calificaciones_privado.calificaciones where usuario_id='$U1'")
TOTAL=$("${PSQL[@]}" -c "select total from public.resumen_calificaciones")
echo "A) misma persona x$PARALELO simultáneas -> filas=$FILAS total_resumen=$TOTAL (esperado 1 y 1)"

# B) $PARALELO personas distintas a la vez: sin pérdidas en el resumen.
for i in $(seq 2 "$PARALELO"); do llamar "cc100000-0000-0000-0000-$(printf '%012d' "$i")" $(( (i % 5) + 1 )) & done; wait
"${PSQL[@]}" -c "select format('B) %s personas simultáneas -> resumen total=%s suma=%s | recálculo total=%s suma=%s',
  $PARALELO, r.total, r.suma, (select count(*) from cercly_calificaciones_privado.calificaciones),
  (select sum(estrellas) from cercly_calificaciones_privado.calificaciones)) from public.resumen_calificaciones r"

# C) Ediciones y borrados simultáneos mezclados.
for i in $(seq 2 "$PARALELO"); do
  u="cc100000-0000-0000-0000-$(printf '%012d' "$i")"
  if (( i % 3 == 0 )); then
    "${PSQL[@]}" -c "set role authenticated; select set_config('request.jwt.claims', json_build_object('sub','$u','session_id','$u')::text, false); select public.eliminar_mi_calificacion('cc200000-0000-0000-0000-000000000001')" >/dev/null 2>>"$ERRORES" &
  else llamar "$u" 5 & fi
done; wait
"${PSQL[@]}" -c "select format('C) ediciones/borrados mezclados -> resumen total=%s suma=%s | recálculo total=%s suma=%s',
  r.total, r.suma, (select count(*) from cercly_calificaciones_privado.calificaciones where not excluida),
  (select sum(estrellas) from cercly_calificaciones_privado.calificaciones where not excluida)) from public.resumen_calificaciones r"
echo "Errores registrados: $(grep -c ERROR "$ERRORES" || true)"
grep ERROR "$ERRORES" | sort | uniq -c | head -5 || true
rm -f "$ERRORES"
if [ -z "${CERCLY_CONTENEDOR:-}" ]; then
  psql -X -q -h "$HOST" -p "${PGPORT:-5432}" -U postgres -d postgres -c "drop database $BASE with (force)"
fi
