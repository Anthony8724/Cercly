-- Fixtures sintéticos. El rol de la base simula la verificación de un proveedor.
begin;
select no_plan();

insert into auth.users (id, email, raw_user_meta_data) values
  ('a1000000-0000-4000-8000-000000000001', 'owner@planes.cercly.test', '{}'),
  ('a1000000-0000-4000-8000-000000000002', 'member@planes.cercly.test', '{}'),
  ('a1000000-0000-4000-8000-000000000003', 'reader@planes.cercly.test', '{}');
insert into auth.sessions (id, user_id, created_at)
select id, id, now() from auth.users where email like '%@planes.cercly.test';
insert into public.establecimientos (id, propietario_id, categoria_id, nombre, direccion, latitud, longitud, estado, publicable)
select ('a2000000-0000-4000-8000-00000000000' || i)::uuid,
  case when i = 3 then 'a1000000-0000-4000-8000-000000000002' else 'a1000000-0000-4000-8000-000000000001' end::uuid,
  (select id from public.categorias order by id limit 1), 'Negocio de prueba ' || i, 'Dirección sintética',
  i::double precision / 10, 0, 'aprobado', true
from generate_series(1, 3) i;
insert into public.miembros_establecimiento (establecimiento_id, usuario_id, rol, activo)
values ('a2000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000002', 'editor', true);
insert into public.promociones (id, establecimiento_id, titulo, fecha_inicio, fecha_fin, radio_alerta_metros)
select ('a3000000-0000-4000-8000-00000000000' || i)::uuid,
  case when i in (4, 5) then 'a2000000-0000-4000-8000-000000000002'
    else 'a2000000-0000-4000-8000-000000000001' end::uuid,
  'Promoción sintética ' || i, now() - interval '1 day', now() + interval '45 days', 500
from generate_series(1, 5) i;
select cercly_comercial_privado.fijar_autorizacion('a1000000-0000-4000-8000-000000000001', id, true)
from public.establecimientos where id in ('a2000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002');
select cercly_comercial_privado.fijar_autorizacion(
  'a1000000-0000-4000-8000-000000000002', 'a2000000-0000-4000-8000-000000000003', true
);

-- Migraciones posteriores añadieron tablas al esquema: se exige RLS y ningún
-- privilegio de cliente en todas, en vez de un recuento fijo.
select ok((select count(*) >= 7 and bool_and(c.relrowsecurity)
  and not bool_or(has_table_privilege('anon', c.oid, 'select,insert,update,delete')
               or has_table_privilege('authenticated', c.oid, 'select,insert,update,delete'))
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'cercly_comercial_privado' and c.relkind = 'r'), 'todas las tablas comerciales aplican RLS sin acceso de cliente');
select ok(not has_schema_privilege('authenticated','cercly_comercial_privado','usage')
  and not has_schema_privilege('service_role','cercly_comercial_privado','usage')
  and not has_table_privilege('authenticated','cercly_comercial_privado.derechos','insert')
  and not has_table_privilege('authenticated','cercly_comercial_privado.auditoria','update')
  and not has_function_privilege('authenticated',
    'cercly_comercial_privado.registrar_resultado_compra(uuid,text,text,text,integer,text)','execute')
  and not has_function_privilege('service_role',
    'cercly_comercial_privado.registrar_resultado_compra(uuid,text,text,text,integer,text)','execute'),
  'sin acceso de Data API a tablas o verificación privada');
select ok(not cercly_account_private.tiene_dependencias('a1000000-0000-4000-8000-000000000003'),
  'las tablas comerciales no bloquean la eliminación de una cuenta simple');
select throws_ok($$update cercly_comercial_privado.planes set cupos = 8 where codigo = 'impulso'$$,
  '22023', null, 'las condiciones de una versión de plan son inmutables');

create function pg_temp.sesion(p_usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_usuario::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_usuario, 'session_id', p_usuario)::text, true);
end
$$;

set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000002');
select ok(public.puede_gestionar_establecimiento('a2000000-0000-4000-8000-000000000001'),
  'el colaborador tiene permiso de edición del negocio');
select throws_ok($$select public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000001','impulso','a4000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'editar una ficha no autoriza a comprar');
select throws_ok($$select public.monetizacion_resumen('a2000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'el colaborador no autorizado tampoco consulta compras');
select throws_ok($$select public.monetizacion_panel_resumen('a2000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'el editor sin permiso comercial tampoco consulta un período');
select ok(not has_function_privilege('anon','public.monetizacion_panel_resumen(uuid)','execute'),
  'el último período requiere autenticación');
select pg_temp.sesion('a1000000-0000-4000-8000-000000000001');
select is(public.monetizacion_panel_resumen('a2000000-0000-4000-8000-000000000001')->'ultimo_periodo',
  'null'::jsonb,'un negocio sin derechos carece de período histórico');
select results_eq($$select codigo, importe_centavos, dias, cupos, carrusel, permite_principal
  from public.monetizacion_planes()$$,
  $$values ('impulso', 400, 8, 1, 'rotacion', false), ('estandar', 800, 30, 6, 'sin_prioridad', false),
    ('premium', 1500, 30, 9, 'prioritario', true)$$, 'catálogo y cupos iniciales');
select throws_ok($$select public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000003','impulso','a4000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'el propietario no contrata para un establecimiento ajeno');
select set_config('test.intencion_a', public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000001','impulso','a4000000-0000-4000-8000-000000000001')::text, true);
select is(public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000001','impulso','a4000000-0000-4000-8000-000000000001'),
  current_setting('test.intencion_a')::uuid, 'repetir intención devuelve el mismo UUID');
select throws_ok($$select public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000001','premium','a4000000-0000-4000-8000-000000000001')$$,
  'PT409', null, 'una clave de solicitud no se reutiliza con otro plan');
select set_config('test.intencion_b', public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000002','premium','a4000000-0000-4000-8000-000000000002')::text, true);
select ok(current_setting('test.intencion_a') <> current_setting('test.intencion_b'),
  'la misma cuenta contrata por establecimientos distintos');
select throws_ok($$select cercly_comercial_privado.registrar_resultado_compra(
  current_setting('test.intencion_a')::uuid,'simulado','falso','aprobada',400,'USD')$$,
  '42501', null, 'un cliente autenticado no concede derechos ni registra pagos');
reset role;

select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','importe-incorrecto','aprobada',401,'USD'), 'incompatible', 'importe incorrecto no adjudica derechos');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','compra-a','pendiente',400,'USD'), 'pendiente', 'pago pendiente queda registrado sin confirmar');
select is((select count(*)::int from cercly_comercial_privado.derechos), 0, 'sin derechos por compra pendiente o incompatible');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','otro-intento','aprobada',400,'USD'), 'incompatible', 'un segundo pago no sustituye un pago pendiente');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','compra-a','aprobada',400,'USD'), 'aplicada', 'confirmar la compra adjudica exactamente un derecho');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','compra-a','aprobada',400,'USD'), 'aplicada', 'confirmación repetida es idempotente');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_b')::uuid,
  'simulado','compra-a','aprobada',1500,'USD'), 'duplicada', 'la referencia de pago no cruza establecimientos');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_b')::uuid,
  'simulado','compra-b','aprobada',1500,'USD'), 'aplicada', 'segundo establecimiento activa su propio plan');
select results_eq($$select codigo_plan, extract(epoch from vence_en-inicia_en)::bigint
  from cercly_comercial_privado.derechos order by codigo_plan$$,
  $$values ('impulso', 691200::bigint), ('premium', 2592000::bigint)$$, 'duraciones exactas de 8 y 30 días');
select throws_ok($$update cercly_comercial_privado.derechos
  set establecimiento_id = 'a2000000-0000-4000-8000-000000000001' where codigo_plan = 'premium'$$,
  '23P01', null, 'la exclusión PostgreSQL impide períodos superpuestos');

set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000001');
select throws_ok($$select public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000001','premium','a4000000-0000-4000-8000-000000000003')$$,
  'PT409', null, 'un plan activo impide otra intención');
select throws_ok($$select public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000004')$$, '42501', null, 'reservar exige aceptar UGC');
select public.ugc_aceptar_normas(public.ugc_normas_publicacion()->>'version',public.ugc_normas_publicacion()->>'huella');
select throws_ok($$select public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000004',
  'a4000000-0000-4000-8000-000000000004')$$, 'PT409', null, 'la oferta debe pertenecer al establecimiento');
select throws_ok($$select public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000005',true)$$, 'PT409', null, 'Impulso no admite promoción principal');
select set_config('test.reserva_rechazada', public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000006')::text, true);
select is(public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000006'), current_setting('test.reserva_rechazada')::uuid,
  'reserva repetida devuelve el mismo UUID y no incrementa consumo');
select throws_ok($$select public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000002',
  'a4000000-0000-4000-8000-000000000007')$$, 'PT409', 'Cupos agotados', 'reserva pendiente ocupa el único cupo');
reset role;

select is(cercly_comercial_privado.resolver_asignacion(current_setting('test.reserva_rechazada')::uuid,false,'Rechazo sintético'),
  'rechazada', 'rechazo previo libera la reserva');
set local role authenticated;
select set_config('test.reserva_a', public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000002',
  'a4000000-0000-4000-8000-000000000007')::text, true);
select set_config('test.reserva_b', public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000004',
  'a4000000-0000-4000-8000-000000000008',true)::text, true);
select throws_ok($$select public.monetizacion_reservar_promocion(
  'a2000000-0000-4000-8000-000000000002','a3000000-0000-4000-8000-000000000005',
  'a4000000-0000-4000-8000-000000000009',true)$$, 'PT409', null, 'Premium admite una única principal');
select is((public.monetizacion_resumen('a2000000-0000-4000-8000-000000000001')->'derecho_activo'->>'disponibles')::int,
  0,'el resumen representa el cupo reservado');
select is(public.monetizacion_resumen('a2000000-0000-4000-8000-000000000001')->'derecho_activo'->>'zona_horaria',
  'America/Guayaquil','el reporte identifica la zona horaria de Ecuador');
select is(jsonb_array_length(public.monetizacion_resumen('a2000000-0000-4000-8000-000000000001')->'historial_propio'),
  1,'historial limitado al establecimiento consultado');
reset role;
select is(cercly_comercial_privado.resolver_asignacion(current_setting('test.reserva_a')::uuid,true,'Oferta aprobada'),
  'publicada', 'la publicación consume el cupo reservado');
select is(cercly_comercial_privado.resolver_asignacion(current_setting('test.reserva_a')::uuid,true,'Reintento'),
  'publicada', 'la repetición de moderación es idempotente');
select is(cercly_comercial_privado.resolver_asignacion(current_setting('test.reserva_b')::uuid,true,'Principal aprobada'),
  'publicada', 'Premium admite promoción principal');

set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000003');
select is((select principal from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000002')),
  true, 'la publicación expone la principal de un derecho vigente');
select throws_ok($$select public.monetizacion_resumen('a2000000-0000-4000-8000-000000000002')$$,
  '42501', null, 'un lector no obtiene el historial comercial ajeno');
select is((select count(*)::int from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000001')),
  1,'el lector ve la asignación patrocinada aprobada');
select public.ugc_bloquear_responsable('establecimiento','a2000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000001')),
  0,'el bloqueo personal oculta la asignación patrocinada');
select public.ugc_desbloquear('a1000000-0000-4000-8000-000000000001');
reset role;
insert into cercly_ugc_privado.retirados (tipo,objetivo_id,responsable_id)
values ('promocion','a3000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000001');

set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000001')),
  0,'una retirada impide la entrega patrocinada incluso al propietario');
select is((select count(*)::int from public.promociones where id='a3000000-0000-4000-8000-000000000002'), 1,
  'el propietario mantiene el acceso orgánico para gestionar la retirada');
reset role;
delete from public.promociones where id='a3000000-0000-4000-8000-000000000002';
select is((select estado from cercly_comercial_privado.asignaciones where id = current_setting('test.reserva_a')::uuid),
  'publicada', 'eliminar la promoción no borra el cupo consumido');
select is(cercly_comercial_privado.revertir_compra('simulado','compra-a','revocada','Revocación sintética'),
  'revocada', 'la revocación termina el derecho');
select is(cercly_comercial_privado.revertir_compra('simulado','compra-a','reembolsada','Reembolso sintético'),
  'reembolsada', 'acepta conciliación de reembolso posterior a revocación');
select is(cercly_comercial_privado.revertir_compra('simulado','compra-a','reembolsada','Reintento de simulación'),
  'reembolsada', 'el reembolso repetido no duplica transiciones');
select is((select count(*)::int from cercly_comercial_privado.auditoria where accion='reversion_compra'),
  2,'una auditoría por transición real');
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_a')::uuid,
  'simulado','compra-a','aprobada',400,'USD'), 'reembolsada', 'una aprobación atrasada no revive el derecho');
select ok(not (select periodo @> statement_timestamp() from cercly_comercial_privado.derechos where codigo_plan = 'impulso'),
  'el período efectivo de un derecho revocado terminó');

-- Ubicar un derecho sintético en el pasado evita esperar treinta días.
update cercly_comercial_privado.derechos set inicia_en = now()-interval '31 days', vence_en = now()-interval '1 day'
where codigo_plan = 'premium';
set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000001');
select is(public.monetizacion_resumen('a2000000-0000-4000-8000-000000000002')->'derecho_activo',
  'null'::jsonb,'el derecho vencido se excluye sin tarea programada');
select is(public.monetizacion_panel_resumen('a2000000-0000-4000-8000-000000000002')->'ultimo_periodo'->>'estado',
  'vencido','el panel distingue un derecho vencido de uno inexistente');
select is(public.monetizacion_panel_resumen('a2000000-0000-4000-8000-000000000001')->'ultimo_periodo'->>'estado',
  'reembolsada','el panel distingue un reembolso de un vencimiento');
select ok(((public.monetizacion_panel_resumen('a2000000-0000-4000-8000-000000000002')->'ultimo_periodo') - array['estado','plan','vence_ec']) = '{}'::jsonb,
  'el panel no recibe referencias de pago en el período histórico');
select is((select count(*)::int from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000002')),
  0,'con derecho vencido deja de aparecer una promoción todavía vigente');
select set_config('test.intencion_tardia', public.monetizacion_crear_intencion(
  'a2000000-0000-4000-8000-000000000002','estandar','a4000000-0000-4000-8000-000000000011')::text,true);
reset role;
update cercly_comercial_privado.intenciones set creada_en = now()-interval '31 minutes', vence_en = now()-interval '1 minute'
where id = current_setting('test.intencion_tardia')::uuid;
select is(cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion_tardia')::uuid,
  'simulado','pago-tardio','aprobada',800,'USD'), 'incompatible', 'un pago tardío no abre un período nuevo');
select is((select estado from cercly_comercial_privado.intenciones where id = current_setting('test.intencion_tardia')::uuid),
  'vencida', 'la confirmación tardía conserva la intención como vencida');
set local role authenticated;
select pg_temp.sesion('a1000000-0000-4000-8000-000000000003');
select is((select count(*)::int from public.promociones where id in
  ('a3000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000004')),
  2,'revocación y caducidad conservan las promociones orgánicas');
select public.configurar_mis_alertas_geofencing(true,true);
-- El canal geofencing está cerrado por defecto desde 20261126024942; esta
-- aserción prueba la independencia respecto del plan, no el interruptor.
reset role;
-- El harness oficial ejecuta esta suite antes de 20261126024942; la tabla
-- solo existe después. Sin ella, los canales no tienen interruptor.
do $$ begin
  if to_regclass('cercly_notification_private.proximidad_controles') is not null then
    update cercly_notification_private.proximidad_controles set geofencing=true;
  end if;
end $$;
set local role authenticated;
select is((select count(*)::int from public.reservar_promocion_geofencing(
  'a3000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000010',0.1,0,10,
  statement_timestamp(),-300::smallint)), 1,'A admite una reserva de proximidad después de revocar el plan del comercio');
reset role;
select set_config('request.jwt.claim.sub','',true);
select set_config('request.jwt.claims','{}',true);
set local role anon;
select throws_ok($$select public.monetizacion_planes()$$,'42501',null,'anónimo no accede al catálogo de contratación');
select is((select count(*)::int from public.monetizacion_promociones_vigentes('a2000000-0000-4000-8000-000000000002')),
  0,'la proyección anónima respeta el vencimiento');
reset role;
select * from finish();
rollback;
