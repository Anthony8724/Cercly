#!/usr/bin/env bash
# Aplica todas las migraciones y ejecuta todas las suites pgTAP en un contenedor
# supabase/postgres 17 NUEVO, sin red y desechable. Solo datos sintéticos.
#
# Uso:
#   scripts/sql_local_pg/suites_supabase_pg17.sh [RAIZ] [SALIDA]
#     RAIZ   árbol con supabase/migrations, supabase/tests y scripts/sql
#            (por defecto, este repositorio). Sirve para comparar otra rama
#            exportada con `git archive`.
#     SALIDA directorio de evidencias (TAP por suite y resumen.tsv).
#   MANTENER=1 deja el contenedor vivo e imprime su nombre (para la prueba de
#   concurrencia); hay que detenerlo después con `podman stop`.
#   USUARIO_SUITES=supabase_admin ejecuta las suites como ese rol (el harness
#   oficial test_supabase_security_local.py lo hace así); por defecto postgres.
#   IMAGEN=<ref> cambia la imagen local (por defecto la fijada en
#   scripts/test_supabase_security_local.py). Nunca descarga imágenes.
#
# Nunca acepta un host remoto: todo pasa por `podman exec` hacia 127.0.0.1
# dentro de un contenedor con --network none.
set -euo pipefail

RAIZ_REPO="$(cd "$(dirname "$0")/../.." && pwd)"
RAIZ="$(cd "${1:-$RAIZ_REPO}" && pwd)"
SALIDA="${2:-$(mktemp -d -t cercly-suites-pg17-XXXXXX)}"
IMAGEN="${IMAGEN:-public.ecr.aws/supabase/postgres@sha256:0450166354dc9c1d25f0322ac8b580774d4fb0184d2b087f6e4fe9499c66cf53}"
NOMBRE="cercly-suites-pg17-$(date +%s)-$$"
mkdir -p "$SALIDA"

# Evita motores remotos configurados en el entorno.
unset CONTAINER_HOST CONTAINER_CONNECTION DOCKER_HOST
PODMAN=(podman --remote=false)
psql_c() { # usuario [args...] < sql
  local usuario="$1"; shift
  "${PODMAN[@]}" exec -i "$NOMBRE" psql -X -h 127.0.0.1 -U "$usuario" -d postgres "$@"
}

limpiar() { [ "${MANTENER:-0}" = 1 ] || "${PODMAN[@]}" stop -t 2 "$NOMBRE" >/dev/null 2>&1 || true; }
trap limpiar EXIT

"${PODMAN[@]}" run -d --rm --pull=never --network none --name "$NOMBRE" \
  -e POSTGRES_PASSWORD=cercly-local-audit-only "$IMAGEN" >/dev/null
for _ in $(seq 120); do
  "${PODMAN[@]}" exec "$NOMBRE" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1 && break
  sleep 0.5
done
# La imagen reinicia PostgreSQL al terminar sus scripts de arranque.
sleep 3
for _ in $(seq 120); do
  psql_c postgres -Atc 'select 1' >/dev/null 2>&1 && break
  sleep 0.5
done

echo "Contenedor: $NOMBRE (sin red)"
psql_c postgres -Atc 'show server_version' | sed 's/^/PostgreSQL: /'

psql_c supabase_admin -q -v ON_ERROR_STOP=1 \
  < "$RAIZ/scripts/sql/security_platform_bootstrap.sql" > "$SALIDA/00_bootstrap.log" 2>&1

total=0
for archivo in "$RAIZ"/supabase/migrations/*.sql; do
  if ! psql_c postgres -q -v ON_ERROR_STOP=1 < "$archivo" > "$SALIDA/mig_$(basename "$archivo" .sql).log" 2>&1; then
    echo "FALLO en migración $(basename "$archivo"); ver $SALIDA" >&2
    exit 1
  fi
  total=$((total + 1))
done
echo "Migraciones aplicadas: $total"
echo "Suites ejecutadas como: ${USUARIO_SUITES:-postgres}"

printf 'suite\tplan\tok\tnot_ok\terror\testado\n' > "$SALIDA/resumen.tsv"
for suite in "$RAIZ"/supabase/tests/*_test.sql; do
  nombre="$(basename "$suite" .sql)"
  log="$SALIDA/$nombre.tap"
  psql_c "${USUARIO_SUITES:-postgres}" -At -v ON_ERROR_STOP=1 < "$suite" > "$log" 2>&1 || true
  plan=$(grep -oE '^1\.\.[0-9]+' "$log" | head -1 | cut -c4- || true)
  ok=$(grep -cE '^ok [0-9]+' "$log" || true)
  nok=$(grep -cE '^not ok [0-9]+' "$log" || true)
  err=$(grep -m1 -oE 'ERROR: +[^ ].{0,90}' "$log" | tr '\t' ' ' || true)
  estado=PASS
  if [ -n "$err" ] || [ "$nok" -gt 0 ] || [ -z "$plan" ] || [ "$plan" != "$ok" ]; then estado=FAIL; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$nombre" "${plan:--}" "$ok" "$nok" "${err:--}" "$estado" >> "$SALIDA/resumen.tsv"
done

column -t -s $'\t' "$SALIDA/resumen.tsv" | cut -c1-170
awk -F'\t' 'NR>1 {ok+=$3; nok+=$4; if ($6=="PASS") p++; else f++}
  END {printf "Total comprobaciones ok=%d not_ok=%d | suites PASS=%d FAIL=%d\n", ok, nok, p, f}' "$SALIDA/resumen.tsv"
echo "Evidencias: $SALIDA"
[ "${MANTENER:-0}" = 1 ] && echo "MANTENIDO=$NOMBRE"
exit 0
