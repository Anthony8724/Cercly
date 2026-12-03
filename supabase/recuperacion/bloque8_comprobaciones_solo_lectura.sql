-- Comprobaciones de SOLO LECTURA del Bloque 8 (Staging primero).
--
-- Uso (con autorización y la cadena de conexión fuera de cualquier archivo):
--   psql "$URL_STAGING" -X -v fase=antes   -f supabase/recuperacion/bloque8_comprobaciones_solo_lectura.sql > antes.txt
--   psql "$URL_STAGING" -X -v fase=despues -f supabase/recuperacion/bloque8_comprobaciones_solo_lectura.sql > despues.txt
--
-- Todo corre en una transacción READ ONLY que termina en ROLLBACK: no escribe
-- nada aunque se ejecute con un rol con privilegios. Las consultas a objetos que
-- pueden no existir usan to_regclass/to_regprocedure para no fallar.

\set ON_ERROR_STOP on
\pset pager off
begin read only;
set local statement_timeout = '30s';

\echo '== 1. Historial de migraciones'
select count(*) as migraciones,
       max(version) as ultima,
       count(*) filter (where version in ('20261203090000', '20261203120000', '20261203150000')) as lote_bloque8,
       count(*) filter (where version in ('20261125214746', '20261126022222', '20261126122041',
                                          '20261128085703', '20261202230000')) as fuera_de_produccion
  from supabase_migrations.schema_migrations;
-- antes:   migraciones = 51, ultima = 20261128145952, lote_bloque8 = 0, fuera_de_produccion = 0
-- despues: migraciones = 54, ultima = 20261203150000, lote_bloque8 = 3, fuera_de_produccion = 0
-- Cualquier otro resultado: NO desplegar (o no dar por bueno) y avisar al titular.

\echo '== 2. Esquemas expuestos (INFORMATIVO; decide la prueba HTTP bloque8_esquemas_expuestos_http.sh)'
select rolname, rolconfig from pg_roles where rolname = 'authenticator';
-- Solo dato informativo: en Supabase la lista real la fija la configuración de la
-- API. La prueba decisiva es la HTTP (PGRST106 con Content-Profile: cercly_busqueda).

\echo '== 3. Extensiones'
select e.extname, n.nspname as esquema, e.extversion
  from pg_extension e join pg_namespace n on n.oid = e.extnamespace
 where e.extname in ('pg_trgm', 'unaccent', 'postgis', 'pgcrypto')
 order by 1;
select name, default_version, installed_version
  from pg_available_extensions where name in ('pg_trgm', 'unaccent') order by 1;
-- antes: anotar si pg_trgm/unaccent ya existían (decide si la reversión puede quitarlas).
--        Si existen en un esquema distinto de extensions: NO desplegar y consultar.
-- despues: ambas en el esquema extensions.

\echo '== 4. Objetos que el lote crea (antes: todos nulos; despues: todos presentes)'
select to_regnamespace('cercly_calificaciones_privado') is not null as esquema_calificaciones,
       to_regnamespace('cercly_busqueda') is not null as esquema_busqueda,
       to_regnamespace('cercly_ofertas_privado') is not null as esquema_ofertas,
       to_regclass('public.resumen_calificaciones') is not null as resumen_calificaciones,
       to_regclass('public.ofertas_establecimiento') is not null as ofertas_establecimiento,
       to_regprocedure('public.calificar_establecimiento(uuid,integer)') is not null as rpc_calificar,
       to_regprocedure('public.admin_moderar_calificacion(uuid,text,text)') is not null as rpc_moderar,
       to_regprocedure('public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)') is not null as rpc_buscar_v2,
       to_regprocedure('public.sugerencias_busqueda(text,integer)') is not null as rpc_sugerencias,
       to_regprocedure('public.guardar_oferta_establecimiento(uuid,text,text,text,boolean,uuid)') is not null as rpc_guardar_oferta;

\echo '== 5. Restricción de tipos de denuncia'
select to_regclass('cercly_ugc_privado.denuncias') is not null as existe_tabla_denuncias,
       (select pg_get_constraintdef(oid) from pg_constraint
         where conrelid = to_regclass('cercly_ugc_privado.denuncias') and conname = 'denuncias_tipo_check') as restriccion;
-- antes:   establecimiento, fotografia, promocion, propietario
-- despues: los mismos más oferta

\echo '== 6. Volumen de las tablas indexadas (estimar el bloqueo de los índices GIN)'
select 'public.establecimientos' as tabla, count(*) as filas from public.establecimientos
union all select 'public.promociones', count(*) from public.promociones;
select c.oid::regclass as tabla, c.reltuples::bigint as filas_estimadas,
       pg_size_pretty(pg_total_relation_size(c.oid)) as tamano
  from pg_class c
 where c.oid in ('public.establecimientos'::regclass, 'public.promociones'::regclass)
 order by 1;

\echo '== 7. Índices del buscador'
select indexrelid::regclass as indice, indisvalid as valido
  from pg_index
 where indexrelid::regclass::text in ('establecimientos_busqueda_fts_idx', 'establecimientos_busqueda_trgm_idx',
                                      'establecimientos_publicos_nombre_idx', 'promociones_busqueda_fts_idx',
                                      'ofertas_busqueda_fts_idx')
 order by 1;
-- despues: 5 filas, todas válidas.

\echo '== 8. RLS y permisos (despues)'
select c.oid::regclass as tabla, c.relrowsecurity as rls
  from pg_class c
 where c.oid in (select to_regclass(t) from unnest(array[
         'public.resumen_calificaciones', 'public.ofertas_establecimiento',
         'cercly_calificaciones_privado.calificaciones', 'cercly_calificaciones_privado.moderacion',
         'cercly_busqueda.sinonimos', 'cercly_busqueda.terminos_ignorados']) t)
 order by 1;
-- despues: todas con rls = true.
select r.rol, f.funcion,
       has_function_privilege(r.rol, f.funcion, 'execute') as ejecuta
  from unnest(array['anon', 'authenticated']) r(rol)
  cross join unnest(array[
         'public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)',
         'public.sugerencias_busqueda(text,integer)',
         'public.calificar_establecimiento(uuid,integer)',
         'public.admin_moderar_calificacion(uuid,text,text)',
         'public.admin_calificaciones_establecimiento(uuid,integer,integer)',
         'public.estadisticas_calificaciones_establecimiento(uuid)',
         'public.guardar_oferta_establecimiento(uuid,text,text,text,boolean,uuid)']) f(funcion)
 where to_regprocedure(f.funcion) is not null
 order by 2, 1;
-- despues esperado: anon ejecuta solo buscar_establecimientos_v2 y sugerencias_busqueda;
-- authenticated ejecuta todas (cada RPC valida sesión, rol y propiedad por dentro).
select r.rol,
       has_table_privilege(r.rol, 'cercly_calificaciones_privado.calificaciones', 'select') as lee_calificaciones,
       has_table_privilege(r.rol, 'public.resumen_calificaciones', 'insert') as escribe_resumen,
       has_table_privilege(r.rol, 'public.ofertas_establecimiento', 'insert') as escribe_ofertas
  from unnest(array['anon', 'authenticated']) r(rol)
 where to_regclass('public.ofertas_establecimiento') is not null;
-- despues esperado: todo false (ningún cliente escribe tablas; las calificaciones
-- individuales no se leen).

\echo '== 9. Eliminación de cuentas: FK privadas hacia auth.users sin reconocer (debe dar 0 filas)'
-- Misma guarda que la suite calificaciones_establecimientos_test (las FK de public
-- las cubre la política de supresión, no esta lista).
select n.nspname || '.' || t.relname as tabla, c.conname
  from pg_constraint c
  join pg_class t on t.oid = c.conrelid
  join pg_namespace n on n.oid = t.relnamespace
 where c.contype = 'f' and c.confrelid = 'auth.users'::regclass
   and n.nspname like 'cercly\_%'
   and not cercly_account_private.es_referencia_identidad_plataforma(c.oid)
   and not cercly_account_private.es_referencia_fcm_cascada(c.oid);
select cercly_account_private.tiene_dependencias('00000000-0000-0000-0000-000000000000') as revision_global;
-- revision_global debe ser false: el lote no obliga a revisar a mano cada supresión.

\echo '== 10. Humo del buscador como anon (solo con -v fase=despues)'
select :'fase' = 'despues' as es_despues \gset
\if :es_despues
set local role anon;
select count(*) as resultados_farmacia
  from public.buscar_establecimientos_v2('farmacia', null, null, null, null, null, false, 5, 0);
select count(*) as sugerencias_far from public.sugerencias_busqueda('far', 6);
reset role;
\endif

rollback;
