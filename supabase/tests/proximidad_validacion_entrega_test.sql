begin;
select no_plan();

create function pg_temp.b8id(n int) returns uuid language sql immutable as $$
  select ('b8100000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid;
$$;
create function pg_temp.b8sesion(n int,s int default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.b8id(n)::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.b8id(n),
    'session_id',pg_temp.b8id(coalesce(s,n)))::text,true);
end $$;
create function pg_temp.b8radar(p int,e int,lat float8 default 0,acc float8 default 20,
  observada timestamptz default clock_timestamp()) returns uuid language sql as $$
  select public.proximidad_reservar_radar(pg_temp.b8id(p),pg_temp.b8id(e),lat,0,acc,observada,0::smallint);
$$;
create function pg_temp.b8geo(p int,e int) returns uuid language sql as $$
  select reservation_id from public.reservar_promocion_geofencing(
    pg_temp.b8id(p),pg_temp.b8id(e),0,0,20,clock_timestamp(),0::smallint);
$$;
insert into auth.users(id,email,raw_user_meta_data)
select pg_temp.b8id(n),'proximidad-'||n||'@cercly.test','{}'::jsonb from generate_series(1,20) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.b8id(n),pg_temp.b8id(n),now() from generate_series(1,20) n;
insert into auth.sessions(id,user_id,created_at) values(pg_temp.b8id(51),pg_temp.b8id(5),now());
update public.usuarios set rol='administrador' where id=pg_temp.b8id(2);
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable,ciudad,provincia)
select pg_temp.b8id(n),pg_temp.b8id(1),(select id from public.categorias where activa order by id limit 1),
  'Negocio QA '||n,'QA',0,0,'aprobado',n<>106,'Tulcán','Carchi' from generate_series(101,106) n;
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin,radio_alerta_metros)
select pg_temp.b8id(n+100),pg_temp.b8id(n),'Oferta QA '||n,
  now()-interval '1 day',now()+interval '1 day',150 from generate_series(101,106) n;
update public.promociones set fecha_fin=now()-interval '1 minute' where id=pg_temp.b8id(204);

select pg_temp.b8sesion(1);
select cercly_comercial_privado.fijar_autorizacion(pg_temp.b8id(1),pg_temp.b8id(n),true) from generate_series(102,103) n;
select cercly_comercial_privado.registrar_resultado_compra(
  public.monetizacion_crear_intencion(pg_temp.b8id(n),'premium',pg_temp.b8id(1000+n)),
  'simulado','proximidad-'||n,'aprobada',1500,'USD') from generate_series(102,103) n;
update cercly_comercial_privado.derechos set inicia_en=now()-interval '35 days',vence_en=now()-interval '5 days'
  where establecimiento_id=pg_temp.b8id(103);
select public.ugc_aceptar_normas(version,huella) from cercly_ugc_privado.normas where vigente;
select set_config('b8.asignacion',public.monetizacion_reservar_promocion(pg_temp.b8id(102),pg_temp.b8id(202),pg_temp.b8id(801))::text,true);
select pg_temp.b8sesion(2);
select public.patrocinio_admin_decidir(a.id,a.revision_id,'aprobar','Revisión sintética del patrocinio')
  from cercly_comercial_privado.asignaciones a where a.id=current_setting('b8.asignacion')::uuid;

select ok(not has_function_privilege('anon','public.proximidad_autorizar_presentacion(uuid)','execute')
  and not has_function_privilege('authenticated','public.entrega_fcm_autorizada(uuid,uuid)','execute')
  and not has_table_privilege('authenticated','public.promotion_push_reservations','UPDATE'),
  'privilegios mínimos para presentar y modificar la reserva');

select is(public.cercly_actualizacion_103(),'{"comercial":false,"radar":false,"geofencing":false,"fcm":false}'::jsonb,
  'instalar los contratos mantiene cerrados los módulos');
select ok(has_function_privilege('anon','public.cercly_actualizacion_103()','EXECUTE')
  and not has_table_privilege('authenticated','cercly_comercial_privado.actualizacion_103','UPDATE')
  and not has_function_privilege('anon','public.proximidad_abrir_aviso_fcm(uuid,uuid,uuid)','EXECUTE'),
  'consulta pública de disponibilidad y estado privado');
update cercly_comercial_privado.actualizacion_103 set comercial=true;
select is(public.cercly_actualizacion_103()->>'comercial','true','comercio se anuncia solo tras habilitarlo');
select is(public.cercly_actualizacion_103()->>'fcm','false','comercio no activa FCM');

select pg_temp.b8sesion(3);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select is(pg_temp.b8radar(201,301),null,'Radar arranca apagado en servidor');
select public.configurar_mis_alertas_geofencing(true,true);
select is(pg_temp.b8geo(201,302),null,'geofencing arranca apagado en servidor');
select is((select transporte from cercly_difusion_privado.configuracion),'apagado','Sistema B puede seguir apagado');
update cercly_notification_private.proximidad_controles set radar=true,geofencing=true,fcm=true;
select set_config('b8.free',pg_temp.b8radar(201,301)::text,true);
select isnt(current_setting('b8.free',true),'','negocio gratuito participa con promoción orgánica');
select is((public.proximidad_autorizar_presentacion(current_setting('b8.free')::uuid)->>'titulo'),
  'Oferta QA 101','presentación obtiene título actual del servidor');
select is(public.proximidad_autorizar_presentacion(current_setting('b8.free')::uuid),null,
  'un recibo se autoriza solo una vez');
select public.proximidad_finalizar(current_setting('b8.free')::uuid,'sent');
select public.proximidad_finalizar(current_setting('b8.free')::uuid,'failed');
select is((select status from public.promotion_push_reservations where id=current_setting('b8.free')::uuid),'sent',
  'reintento de confirmación conserva el primer resultado');
select is(pg_temp.b8geo(201,305),null,'otra modalidad o instalación no duplica la promoción');
select is(pg_temp.b8radar(202,301),null,'evento repetido no crea segunda reserva');
select is(pg_temp.b8radar(202,306),null,'ventana global de 15 minutos por cuenta');
update public.promotion_push_reservations set created_at=now()-interval '16 minutes' where user_id=pg_temp.b8id(3);
select is(pg_temp.b8radar(201,308),null,'otra entrada posterior de la misma promoción se deduplica');
select isnt(pg_temp.b8radar(202,307),null,'negocio Premium participa con promoción orgánica');
select pg_temp.b8sesion(1);
select public.patrocinio_accion_propietario(pg_temp.b8id(102),current_setting('b8.asignacion')::uuid,'cancelar');
select pg_temp.b8sesion(4);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select isnt(pg_temp.b8radar(202,401),null,'cancelar patrocinio conserva la proximidad orgánica');
select pg_temp.b8sesion(5);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select set_config('b8.vencido',pg_temp.b8radar(203,501)::text,true);
select isnt(current_setting('b8.vencido',true),'','derecho vencido conserva la promoción gratuita');
select pg_temp.b8sesion(5,51);
select is(public.proximidad_autorizar_presentacion(current_setting('b8.vencido')::uuid),null,
  'otra sesión de la misma cuenta no puede presentar el recibo anterior');
select pg_temp.b8sesion(5);
select public.proximidad_finalizar(current_setting('b8.vencido')::uuid,'sent');
select is((select status from public.promotion_push_reservations where id=current_setting('b8.vencido')::uuid),'reserved',
  'confirmar sin preautorización no marca enviado');
update auth.sessions set not_after=now()-interval '1 minute' where id=pg_temp.b8id(5);
select throws_ok($$select public.proximidad_autorizar_presentacion(current_setting('b8.vencido')::uuid)$$,'28000',null,
  'sesión vencida con JWT ya emitido es rechazada');

select pg_temp.b8sesion(6);
select is(pg_temp.b8radar(201,600),null,'sin consentimiento de Radar no hay reserva');
select public.proximidad_configurar_radar(true,1500,3,null,null);
select is(pg_temp.b8radar(204,601),null,'promoción expirada queda fuera');
select is(pg_temp.b8radar(206,603),null,'negocio no publicable queda fuera');
select is(pg_temp.b8radar(201,605,0,101),null,'precisión insuficiente queda fuera');
select is(pg_temp.b8radar(201,606,.0013,20),null,'distancia más incertidumbre excede el radio');
select is(pg_temp.b8radar(201,607,0,20,clock_timestamp()-interval '3 minutes'),null,'ubicación vieja queda fuera');
select is(pg_temp.b8radar(201,608,0,'NaN'),null,'precisión no finita queda fuera');
select is(pg_temp.b8radar(201,609,0,0),null,'precisión cero queda fuera');
select set_config('b8.retirada',pg_temp.b8radar(205,610)::text,true);
insert into cercly_ugc_privado.retirados(tipo,objetivo_id,responsable_id)
  values('promocion',pg_temp.b8id(205),pg_temp.b8id(1));
select is(public.proximidad_autorizar_presentacion(current_setting('b8.retirada')::uuid),null,'retirada posterior a reserva bloquea presentación');
select is(pg_temp.b8radar(205,611),null,'una retirada impide una reserva nueva');
select is(public.proximidad_puede_abrir(pg_temp.b8id(205),pg_temp.b8id(105)),false,'apertura de retirada falla');
select is((select count(*)::int from public.proximidad_candidatas(0,0,1500)),3,
  'catálogo cercano excluye expiradas, retiradas y no publicables');

select pg_temp.b8sesion(7);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select set_config('b8.bloqueada',pg_temp.b8radar(201,700)::text,true);
select public.ugc_bloquear_responsable('establecimiento',pg_temp.b8id(101));
select is(public.proximidad_autorizar_presentacion(current_setting('b8.bloqueada')::uuid),null,'bloqueo posterior impide presentación');
select is(pg_temp.b8radar(202,701),null,'bloqueo del responsable impide reservar en sus negocios');
select is((select count(*)::int from public.proximidad_candidatas(0,0,1500)),0,
  'el Radar también respeta bloqueo por responsable');

select pg_temp.b8sesion(8);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select public.configurar_mis_alertas_geofencing(true,true);
select set_config('b8.baja',pg_temp.b8geo(201,800)::text,true);
select public.proximidad_configurar_radar(false,1500,3,null,null);
select is(public.proximidad_autorizar_presentacion(current_setting('b8.baja')::uuid),null,'desactivar alerta revoca geofencing ya reservado');
select is(pg_temp.b8geo(202,801),null,'geofencing desactivado queda sin reservas');
select is((select count(*)::int from public.proximidad_candidatas(0,0,1500)),3,
  'desactivar avisos permite seguir usando el Radar visual');

select pg_temp.b8sesion(9);
select public.proximidad_configurar_radar(true,1500,3,null,null);
insert into public.preferencias_usuario(usuario_id) values(pg_temp.b8id(9));
insert into public.preferencias_usuario_categorias(usuario_id,categoria_id)
  select pg_temp.b8id(9),id from public.categorias
  where id<>(select categoria_id from public.establecimientos where id=pg_temp.b8id(101)) limit 1;
select is((select count(*)::int from public.proximidad_candidatas(0,0,1500)),0,'radar aplica las categorías explícitas de interés');
select is(pg_temp.b8radar(201,900),null,'una categoría ajena queda fuera de avisos');

select pg_temp.b8sesion(10);
select public.configurar_mis_alertas_push_promociones(true,true,3::smallint,null,null,1500::smallint);
select public.registrar_mi_instalacion_fcm(pg_temp.b8id(1001),'qa_fid_bloque8_uno','android');
select public.registrar_mi_instalacion_fcm(pg_temp.b8id(1002),'qa_fid_bloque8_dos','android');
select set_config('b8.fcm',(select reservation_id::text from public.reservar_promocion_push_reciente(
  pg_temp.b8id(10),pg_temp.b8id(1001),pg_temp.b8id(1031),0,0,20,clock_timestamp(),0::smallint,pg_temp.b8id(10))),true);
select isnt(current_setting('b8.fcm',true),'','FCM de proximidad admite una instalación con sesión');
select is((select count(*)::int from public.reservar_promocion_push_reciente(
  pg_temp.b8id(10),pg_temp.b8id(1002),pg_temp.b8id(1032),0,0,20,clock_timestamp(),0::smallint,pg_temp.b8id(10))),0,
  'dos instalaciones del usuario comparten cooldown');
select public.ugc_bloquear_responsable('establecimiento',pg_temp.b8id(101));
select is(public.entrega_fcm_autorizada(current_setting('b8.fcm')::uuid,pg_temp.b8id(10)),false,
  'FCM revalida bloqueo y contenido en preenvío');

select pg_temp.b8sesion(12);
select public.configurar_mis_alertas_push_promociones(true,true,3::smallint,null,null,1500::smallint);
select public.registrar_mi_instalacion_fcm(pg_temp.b8id(1003),'qa_fid_release_103_tres','android');
select set_config('b103.aviso',(select reservation_id::text from public.reservar_promocion_push_reciente(
  pg_temp.b8id(12),pg_temp.b8id(1003),pg_temp.b8id(1033),0,0,20,clock_timestamp(),0::smallint,pg_temp.b8id(12))),true);
create function pg_temp.b103abrir(ev int) returns boolean language sql as $$
  select public.proximidad_abrir_aviso_fcm(pg_temp.b8id(ev),r.promotion_id,r.establishment_id)
  from public.promotion_push_reservations r where r.id=current_setting('b103.aviso')::uuid;
$$;
select is(pg_temp.b103abrir(1033),false,'una reserva sin autorizar no se puede abrir');
select is(public.entrega_fcm_autorizada(current_setting('b103.aviso')::uuid,pg_temp.b8id(12)),true,'preenvío validado');
select is(pg_temp.b103abrir(1033),true,'aviso correcto abre en su sesión');
select is(pg_temp.b103abrir(1099),false,'otro identificador no abre');
select pg_temp.b8sesion(13);
select is(pg_temp.b103abrir(1033),false,'otra cuenta no abre el aviso');
select pg_temp.b8sesion(12);
select public.configurar_mis_alertas_push_promociones(false,false,3::smallint,null,null,1500::smallint);
select is(pg_temp.b103abrir(1033),false,'revocar consentimiento invalida aviso');

select pg_temp.b8sesion(11);
select public.proximidad_configurar_radar(true,1500,3,null,null);
select set_config('b8.corta',pg_temp.b8radar(201,1101)::text,true);
update public.promotion_push_reservations set presentation_expires_at=now()-interval '1 second'
  where id=current_setting('b8.corta')::uuid;
select is(public.proximidad_autorizar_presentacion(current_setting('b8.corta')::uuid),null,
  'retomar conexión después de caducar no reenvía el aviso');

select * from finish();
rollback;
