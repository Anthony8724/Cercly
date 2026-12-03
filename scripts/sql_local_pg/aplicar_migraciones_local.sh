#!/usr/bin/env bash
# Crea una base desechable en un PostgreSQL LOCAL, emula la plataforma Supabase
# y aplica todas las migraciones versionadas en orden.
#
# Uso: PGHOST=/tmp PGPORT=54329 scripts/sql_local_pg/aplicar_migraciones_local.sh [base]
#
# Se niega a ejecutarse contra hosts remotos: solo socket Unix o localhost.
set -euo pipefail

BASE="${1:-cercly_local}"
HOST="${PGHOST:-/tmp}"
case "$HOST" in
  /*|localhost|127.0.0.1) ;;
  *) echo "Rechazado: PGHOST=$HOST no es local." >&2; exit 2 ;;
esac

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -h "$HOST" -p "${PGPORT:-5432}" -U postgres)

"${PSQL[@]}" -d postgres -c "drop database if exists $BASE with (force)" >/dev/null
"${PSQL[@]}" -d postgres -c "create database $BASE" >/dev/null
"${PSQL[@]}" -d "$BASE" -f "$RAIZ/supabase/tests/local/plataforma_supabase_local.sql" >/dev/null

VERSION_MAYOR=$("${PSQL[@]}" -d "$BASE" -tAc "show server_version_num" | cut -c1-2)

# Producción usa PostgreSQL 17. En un servidor local 16 el privilegio MAINTAIN
# (introducido en 17) no existe: se elimina solo de la copia en memoria.
adaptar() {
  if [ "$VERSION_MAYOR" -lt 17 ]; then
    sed -E 's/,[[:space:]]*MAINTAIN//Ig; s/MAINTAIN,[[:space:]]*//Ig'
  else
    cat
  fi
}

total=0
for archivo in "$RAIZ"/supabase/migrations/*.sql; do
  if ! salida=$(adaptar <"$archivo" | "${PSQL[@]}" -d "$BASE" 2>&1); then
    echo "FALLO en $(basename "$archivo"):" >&2
    echo "$salida" | grep -E 'ERROR|psql:' | head -5 >&2
    exit 1
  fi
  total=$((total + 1))
done
echo "Migraciones aplicadas: $total en $BASE"
