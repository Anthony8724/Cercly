#!/usr/bin/env bash
# Mide el buscador v2 en un contenedor local desechable con dos perfiles.
#
#   PERFIL=extremo  (por defecto) 50 000 fichas sintéticas por todo Ecuador;
#                   cada término coincide con ≈ 9 % de las fichas.
#   PERFIL=realista fixture público OSM de Tulcán (supabase/seed) promovido y
#                   habilitado como en el harness, más fichas sintéticas
#                   alrededor de Tulcán; cada término coincide con ≈ 1,3 %.
#
# Uso: CERCLY_CONTENEDOR=<nombre> [PERFIL=realista] [N=20000] \
#        scripts/sql_local_pg/rendimiento_busqueda_local.sh
# El contenedor debe venir de suites_supabase_pg17.sh con MANTENER=1 (sin red).
# La carga OSM queda en ese contenedor desechable; las fichas sintéticas se
# revierten al terminar.
set -euo pipefail
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
: "${CERCLY_CONTENEDOR:?Indica CERCLY_CONTENEDOR (contenedor local desechable)}"
unset CONTAINER_HOST CONTAINER_CONNECTION DOCKER_HOST
red=$(podman --remote=false inspect "$CERCLY_CONTENEDOR" --format '{{.HostConfig.NetworkMode}}')
[ "$red" = none ] || { echo "El contenedor debe estar sin red (está: $red)" >&2; exit 1; }
psql_c() { podman --remote=false exec -i "$CERCLY_CONTENEDOR" psql -X -h 127.0.0.1 -U supabase_admin -d postgres -v ON_ERROR_STOP=1 "$@"; }

PERFIL="${PERFIL:-extremo}"
case "$PERFIL" in
  extremo)  args=(-v n="${N:-50000}" -v vocab=32 -v k=3) ;;
  realista)
    args=(-v n="${N:-20000}" -v vocab=150 -v k=2 -v lat0=0.78 -v lon0=-77.75 -v paso=0.0001)
    if [ "$(psql_c -Atc "select count(*) from public.establecimientos where fuente = 'osm'")" = 0 ]; then
      csv_original="\\copy importacion_osm_tulcan_raw from 'supabase/seed/importacion_osm_tulcan.csv' with (format csv, header true, encoding 'UTF8')"
      for f in cargar_staging promover_establecimientos habilitar_osm_pruebas_local; do
        sql="$(cat "$RAIZ/supabase/importacion_osm_tulcan/$f.sql")"
        if [ "$f" = cargar_staging ]; then
          grep -qF "$csv_original" <<<"$sql" || { echo "Cambió el cargador CSV" >&2; exit 1; }
          sql="${sql/"$csv_original"/"copy importacion_osm_tulcan_raw from stdin with (format csv, header true, encoding 'UTF8');
$(cat "$RAIZ/supabase/seed/importacion_osm_tulcan.csv")
\\."}"
        fi
        psql_c -q <<<"$sql" >/dev/null
      done
    fi ;;
  *) echo "PERFIL debe ser extremo o realista" >&2; exit 1 ;;
esac
echo "Perfil: $PERFIL"
psql_c "${args[@]}" < "$RAIZ/scripts/sql_local_pg/rendimiento_busqueda_local.sql"
