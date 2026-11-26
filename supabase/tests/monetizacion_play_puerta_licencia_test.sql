begin;
select no_plan();

select ok((select not rolcanlogin and not rolsuper and not rolbypassrls and not rolcreaterole
  from pg_roles where rolname='cercly_play_worker'), 'Puerta Play usa rol NOLOGIN y sin bypass');
select ok(has_schema_privilege('cercly_play_worker','cercly_comercial_privado','usage')
  and not has_table_privilege('cercly_play_worker','cercly_comercial_privado.play_recibos','select')
  and not has_table_privilege('cercly_play_worker','cercly_comercial_privado.derechos','update')
  and not has_function_privilege('cercly_play_worker',
    'cercly_comercial_privado.play_aplicar_observacion(uuid,uuid,uuid,uuid,text,text,boolean)','execute'),
  'Trabajador no tiene acceso directo a tablas ni comandos internos');
select ok(not has_function_privilege('authenticated','cercly_comercial_privado.play_puerta_invocar(text,jsonb)','execute')
  and not has_function_privilege('service_role','cercly_comercial_privado.play_puerta_invocar(text,jsonb)','execute')
  and not has_function_privilege('anon','public.monetizacion_play_recuperar_contexto(uuid,uuid)','execute'),
  'Data API no hereda la puerta de servidor o recuperación anónima');
set local role cercly_play_worker;
select set_config('b9.puerta',coalesce(cercly_comercial_privado.play_puerta_invocar('play_reclamar','[]')::text,'vacía'),true);
reset role;
select is(current_setting('b9.puerta'),'vacía','El rol solicita trabajo por la puerta');
select throws_ok($$select cercly_comercial_privado.play_puerta_invocar('registrar_resultado_compra','[]')$$,
  '42501','Operación de Play no autorizada','La puerta no permite comandos arbitrarios');
reset role;

create function pg_temp.b9id(n int) returns uuid language sql immutable as $$
  select ('b9100000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid;
$$;
create function pg_temp.b9sesion(n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.b9id(n)::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.b9id(n),'session_id',pg_temp.b9id(n))::text,true);
end $$;
insert into auth.users(id,email,raw_user_meta_data)
select pg_temp.b9id(n),'licencia-'||n||'@cercly.test','{}'::jsonb from generate_series(1,2) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.b9id(n),pg_temp.b9id(n),now() from generate_series(1,2) n;
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable)
values(pg_temp.b9id(10),pg_temp.b9id(1),(select id from public.categorias limit 1),'QA Billing','Sintética',0,0,'aprobado',true);
select cercly_comercial_privado.fijar_autorizacion(pg_temp.b9id(1),pg_temp.b9id(10),true);

set local role authenticated;
select pg_temp.b9sesion(1);
select is((select count(*)::int from public.monetizacion_play_productos() where compra_habilitada),0,
  'El catálogo existente conserva todos los cobros bloqueados');
select set_config('b9.intencion',public.monetizacion_play_preparar(pg_temp.b9id(10),'impulso',pg_temp.b9id(11))::text,true);
select is((public.monetizacion_play_recuperar_contexto((current_setting('b9.intencion')::jsonb->>'contexto_opaco')::uuid,
  (current_setting('b9.intencion')::jsonb->>'cuenta_opaca')::uuid)->>'establecimiento_id')::uuid,pg_temp.b9id(10),
  'Recuperar el contexto resuelve únicamente el establecimiento original');
select ok(public.monetizacion_play_recuperar_contexto((current_setting('b9.intencion')::jsonb->>'contexto_opaco')::uuid,pg_temp.b9id(12)) is null,'Cuenta opaca equivocada no resuelve la intención');
select pg_temp.b9sesion(2);
select ok(public.monetizacion_play_recuperar_contexto((current_setting('b9.intencion')::jsonb->>'contexto_opaco')::uuid,
  (current_setting('b9.intencion')::jsonb->>'cuenta_opaca')::uuid) is null,'Otro usuario no puede recuperar la intención');
reset role;
update auth.sessions set not_after=now()-interval '1 second' where id=pg_temp.b9id(1);
set local role authenticated;
select pg_temp.b9sesion(1);
select throws_ok($$select public.monetizacion_play_recuperar_contexto(null,null)$$,'28000',null,
  'Una sesión caducada no puede consultar una intención');
reset role;
set local role cercly_play_worker;
select set_config('b9.sin_ingreso',cercly_comercial_privado.play_puerta_invocar('play_recibir_cliente',jsonb_build_array(
  current_setting('b9.intencion')::jsonb->>'intencion_id',pg_temp.b9id(1),pg_temp.b9id(1),repeat('b',64),repeat('x',45)
  ))->>'estado',true);
reset role;
select is(current_setting('b9.sin_ingreso'),'sin_autorizacion','El receptor tampoco encola compras de sesión caducada');
select * from finish();
rollback;
