-- Calificaciones por estrellas. Solo base local desechable con datos
-- sintéticos (dominio cercly.test). Nunca ejecutar en un proyecto alojado.
begin;
set local search_path = public, extensions;
select no_plan();

-- Identidades sintéticas con sesión vigente.
insert into auth.users(id, email, raw_user_meta_data, created_at) values
 ('ca100000-0000-0000-0000-000000000001', 'cal-owner@cercly.test',  '{}', now() - interval '90 days'),
 ('ca100000-0000-0000-0000-000000000002', 'cal-rater@cercly.test',  '{}', now() - interval '90 days'),
 ('ca100000-0000-0000-0000-000000000003', 'cal-rater2@cercly.test', '{}', now() - interval '90 days'),
 ('ca100000-0000-0000-0000-000000000004', 'cal-admin@cercly.test',  '{}', now() - interval '90 days'),
 ('ca100000-0000-0000-0000-000000000005', 'cal-member@cercly.test', '{}', now() - interval '90 days'),
 ('ca100000-0000-0000-0000-000000000006', 'cal-bulk@cercly.test',   '{}', now());
insert into auth.sessions(id, user_id, created_at) select id, id, now() from auth.users where email like 'cal-%@cercly.test';
insert into public.usuarios(id, nombre)
select id, 'Persona ' || right(id::text, 1) from auth.users
where email like 'cal-%@cercly.test'
on conflict (id) do nothing;
update public.usuarios set rol = 'administrador' where id = 'ca100000-0000-0000-0000-000000000004';

-- 1 aprobado/publicable, 2 pendiente, 3 no publicable, 4 retirado,
-- 5 de responsable bloqueado por rater, 6 OSM sin propietario, 7..40 cuota.
insert into public.establecimientos(id, propietario_id, categoria_id, nombre, direccion, latitud, longitud, estado, publicable)
select ('ca200000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
       case when i = 5 then 'ca100000-0000-0000-0000-000000000003'::uuid
            else 'ca100000-0000-0000-0000-000000000001'::uuid end,
       (select id from public.categorias order by orden limit 1),
       'Negocio calificable ' || i, 'Dirección sintética', 0.81, -77.72,
       case when i = 2 then 'pendiente' else 'aprobado' end::public.estado_establecimiento,
       i not in (2, 3)
from generate_series(1, 40) i where i <> 6;
insert into public.establecimientos(id, propietario_id, categoria_id, nombre, direccion, latitud, longitud,
  estado, publicable, fuente, osm_type, osm_id, estado_reclamo)
values ('ca200000-0000-0000-0000-000000000006', null, (select id from public.categorias order by orden limit 1),
  'Negocio calificable 6', 'Dirección sintética', 0.81, -77.72, 'aprobado', true,
  'osm', 'node', 990000006, 'no_reclamado');
insert into public.miembros_establecimiento(establecimiento_id, usuario_id, rol, activo)
values ('ca200000-0000-0000-0000-000000000001', 'ca100000-0000-0000-0000-000000000005', 'editor', true);
insert into cercly_ugc_privado.retirados(tipo, objetivo_id)
values ('establecimiento', 'ca200000-0000-0000-0000-000000000004');
insert into cercly_ugc_privado.bloqueos(usuario_id, bloqueado_id, referencia)
values ('ca100000-0000-0000-0000-000000000002', 'ca100000-0000-0000-0000-000000000003', 'prueba');

create function pg_temp.como(p_usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_usuario, 'session_id', p_usuario, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_usuario::text, true);
end $$;
grant execute on function pg_temp.como(uuid) to authenticated, anon;

-- Catálogo y permisos -------------------------------------------------------
select ok(not has_schema_privilege('authenticated', 'cercly_calificaciones_privado', 'usage'), 'esquema privado sin uso para authenticated');
select ok(not has_schema_privilege('anon', 'cercly_calificaciones_privado', 'usage'), 'esquema privado sin uso para anon');
select ok(not has_table_privilege('authenticated', 'cercly_calificaciones_privado.calificaciones', 'select'), 'sin lectura directa de calificaciones individuales');
select ok(not has_table_privilege('service_role', 'cercly_calificaciones_privado.calificaciones', 'insert'), 'service_role tampoco escribe por API');
select ok(not has_table_privilege('authenticated', 'public.resumen_calificaciones', 'insert'), 'cliente no inserta resumen');
select ok(not has_table_privilege('authenticated', 'public.resumen_calificaciones', 'update'), 'cliente no modifica promedio ni contador');
select ok(not has_table_privilege('authenticated', 'public.resumen_calificaciones', 'delete'), 'cliente no borra resumen');
select ok(not has_column_privilege('anon', 'public.resumen_calificaciones', 'estrellas_1', 'select'), 'distribución fuera de la API pública');
select ok(has_column_privilege('anon', 'public.resumen_calificaciones', 'promedio', 'select'), 'promedio legible públicamente');
select ok(not has_function_privilege('anon', 'public.calificar_establecimiento(uuid,integer)', 'execute'), 'anon no puede calificar');
select ok(not has_function_privilege('authenticated', 'cercly_calificaciones_privado.aplicar_delta(uuid,smallint,integer)', 'execute'), 'helper de resumen no invocable');
select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'cercly_calificaciones_privado' and p.prosecdef
     and not exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')),
  0, 'toda función SECURITY DEFINER fija search_path vacío');
select ok(not cercly_account_private.tiene_dependencias('00000000-0000-0000-0000-000000000000'),
  'las FK nuevas no fuerzan revisión global de eliminación');
-- Guarda contra redefiniciones de la lista que pierdan filas de otras ramas.
select is(
  (select string_agg(n.nspname || '.' || t.relname || '.' || c.conname, ', ')
   from pg_constraint c
   join pg_class t on t.oid = c.conrelid
   join pg_namespace n on n.oid = t.relnamespace
   where c.contype = 'f' and c.confrelid = 'auth.users'::regclass
     and n.nspname like 'cercly\_%'
     and not cercly_account_private.es_referencia_identidad_plataforma(c.oid)
     and not cercly_account_private.es_referencia_fcm_cascada(c.oid)),
  null, 'toda FK privada hacia auth.users está reconocida por la eliminación de cuentas');

-- Anónimo -------------------------------------------------------------------
set local role anon;
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5)$$,
  '42501', null, 'rechaza usuario no autenticado');
reset role;

-- Altas válidas y validación de rango ---------------------------------------
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000002');
select is(public.mi_calificacion_establecimiento('ca200000-0000-0000-0000-000000000001'), null::smallint, 'sin calificación propia inicial');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 0)$$, '22023', null, 'rechaza 0 estrellas');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 6)$$, '22023', null, 'rechaza 6 estrellas');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', -3)$$, '22023', null, 'rechaza negativos');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', '4.5')$$, '22P02', null, 'rechaza decimales como los enviaría PostgREST');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', null)$$, '22023', null, 'rechaza nulo');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 1)->>'nueva', 'true', 'registra calificación de 1 estrella');
select is(public.mi_calificacion_establecimiento('ca200000-0000-0000-0000-000000000001'), 1::smallint, 'consulta su propia calificación');
select results_eq($$select total, promedio from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values (1, 1.00::numeric(3,2))$$, 'promedio y contador tras la primera calificación');

-- Edición: no incrementa contador ni duplica.
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5)->>'nueva', 'false', 'segunda llamada edita, no crea');
select results_eq($$select total, promedio from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values (1, 5.00::numeric(3,2))$$, 'editar no incrementa contador y actualiza promedio');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5)->>'total', '1', 'repetir el mismo valor es idempotente');

-- Restricciones de establecimiento.
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000002', 4)$$, 'P0002', null, 'rechaza establecimiento pendiente');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000003', 4)$$, 'P0002', null, 'rechaza establecimiento no publicable');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000004', 4)$$, 'P0002', null, 'rechaza establecimiento retirado por moderación');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000005', 4)$$, 'P0002', null, 'respeta el bloqueo del responsable');
select throws_ok($$select public.calificar_establecimiento('ca2fffff-0000-0000-0000-000000000099', 4)$$, 'P0002', null, 'rechaza establecimiento inexistente');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000006', 4)->>'nueva', 'true', 'permite calificar fichas OSM sin propietario');

-- Sesión revocada.
reset role;
delete from auth.sessions where id = 'ca100000-0000-0000-0000-000000000003';
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000003');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 3)$$, '28000', null, 'rechaza sesión revocada aunque el JWT conserve el sub');
reset role;
insert into auth.sessions(id, user_id, created_at) values ('ca100000-0000-0000-0000-000000000003', 'ca100000-0000-0000-0000-000000000003', now());
set local role authenticated;

-- Segunda persona: promedio real.
select pg_temp.como('ca100000-0000-0000-0000-000000000003');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 4)->>'total', '2', 'segunda persona incrementa el contador');
select results_eq($$select total, promedio from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values (2, 4.50::numeric(3,2))$$, 'promedio calculado desde datos reales');
-- No puede tocar la calificación ajena: solo existe su propia fila.
select is(public.eliminar_mi_calificacion('ca200000-0000-0000-0000-000000000006'), false, 'eliminar sin calificación propia no afecta la ajena');
select results_eq($$select total from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000006'$$,
  $$values (1)$$, 'la calificación ajena sigue intacta');
-- Lectura pública sin identidades.
select is((select count(*)::int from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'), 1, 'authenticated lee el resumen público');
select throws_ok($$select usuario_id from cercly_calificaciones_privado.calificaciones$$, '42501', null, 'no puede consultar identidades de quien calificó');
select throws_ok($$update public.resumen_calificaciones set total = 999$$, '42501', null, 'no puede manipular contador por REST');
select throws_ok($$select estrellas_5 from public.resumen_calificaciones$$, '42501', null, 'no lee distribución por REST');
select throws_ok($$select public.estadisticas_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')$$, '42501', null, 'un cliente no ve estadísticas de un negocio ajeno');

-- Propietario y miembro -----------------------------------------------------
select pg_temp.como('ca100000-0000-0000-0000-000000000001');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5)$$, '42501', null, 'propietario no califica su negocio por API directa');
select pg_temp.como('ca100000-0000-0000-0000-000000000005');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5)$$, '42501', null, 'miembro activo tampoco puede calificar');
select pg_temp.como('ca100000-0000-0000-0000-000000000001');
select is(public.estadisticas_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001'),
  jsonb_build_object('total', 2, 'promedio', 4.50, 'distribucion', jsonb_build_object('1',0,'2',0,'3',0,'4',1,'5',1),
    'ultimos_30_dias', 2, 'actualizado_en',
    (select actualizado_en from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001')),
  'propietario ve total, promedio y distribución real');
select ok(public.estadisticas_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')::text !~ 'ca100000', 'las estadísticas no exponen identidades');
select throws_ok($$select public.admin_moderar_calificacion((select '00000000-0000-0000-0000-000000000000'::uuid), 'excluir', 'motivo suficientemente largo')$$,
  '42501', null, 'propietario no puede moderar calificaciones');

-- Eliminación propia ----------------------------------------------------------
select pg_temp.como('ca100000-0000-0000-0000-000000000003');
select is(public.eliminar_mi_calificacion('ca200000-0000-0000-0000-000000000001'), true, 'elimina su propia calificación');
select results_eq($$select total, promedio from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values (1, 5.00::numeric(3,2))$$, 'eliminar actualiza promedio y contador');
select pg_temp.como('ca100000-0000-0000-0000-000000000002');
select is(public.eliminar_mi_calificacion('ca200000-0000-0000-0000-000000000001'), true, 'el último autor elimina la suya');
select is((select count(*)::int from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'), 0,
  'sin calificaciones vigentes no queda fila: la app muestra «Sin calificaciones»');

-- Administración ----------------------------------------------------------------
select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 2);
select pg_temp.como('ca100000-0000-0000-0000-000000000003');
select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 5);
select pg_temp.como('ca100000-0000-0000-0000-000000000004');
select is(jsonb_array_length(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')), 2, 'admin lista calificaciones del negocio');
select ok(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')::text !~ '(ca100000|usuario_id|email)', 'listado administrativo sin identidades');
-- Sesión de administrador antigua: moderar exige sesión reciente, como
-- ugc_revisar_denuncia; el listado no, como ugc_denuncias_admin.
reset role;
update auth.sessions set created_at = now() - interval '1 hour' where id = 'ca100000-0000-0000-0000-000000000004';
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000004');
select throws_ok($$select public.admin_moderar_calificacion((select (e->>'id')::uuid from jsonb_array_elements(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')) e where e->>'estrellas' = '2'), 'excluir', 'Patrón de votos automatizados detectado')$$,
  '42501', 'Administrador con sesión reciente requerido', 'una sesión de administrador antigua no puede moderar');
select is(jsonb_array_length(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')), 2,
  'el listado administrativo no exige sesión reciente, como ugc_denuncias_admin');
select is((select count(*)::int from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001' and total = 2), 1,
  'el intento rechazado no cambia el resumen');
reset role;
update auth.sessions set created_at = now() where id = 'ca100000-0000-0000-0000-000000000004';
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000004');
select throws_ok($$select public.admin_moderar_calificacion((select (e->>'id')::uuid from jsonb_array_elements(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')) e where e->>'estrellas' = '2'), 'excluir', 'corto')$$,
  '22023', null, 'moderar exige motivo de al menos 10 caracteres');
select lives_ok($$select public.admin_moderar_calificacion((select (e->>'id')::uuid from jsonb_array_elements(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')) e where e->>'estrellas' = '2'), 'excluir', 'Patrón de votos automatizados detectado')$$,
  'admin con sesión reciente excluye una calificación con motivo');
select results_eq($$select total, promedio from public.resumen_calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values (1, 5.00::numeric(3,2))$$, 'la exclusión sale del promedio sin cambiar estrellas');
select throws_ok($$select public.admin_moderar_calificacion((select (e->>'id')::uuid from jsonb_array_elements(public.admin_calificaciones_establecimiento('ca200000-0000-0000-0000-000000000001')) e where e->>'estrellas' = '2'), 'excluir', 'Repetir exclusión de nuevo')$$,
  'P0002', null, 'no duplica una exclusión');
select ok(not exists(select 1 from pg_proc where proname ~ 'admin.*(cambiar|asignar)_estrellas'), 'no existe vía administrativa para cambiar estrellas');
reset role;
select results_eq($$select accion, actor_id from cercly_calificaciones_privado.moderacion where establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  $$values ('excluir'::text, 'ca100000-0000-0000-0000-000000000004'::uuid)$$, 'la moderación deja traza con actor y motivo');
select is((select estrellas from cercly_calificaciones_privado.calificaciones where excluida), 2::smallint, 'la estrella original se conserva intacta');
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000002');
select is(public.mi_calificacion_establecimiento('ca200000-0000-0000-0000-000000000001'), 2::smallint, 'el autor sigue viendo su calificación excluida');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000001', 3)->>'total', '1', 'editar una excluida no la reincorpora al promedio');

-- Integridad por triggers aunque se escriba con privilegios de mantenimiento.
reset role;
select throws_ok($$update cercly_calificaciones_privado.calificaciones set usuario_id = 'ca100000-0000-0000-0000-000000000003' where usuario_id = 'ca100000-0000-0000-0000-000000000002' and establecimiento_id = 'ca200000-0000-0000-0000-000000000001'$$,
  '42501', null, 'no se puede reasignar la autoría');
select throws_ok($$insert into cercly_calificaciones_privado.calificaciones(establecimiento_id, usuario_id, estrellas) values ('ca200000-0000-0000-0000-000000000006', 'ca100000-0000-0000-0000-000000000002', 3)$$,
  '23505', null, 'restricción única impide duplicados incluso sin RPC');
select throws_ok($$insert into cercly_calificaciones_privado.calificaciones(establecimiento_id, usuario_id, estrellas) values ('ca200000-0000-0000-0000-000000000007', 'ca100000-0000-0000-0000-000000000002', 7)$$,
  '23514', null, 'CHECK impide valores fuera de rango incluso sin RPC');
select is(
  (select count(*)::int from public.resumen_calificaciones r
   cross join lateral (
     select count(*)::int as total, coalesce(sum(estrellas), 0)::int as suma
     from cercly_calificaciones_privado.calificaciones c
     where c.establecimiento_id = r.establecimiento_id and not c.excluida) real
   where r.total <> real.total or r.suma <> real.suma),
  0, 'el resumen coincide con un recálculo completo');

-- Cuota antiabuso -------------------------------------------------------------
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000006');
select lives_ok($$select public.calificar_establecimiento(('ca200000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 4) from generate_series(7, 36) i$$,
  '30 altas diarias permitidas');
select throws_ok($$select public.calificar_establecimiento('ca200000-0000-0000-0000-000000000037', 4)$$, '54000', null, 'la alta 31 en 24 h se rechaza');
select is(public.calificar_establecimiento('ca200000-0000-0000-0000-000000000007', 2)->>'nueva', 'false', 'editar no consume cuota');

-- Eliminación de cuenta y de establecimiento ---------------------------------
reset role;
select ok(not cercly_account_private.tiene_dependencias('ca100000-0000-0000-0000-000000000006'),
  'calificar no convierte la cuenta en dependencia que exija revisión');
-- Flujo oficial de supresión: solicitud con sesión, validación en servidor y
-- borrado autorizado por la guarda existente.
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000006');
select is(public.solicitar_eliminacion_cuenta(), 'pendiente', 'quien calificó puede solicitar su eliminación');
reset role;
select ok(public.validar_eliminacion_cuenta('ca100000-0000-0000-0000-000000000006'), 'el servidor valida la supresión sin revisión manual');
select lives_ok($$delete from auth.users where id = 'ca100000-0000-0000-0000-000000000006'$$, 'la cuenta se suprime con sus cascadas');
select is((select count(*)::int from cercly_calificaciones_privado.calificaciones where usuario_id = 'ca100000-0000-0000-0000-000000000006'), 0,
  'eliminar la cuenta suprime sus calificaciones');
select is((select count(*)::int from public.resumen_calificaciones where establecimiento_id between 'ca200000-0000-0000-0000-000000000008' and 'ca200000-0000-0000-0000-000000000036'), 0,
  'y corrige los resúmenes afectados');
-- Una cuenta administrativa no se suprime de forma automática (guarda
-- existente). Tras retirar el rol sigue el flujo normal.
update public.usuarios set rol = 'usuario' where id = 'ca100000-0000-0000-0000-000000000004';
set local role authenticated;
select pg_temp.como('ca100000-0000-0000-0000-000000000004');
select is(public.solicitar_eliminacion_cuenta(), 'pendiente', 'exadministración puede solicitar eliminación');
reset role;
select ok(public.validar_eliminacion_cuenta('ca100000-0000-0000-0000-000000000004'), 'la traza de moderación no exige revisión manual');
select lives_ok($$delete from auth.users where id = 'ca100000-0000-0000-0000-000000000004'$$, 'la cuenta del moderador se suprime');
select is((select count(*)::int from cercly_calificaciones_privado.moderacion where actor_id is null), 1,
  'la traza de moderación sobrevive sin identidad del actor');
delete from public.establecimientos where id = 'ca200000-0000-0000-0000-000000000006';
select is((select count(*)::int from cercly_calificaciones_privado.calificaciones where establecimiento_id = 'ca200000-0000-0000-0000-000000000006'), 0,
  'eliminar un establecimiento borra sus calificaciones sin error de cascada');

select * from finish();
rollback;
