begin;
select no_plan();

create function pg_temp.b7id(n int) returns uuid language sql immutable as $$
  select ('b7100000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid;
$$;
create function pg_temp.b7sesion(n int,s int default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.b7id(n)::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.b7id(n),
    'session_id',pg_temp.b7id(coalesce(s,n)))::text,true);
end $$;
create function pg_temp.b7cat(n int default 0) returns uuid language sql as $$
  select id from public.categorias where activa order by id limit 1 offset n;
$$;
insert into auth.users(id,email,raw_user_meta_data)
select pg_temp.b7id(n),'difusion-'||n||'@cercly.test','{}'::jsonb from generate_series(1,8) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.b7id(n),pg_temp.b7id(n),now() from generate_series(1,8) n;
insert into auth.sessions(id,user_id,created_at) values(pg_temp.b7id(98),pg_temp.b7id(8),now()+interval '1 second');
update public.usuarios set rol='administrador' where id=pg_temp.b7id(2);

insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable,ciudad,provincia)
select pg_temp.b7id(n),pg_temp.b7id(1),pg_temp.b7cat(),'Negocio B7 '||n,'QA',0,0,'aprobado',true,'Tulcán','Carchi'
from generate_series(10,14) n;
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin)
select pg_temp.b7id(100*n+i),pg_temp.b7id(n),'Oferta B7 '||n||'-'||i,now()-interval '1 day',now()+interval '45 days'
from generate_series(10,14) n cross join generate_series(1,10) i;
select cercly_comercial_privado.fijar_autorizacion(pg_temp.b7id(1),pg_temp.b7id(n),true) from generate_series(10,14) n;
select pg_temp.b7sesion(1);
select public.ugc_aceptar_normas(version,huella) from cercly_ugc_privado.normas where vigente;
with planes(n,codigo,precio) as (values (10,'impulso',400),(11,'estandar',800),(12,'premium',1500),(13,'impulso',400),(14,'impulso',400))
select cercly_comercial_privado.registrar_resultado_compra(
  public.monetizacion_crear_intencion(pg_temp.b7id(n),codigo,pg_temp.b7id(50+n)),
  'simulado','difusion-'||n,'aprobada',precio,'USD') from planes;

create temp table b7asignaciones as
select n,i,public.monetizacion_reservar_promocion(pg_temp.b7id(n),pg_temp.b7id(100*n+i),
  pg_temp.b7id(4000+100*n+i),n=12 and i=1) as id
from (values(10,1),(11,6),(12,9),(13,1),(14,1)) planes(n,cupo),lateral generate_series(1,cupo) i;
grant select on b7asignaciones to authenticated;
select pg_temp.b7sesion(2);
select public.patrocinio_admin_decidir(t.id,q.revision_id,'aprobar','Aprobación QA')
from b7asignaciones t join cercly_comercial_privado.asignaciones q on q.id=t.id;

create function pg_temp.b7solicitar(n int,i int,clave int,tag text default null,ampliada boolean default false)
returns uuid language sql as $$
  select public.difusion_solicitar(pg_temp.b7id(n),(select id from b7asignaciones a where (a.n,a.i)=(b7solicitar.n,b7solicitar.i)),
    pg_temp.b7id(clave),now()+interval '5 minutes',tag,ampliada);
$$;

select ok(not has_table_privilege('authenticated','cercly_difusion_privado.entregas','select')
  and not has_function_privilege('authenticated','public.difusion_tomar(text)','execute')
  and not has_function_privilege('anon','public.difusion_configurar(text,text,uuid[],text[],boolean,boolean)','execute'),
  'entregas y worker tienen acceso privilegiado y preferencias exigen Auth');
set local role authenticated;
select pg_temp.b7sesion(1);
select is(public.difusion_panel(pg_temp.b7id(10))->>'modo','apagado','entorno nuevo con difusión apagada');
select throws_ok($$select pg_temp.b7solicitar(10,1,501)$$,'PT409',null,'el propietario no elude el interruptor de servidor');
reset role;
update cercly_difusion_privado.configuracion set transporte='simulado',
  descanso_inicia=(clock_timestamp() at time zone 'America/Guayaquil')::time+interval '1 hour',
  descanso_termina=(clock_timestamp() at time zone 'America/Guayaquil')::time+interval '2 hours';
set local role authenticated;
select throws_ok($$select pg_temp.b7solicitar(10,1,501,'ofertas')$$,'PT409',null,'Impulso segmenta por ciudad y categoría');
select throws_ok($$select pg_temp.b7solicitar(12,2,502,null,true)$$,'PT409',null,'solo la principal Premium amplía alcance');
select set_config('b7.impulso',pg_temp.b7solicitar(10,1,501)::text,true);
select is(pg_temp.b7solicitar(10,1,501),current_setting('b7.impulso')::uuid,'petición comercial idempotente');
select throws_ok($$select pg_temp.b7solicitar(10,1,504)$$,'PT409',null,'una difusión por promoción');
select throws_ok($$select pg_temp.b7solicitar(10,2,505)$$,'PT409',null,'Impulso limita a una difusión aprobada');
select set_config('b7.estandar',pg_temp.b7solicitar(11,1,510,'ofertas')::text,true);
select pg_temp.b7solicitar(11,i,510+i,'ofertas') from generate_series(2,6) i;
select throws_ok($$select pg_temp.b7solicitar(11,7,519)$$,'PT409',null,'Estándar limita a seis aprobadas');
select set_config('b7.premium',pg_temp.b7solicitar(12,1,520,null,true)::text,true);
select pg_temp.b7solicitar(12,i,520+i) from generate_series(2,9) i;
select throws_ok($$select pg_temp.b7solicitar(12,10,539)$$,'PT409',null,'Premium limita a nueve aprobadas');
select set_config('b7.vence',pg_temp.b7solicitar(13,1,540)::text,true);
select set_config('b7.revoca',pg_temp.b7solicitar(14,1,541)::text,true);
select is(public.difusion_panel(pg_temp.b7id(11))->>'cupos','0','el saldo Estándar viene del servidor');
select is(public.difusion_panel(pg_temp.b7id(12))->>'cupos','0','el saldo Premium viene del servidor');
select is((public.difusion_panel(pg_temp.b7id(10))->'campanas'->0->>'aceptadas'),null,'campaña pendiente sin métricas inventadas');
select throws_ok($$select public.difusion_decidir(current_setting('b7.impulso')::uuid,'aprobar','Falso')$$,
  '42501',null,'propietario no puede programar sin moderación');
select pg_temp.b7sesion(3);
select throws_ok($$select public.difusion_panel(pg_temp.b7id(10))$$,'42501',null,'audiencia sin acceso a estadísticas privadas');
select throws_ok($$select public.difusion_decidir(current_setting('b7.impulso')::uuid,'cancelar',null)$$,
  '42501',null,'un tercero no puede cancelar');
select throws_ok($$select public.difusion_configurar('Tulcán','Carchi',array[pg_temp.b7cat()],array['ofertas'],true,false)$$,
  '22023',null,'habilitar sin consentimiento explícito falla');
select throws_ok($$select public.difusion_registrar_instalacion(pg_temp.b7id(30),'qa_dispositivo_tres')$$,
  '42501',null,'instalación sin consentimiento falla');
select public.difusion_configurar('TULCÁN','Carchi',array[pg_temp.b7cat()],array['ofertas'],true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(30),'qa_dispositivo_tres');
select public.difusion_registrar_instalacion(pg_temp.b7id(31),'qa_segundo__equipo3');
select throws_ok($$select public.difusion_registrar_instalacion(pg_temp.b7id(32),'real_device_not_used')$$,'42501',null,
  'modo simulado rechaza FID no sintético');

select pg_temp.b7sesion(4);
select public.difusion_configurar('Ibarra','Imbabura',array[pg_temp.b7cat()],array['ofertas'],true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(40),'qa_dispositivo_cuatro');
select pg_temp.b7sesion(5);
select public.difusion_configurar('Tulcán','Carchi','{}','{}',true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(50),'qa_dispositivo_cinco');
select pg_temp.b7sesion(6);
select public.difusion_configurar('Tulcán','Carchi',array[pg_temp.b7cat()],array['ofertas'],true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(60),'qa_dispositivo_seis');
select public.difusion_configurar('Tulcán','Carchi',array[pg_temp.b7cat()],array['ofertas'],false,true);
select pg_temp.b7sesion(7);
select public.difusion_configurar('Tulcán','Carchi',array[pg_temp.b7cat()],array['ofertas'],true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(70),'qa_dispositivo_siete');
select public.ugc_bloquear_responsable('establecimiento',pg_temp.b7id(10));
select pg_temp.b7sesion(8);
select public.difusion_configurar('Tulcán','Carchi',array[pg_temp.b7cat()],array['novedades'],true,true);
select public.difusion_registrar_instalacion(pg_temp.b7id(80),'qa_dispositivo_ocho');
select pg_temp.b7sesion(8,98);
select public.difusion_registrar_instalacion(pg_temp.b7id(80),'qa_dispositivo_ocho');
select pg_temp.b7sesion(8);
select throws_ok($$select public.difusion_registrar_instalacion(pg_temp.b7id(80),'qa_dispositivo_ocho')$$,
  '42501',null,'un registro tardío de la sesión anterior no desplaza a la nueva');
select pg_temp.b7sesion(8,98);
select public.difusion_retirar_instalacion(pg_temp.b7id(80));
select throws_ok($$select public.difusion_registrar_instalacion(pg_temp.b7id(80),'qa_dispositivo_ocho')$$,
  '42501',null,'una baja bloquea reintentos tardíos de la misma sesión');
select public.difusion_registrar_instalacion(pg_temp.b7id(81),'qa_dispositivo_ocho');

select pg_temp.b7sesion(2);
select public.difusion_decidir(current_setting('b7.impulso')::uuid,'aprobar','Aprobación inicial');
select public.difusion_decidir(current_setting('b7.estandar')::uuid,'aprobar','Aprobación inicial');
select public.difusion_decidir(current_setting('b7.premium')::uuid,'aprobar','Aprobación inicial');
select public.difusion_decidir(current_setting('b7.vence')::uuid,'aprobar','Aprobación inicial');
select public.difusion_decidir(current_setting('b7.revoca')::uuid,'aprobar','Aprobación inicial');
reset role;
select is(cercly_difusion_privado.proxima_hora('2026-11-26 04:00+00',
  row(true,'simulado',1,2,'20:00','08:00',500)::cercly_difusion_privado.configuracion),
  '2026-11-26 13:00+00'::timestamptz,'el descanso nocturno cruza la medianoche continental');
update cercly_difusion_privado.campanas set programada_en=clock_timestamp()-interval '1 minute'
  where id=current_setting('b7.impulso')::uuid;
select is(public.difusion_planificar('simulado'),2,'Impulso excluye ciudad distinta, categoría distinta, bajas y bloqueos');
select is((select count(*)::int from cercly_difusion_privado.entregas where usuario=pg_temp.b7id(3)),1,
  'dos instalaciones de una cuenta reciben una sola entrada');
update cercly_difusion_privado.campanas set programada_en=clock_timestamp()-interval '1 minute'
  where id=current_setting('b7.estandar')::uuid;
select is(public.difusion_planificar('simulado'),1,'Estándar aplica interés por etiqueta');
update cercly_difusion_privado.campanas set programada_en=clock_timestamp()-interval '1 minute'
  where id=current_setting('b7.premium')::uuid;
select is(public.difusion_planificar('simulado'),3,'Premium principal alcanza otros intereses dentro de su ciudad');
select is(public.difusion_planificar('simulado'),null,'un segundo planificador no duplica campañas');
select is(public.difusion_tomar('fcm'),null,'trabajador FCM no reclama cola simulada');

update cercly_difusion_privado.campanas set programada_en=clock_timestamp()-interval '3 minutes',
  vence_en=clock_timestamp()-interval '1 minute' where id=current_setting('b7.vence')::uuid;
update cercly_comercial_privado.derechos set revocado_en=clock_timestamp() where establecimiento_id=pg_temp.b7id(14);
select public.difusion_mantener('simulado');
select is((select estado from cercly_difusion_privado.campanas where id=current_setting('b7.vence')::uuid),'vencida','mantenimiento vence la campaña');
select is((select estado from cercly_difusion_privado.campanas where id=current_setting('b7.revoca')::uuid),'cancelada','revocación compra cancela difusión');
select ok((select activa from public.promociones where id=pg_temp.b7id(1401)),'la promoción orgánica sigue activa');
select is((select count(*)::int from public.push_preferences where user_id in (pg_temp.b7id(3),pg_temp.b7id(6))),0,
  'consentimiento y baja comercial no escriben preferencias de proximidad');
select is((select count(*)::int from public.fcm_installations where user_id=pg_temp.b7id(3)),0,
  'las instalaciones comerciales no se registran en el radar gratuito');
select set_config('b7.cancelar',(select id::text from cercly_difusion_privado.campanas where solicitud=pg_temp.b7id(512)),true);
select set_config('b7.suspender',(select id::text from cercly_difusion_privado.campanas where solicitud=pg_temp.b7id(513)),true);
select set_config('b7.rechazar',(select id::text from cercly_difusion_privado.campanas where solicitud=pg_temp.b7id(514)),true);
set local role authenticated;
select pg_temp.b7sesion(1);
select lives_ok($$select public.difusion_decidir(current_setting('b7.cancelar')::uuid,'cancelar',null)$$,
  'propietario autorizado cancela la solicitud pendiente');
select is(public.difusion_panel(pg_temp.b7id(11))->>'cupos','0','cancelar no duplica el cupo de difusión de esa asignación');
select pg_temp.b7sesion(2);
select lives_ok($$select public.difusion_decidir(current_setting('b7.suspender')::uuid,'suspender','Motivo QA')$$,
  'administrador puede suspender');
select lives_ok($$select public.difusion_decidir(current_setting('b7.rechazar')::uuid,'rechazar','Motivo QA')$$,
  'administrador puede rechazar');
reset role;
select is((select count(*)::int from cercly_comercial_privado.auditoria
  where accion='difusion_patrocinada' and entidad_id in (current_setting('b7.cancelar')::uuid,
    current_setting('b7.suspender')::uuid,current_setting('b7.rechazar')::uuid)
    and estado in ('cancelada','suspendida','rechazada')),3,'moderación y cancelación dejan auditoría');
select * from finish();
rollback;
