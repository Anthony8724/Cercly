#!/usr/bin/env bash
# Bloque 8. Prueba HTTP de esquemas expuestos (solo lectura, sin efectos).
#
# Pide a PostgREST la RPC cercly_busqueda.candidatos con el perfil
# «Content-Profile: cercly_busqueda» y la clave anon PÚBLICA. Si el esquema no
# está expuesto, PostgREST rechaza la petición antes de llegar a la base con
# PGRST106 («The schema must be one of the following: ...»). Ese es el único
# resultado aceptable. Cualquier otra respuesta (200, 4xx de la función, error
# de red...) significa NO DESPLEGAR.
#
# Variables (nunca se imprimen ni se escriben en disco):
#   SUPABASE_URL_STAGING       https://<ref>.supabase.co
#   SUPABASE_ANON_KEY_STAGING  clave anon/publishable pública de Staging
#
# La clave viaja a curl por la entrada estándar (--config -), no en la línea de
# órdenes. La salida solo muestra el estado HTTP, el código de PostgREST y el
# veredicto; el mensaje se filtra para no repetir la URL.
#
# Salida: 0 = esquema no expuesto (correcto); 1 = no desplegar; 2 = uso.

set -euo pipefail

: "${SUPABASE_URL_STAGING:?Falta SUPABASE_URL_STAGING}"
: "${SUPABASE_ANON_KEY_STAGING:?Falta SUPABASE_ANON_KEY_STAGING}"

case "$SUPABASE_URL_STAGING" in
  https://*) ;;
  http://127.0.0.1:*) ;;  # solo para la prueba local del propio script
  *) echo "SUPABASE_URL_STAGING debe empezar por https://" >&2; exit 2 ;;
esac

cuerpo=$(mktemp)
trap 'rm -f "$cuerpo"' EXIT

# Parámetros vacíos: si por error el esquema estuviera expuesto, la función
# solo leería; aun así, esa respuesta ya es un «no desplegar».
estado=$(
  printf '%s\n' \
    "url = \"${SUPABASE_URL_STAGING%/}/rest/v1/rpc/candidatos\"" \
    "header = \"apikey: ${SUPABASE_ANON_KEY_STAGING}\"" \
    "header = \"Authorization: Bearer ${SUPABASE_ANON_KEY_STAGING}\"" \
    'header = "Content-Profile: cercly_busqueda"' \
    'header = "Content-Type: application/json"' \
    'request = "POST"' \
    'data = "{}"' |
    curl --silent --show-error --max-time 20 --config - \
      --output "$cuerpo" --write-out '%{http_code}' 2>/dev/null
) || estado="sin-respuesta"

codigo=$(python3 -I -c '
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    print(d.get("code", "") if isinstance(d, dict) else "")
except Exception:
    print("")
' "$cuerpo")
mensaje=$(python3 -I -c '
import json, re, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    m = str(d.get("message", "")) if isinstance(d, dict) else ""
except Exception:
    m = ""
print(re.sub(r"https?://\S+", "<url>", m)[:200])
' "$cuerpo")

echo "HTTP: $estado"
echo "Código PostgREST: ${codigo:-<ninguno>}"
echo "Mensaje: ${mensaje:-<vacío>}"

if [ "$codigo" = "PGRST106" ] ||
   { [ -z "$codigo" ] && grep -qi "schema must be one of" <<<"$mensaje"; }; then
  echo "VEREDICTO: cercly_busqueda NO está expuesto (correcto)."
  exit 0
fi
echo "VEREDICTO: respuesta inesperada. NO DESPLEGAR y avisar al titular."
exit 1
