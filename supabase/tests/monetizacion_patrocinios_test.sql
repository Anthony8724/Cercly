begin;
select no_plan();
-- El perfil de plataforma del arnés modela solo las columnas básicas.
alter table storage.objects add column if not exists metadata jsonb;

create function pg_temp.id(n int) returns uuid language sql immutable as $$
  select ('b5100000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid;
$$;
create function pg_temp.sesion(n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.id(n)::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.id(n),'session_id',pg_temp.id(n))::text,true);
end
$$;
create function pg_temp.reservar(n int, promo int, clave int) returns uuid language sql as $$
  select public.monetizacion_reservar_promocion(pg_temp.id(n),pg_temp.id(promo),pg_temp.id(clave));
$$;
create function pg_temp.decidir(campana uuid, accion text) returns void language plpgsql as $$
declare revision uuid;
begin
  select (p->>'revision_id')::uuid into revision
  from public.patrocinio_admin_pendientes(false) p where p->>'id' = campana::text;
  perform public.patrocinio_admin_decidir(campana,revision,accion,'Motivo sintético de revisión');
end
$$;

insert into auth.users (id,email,raw_user_meta_data)
select pg_temp.id(n), n || '@patrocinios.cercly.test','{}'::jsonb
from generate_series(1,3) n;
insert into auth.sessions (id,user_id,created_at)
select pg_temp.id(n),pg_temp.id(n),now() from generate_series(1,3) n;
update public.usuarios set rol = 'administrador' where id = pg_temp.id(2);
insert into public.establecimientos
  (id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable,ciudad,provincia)
select pg_temp.id(n),pg_temp.id(1),(select id from public.categorias order by id limit 1),
  'Comercio sintético ' || n,'Dirección sintética',0,case when n = 15 then .2 else n/10000.0 end,
  'aprobado',true,'Tulcán','Carchi'
from generate_series(10,21) n;
insert into public.promociones (id,establecimiento_id,titulo,fecha_inicio,fecha_fin,radio_alerta_metros)
select pg_temp.id(100*n+i),pg_temp.id(n),'Oferta sintética ' || n || '-' || i,
  now()-interval '1 day',now()+interval '60 days',100
from generate_series(10,21) n cross join generate_series(1,10) i;

select pg_temp.sesion(1);
select public.ugc_aceptar_normas(version,huella) from cercly_ugc_privado.normas where vigente;
create function pg_temp.imagen() returns text language sql immutable as $$
  select pg_temp.id(1)::text || '/img-prueba.jpg';
$$;
insert into storage.buckets(id,name,public) values ('promociones-imagenes','promociones-imagenes',false)
on conflict (id) do nothing;
insert into storage.objects(bucket_id,name,metadata)
values ('promociones-imagenes',pg_temp.imagen(),'{"eTag":"original-sintetico"}');
update public.promociones set imagen_ruta_storage = pg_temp.imagen() where id=pg_temp.id(1203);
create function pg_temp.sustituir_imagen() returns integer language plpgsql as $$
declare cambios integer;
begin
  update storage.objects set metadata = '{"eTag":"reemplazo-sintetico"}'
  where bucket_id = 'promociones-imagenes' and name = pg_temp.imagen();
  get diagnostics cambios = row_count;
  return cambios;
end
$$;
select cercly_comercial_privado.fijar_autorizacion(pg_temp.id(1),pg_temp.id(n),true)
from generate_series(10,21) n;
create temp table derechos_prueba as
select n, case when n in (10,13,16,19) then 'impulso' when n = 11 then 'estandar' else 'premium' end as plan
from generate_series(10,21) n;
select cercly_comercial_privado.registrar_resultado_compra(
  public.monetizacion_crear_intencion(pg_temp.id(n),plan,pg_temp.id(50+n)),
  'simulado','patrocinio-' || n,'aprobada',
  case plan when 'impulso' then 400 when 'estandar' then 800 else 1500 end,'USD')
from derechos_prueba order by n;

select ok(not has_table_privilege('authenticated','cercly_comercial_privado.asignaciones','update')
  and not has_function_privilege('anon','public.patrocinio_admin_decidir(uuid,uuid,text,text)','execute'),
  'Data API no concede escrituras directas ni moderación anónima');
set local role authenticated;
select is((select estado from public.patrocinio_elegibilidad(pg_temp.id(10)) where promocion_id = pg_temp.id(1001)),
  'elegible','el servidor identifica una oferta orgánica elegible');
select set_config('test.asignacion',pg_temp.reservar(10,1001,4001)::text,true);
select is(pg_temp.reservar(10,1001,4001),current_setting('test.asignacion')::uuid,'reintento idempotente de la reserva');
select throws_ok($$select pg_temp.reservar(10,1002,4002)$$,'PT409','Cupos agotados','Impulso reserva como máximo un cupo');
select throws_ok($$select public.patrocinio_admin_decidir(current_setting('test.asignacion')::uuid,null,'aprobar','Decisión falsa')$$,
  '42501',null,'el propietario no puede moderar');
select ok(not public.patrocinio_publico_vigente(current_setting('test.asignacion')::uuid),'reserva sin revisión queda fuera del catálogo');
select pg_temp.sesion(3);
select throws_ok($$select pg_temp.reservar(10,1002,4002)$$,'42501',null,'otro propietario no reserva cupos ajenos');
select throws_ok($$select public.patrocinio_historial(pg_temp.id(10))$$,'42501',null,'historial privado por establecimiento');
select throws_ok($$select public.patrocinio_elegibilidad(pg_temp.id(10))$$,'42501',null,'elegibilidad privada por establecimiento');

select pg_temp.sesion(2);
select lives_ok($$select pg_temp.decidir(current_setting('test.asignacion')::uuid,'rechazar')$$,'el administrador rechaza con motivo');
select pg_temp.sesion(1);
select is(public.monetizacion_resumen(pg_temp.id(10))->'derecho_activo'->>'disponibles','1','rechazo previo libera el cupo');
select is((select x->>'decision' from public.patrocinio_historial(pg_temp.id(10)) x where x->>'estado' = 'rechazada'),
  'Motivo sintético de revisión','propietario autorizado puede leer el motivo');
select set_config('test.impulso',pg_temp.reservar(10,1002,4002)::text,true);

select pg_temp.reservar(11,1100+n,4100+n) from generate_series(1,6) n;
select pg_temp.reservar(12,1200+n,4200+n) from generate_series(1,9) n;
select throws_ok($$select pg_temp.reservar(11,1107,4107)$$,'PT409','Cupos agotados','Estándar no supera seis');
select throws_ok($$select pg_temp.reservar(12,1210,4210)$$,'PT409','Cupos agotados','Premium no supera nueve');
select pg_temp.reservar(n,100*n+1,4400+n) from generate_series(13,21) n;
select pg_temp.sesion(2);
select pg_temp.decidir((p->>'id')::uuid,'aprobar') from public.patrocinio_admin_pendientes() p;
select is((select count(*)::int from public.patrocinio_admin_pendientes()),0,'la cola resuelve las solicitudes sintéticas');

select pg_temp.sesion(1);
select is(public.monetizacion_resumen(pg_temp.id(11))->'derecho_activo'->>'consumidos','6','Estándar consume seis al aprobar');
select is(public.monetizacion_resumen(pg_temp.id(12))->'derecho_activo'->>'consumidos','9','Premium consume nueve al aprobar');
select is(public.monetizacion_resumen(pg_temp.id(10))->'derecho_activo'->>'consumidos','1','Impulso consume un cupo');
select set_config('test.imagen',(select x->>'id' from public.patrocinio_historial(pg_temp.id(12)) x where x->>'promocion_id'=pg_temp.id(1203)::text),true);
select is(pg_temp.sustituir_imagen(),0,'la ruta patrocinada enlazada no puede sobrescribirse desde Data API');
select ok(public.patrocinio_publico_vigente(current_setting('test.imagen')::uuid),'creativa con imagen original revisada es elegible');
reset role;
select is(pg_temp.sustituir_imagen(),1,'cambio privilegiado del objeto para simular su sustitución');
set local role authenticated;
select ok(not public.patrocinio_publico_vigente(current_setting('test.imagen')::uuid),'cambiar la versión de la imagen invalida revisión aunque se conserve la ruta');

select set_config('test.principal', (select x->>'id' from public.patrocinio_historial(pg_temp.id(12)) x where x->>'promocion_id'=pg_temp.id(1201)::text),true);
select set_config('test.principal_dos', (select x->>'id' from public.patrocinio_historial(pg_temp.id(12)) x where x->>'promocion_id'=pg_temp.id(1202)::text),true);
select throws_ok($$select public.patrocinio_accion_propietario(pg_temp.id(10),current_setting('test.impulso')::uuid,'principal')$$,
  'PT409',null,'Impulso no elige promoción principal');
select public.patrocinio_accion_propietario(pg_temp.id(12),current_setting('test.principal')::uuid,'principal');
select public.patrocinio_accion_propietario(pg_temp.id(12),current_setting('test.principal_dos')::uuid,'principal');
select is((select promocion_id from public.monetizacion_promociones_vigentes(pg_temp.id(12)) where principal),
  pg_temp.id(1202),'Premium reemplaza su única promoción principal');
select is(pg_temp.reservar(12,1202,4202), current_setting('test.principal_dos')::uuid,'cambiar principal conserva la idempotencia original');

select pg_temp.sesion(3);
select is((select count(*)::int from public.patrocinio_catalogo('inicio',0,0,1000)),8,'Inicio respeta inventario pese a solicitar múltiples planes');
select is((select count(distinct x->'establecimientos'->>'id')::int from public.patrocinio_catalogo('inicio',0,0,1000) x),8,
  'Inicio permite una tarjeta como máximo por negocio');
select ok(not exists(select 1 from public.patrocinio_catalogo('inicio',0,0,1000) x
  where x->'establecimientos'->>'id' in (pg_temp.id(11)::text,pg_temp.id(15)::text)),
  'Inicio excluye Estándar y campañas fuera del radio PostGIS');
select ok((select count(*) between 2 and 3 from public.patrocinio_catalogo('inicio',0,0,1000) x
  where x->'establecimientos'->>'id' in (pg_temp.id(10)::text,pg_temp.id(13)::text,pg_temp.id(16)::text,pg_temp.id(19)::text)),
  'la ponderación reserva rotación de ambos grupos');
select ok(exists(select 1 from public.patrocinio_catalogo('promociones',0,0,1000) x
  where x->'establecimientos'->>'id'=pg_temp.id(11)::text), 'Estándar sí aparece en Promociones');
select is((select count(*)::int from public.patrocinio_catalogo('promociones',0,0,1000,p_busqueda=>'Oferta sintética 12-2')),1,
  'la búsqueda de patrocinio se aplica antes del límite');
select public.ugc_bloquear_responsable('promocion',pg_temp.id(1002));
select is((select count(*)::int from public.patrocinio_catalogo('inicio',0,0,1000)),0,'bloqueo del responsable elimina el catálogo patrocinado');
select ok(not public.patrocinio_publico_vigente(current_setting('test.impulso')::uuid),'un enlace abierto también respeta bloqueos');
select public.ugc_desbloquear(pg_temp.id(1));

reset role;
select pg_temp.sesion(1);
select set_config('test.rev_previa',(select revision_id::text from cercly_comercial_privado.asignaciones where id=current_setting('test.principal')::uuid),true);
update public.promociones set titulo='Nueva versión sintética' where id=pg_temp.id(1201);
set local role authenticated;
select ok(not public.patrocinio_publico_vigente(current_setting('test.principal')::uuid),'editar oferta invalida la versión aprobada');
select public.patrocinio_accion_propietario(pg_temp.id(12),current_setting('test.principal')::uuid,'solicitar_revision');
select pg_temp.sesion(2);
select throws_ok($$select public.patrocinio_admin_decidir(current_setting('test.principal')::uuid,current_setting('test.rev_previa')::uuid,'aprobar','Decisión de versión anterior')$$,
  'PT409',null,'una decisión tardía no aprueba la versión nueva');
select pg_temp.decidir(current_setting('test.principal')::uuid,'aprobar');
select ok(public.patrocinio_publico_vigente(current_setting('test.principal')::uuid),'la nueva creatividad aprobada vuelve a ser elegible');
select pg_temp.decidir(current_setting('test.principal')::uuid,'suspender');
select ok(not public.patrocinio_publico_vigente(current_setting('test.principal')::uuid),'suspensión retira de inmediato la proyección');
select pg_temp.decidir(current_setting('test.principal')::uuid,'retirar');
select pg_temp.sesion(1);
select is(public.monetizacion_resumen(pg_temp.id(12))->'derecho_activo'->>'disponibles','0','retirada posterior conserva el consumo');
reset role;
delete from public.promociones where id=pg_temp.id(1202);
select pg_temp.sesion(1);
select is(public.monetizacion_resumen(pg_temp.id(12))->'derecho_activo'->>'consumidos','9','eliminar después de publicar conserva consumo');
select ok(not public.patrocinio_publico_vigente(current_setting('test.principal_dos')::uuid),'una promoción eliminada no reaparece');
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin,radio_alerta_metros)
values(pg_temp.id(1202),pg_temp.id(12),'Nueva oferta con UUID anterior',now()-interval '1 day',now()+interval '1 day',100);
select throws_ok($$select public.patrocinio_accion_propietario(pg_temp.id(12),current_setting('test.principal_dos')::uuid,'solicitar_revision')$$,
  'PT409',null,'recrear un UUID no permite reaprovechar un consumo cerrado');
insert into cercly_ugc_privado.retirados(tipo,objetivo_id,responsable_id)
values('promocion',pg_temp.id(1002),pg_temp.id(1));
select ok(not public.patrocinio_publico_vigente(current_setting('test.impulso')::uuid),'retirada UGC domina el derecho comercial');
select is(cercly_comercial_privado.revertir_compra('simulado','patrocinio-11','reembolsada','Reembolso sintético'),
  'reembolsada','reembolso revoca visibilidad');
update cercly_comercial_privado.derechos set inicia_en=now()-interval '31 days',vence_en=now()-interval '1 day'
where establecimiento_id=pg_temp.id(12);
set local role anon;
select is((select count(*)::int from public.patrocinio_catalogo('promociones',p_busqueda=>'Oferta sintética 12')),0,
  'el plan vencido desaparece por consulta y sin cron');
select is((select count(*)::int from public.patrocinio_catalogo('promociones',p_busqueda=>'Oferta sintética 11')),0,
  'el plan reembolsado no aparece');
select ok(exists(select 1 from public.promociones where id=pg_temp.id(1101) and activa),
  'el reembolso conserva visible la promoción orgánica vigente');
reset role;
select ok(exists(select 1 from cercly_comercial_privado.auditoria where actor_id=pg_temp.id(2) and accion='decision_patrocinio'),
  'la auditoría identifica al moderador en decisiones comerciales');

select results_eq(
  $$select cercly_comercial_privado.patrocinio_rango(0,4,n,true,8) from generate_series(0,4) n$$,
  $$values (1::bigint),(5::bigint),(4::bigint),(2::bigint),(1::bigint)$$,
  'las ventanas desplazan turnos y vuelven al inicio');
select is(cercly_comercial_privado.patrocinio_rango(0,1,2,false,1),1::bigint,
  'un inventario de una tarjeta también rota hacia Impulso');
select * from finish();
rollback;
