begin;
select no_plan();

create function pg_temp.id(n int) returns uuid language sql immutable as $$
  select ('b6100000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid;
$$;
create function pg_temp.sesion(n int, sesion int default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub',pg_temp.id(n)::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',pg_temp.id(n),'session_id',pg_temp.id(coalesce(sesion,n)))::text,true);
end
$$;
insert into auth.users(id,email,raw_user_meta_data)
select pg_temp.id(n),n || '@metricas.cercly.test','{}'::jsonb from generate_series(1,3) n;
insert into auth.sessions(id,user_id,created_at)
select pg_temp.id(n),pg_temp.id(least(n,3)),now() from generate_series(1,4) n;
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable)
values(pg_temp.id(5),pg_temp.id(1),(select id from public.categorias order by id limit 1),
  'Comercio métricas','Dirección sintética',0,0,'aprobado',true);
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin,radio_alerta_metros)
values(pg_temp.id(6),pg_temp.id(5),'Oferta métricas',now() - interval '1 hour',now() + interval '1 day',100);
select pg_temp.sesion(1);
select public.ugc_aceptar_normas(version,huella) from cercly_ugc_privado.normas where vigente;
select cercly_comercial_privado.fijar_autorizacion(pg_temp.id(1),pg_temp.id(5),true);
select set_config('test.intencion',
  public.monetizacion_crear_intencion(pg_temp.id(5),'premium',pg_temp.id(7))::text,true);
select cercly_comercial_privado.registrar_resultado_compra(current_setting('test.intencion')::uuid,
  'simulado','metricas-b6','aprobada',1500,'USD');
select set_config('test.asignacion',
  public.monetizacion_reservar_promocion(pg_temp.id(5),pg_temp.id(6),pg_temp.id(8))::text,true);
select cercly_comercial_privado.resolver_asignacion(current_setting('test.asignacion')::uuid,true,'Aprobación sintética');

select ok(not has_table_privilege('authenticated','cercly_comercial_privado.metricas_clave','select')
  and not has_table_privilege('authenticated','cercly_comercial_privado.metricas_recibos','insert')
  and not has_table_privilege('authenticated','cercly_comercial_privado.metricas_diarias','update'),
  'clave, recibos y agregados no se exponen en Data API');
select ok(not has_function_privilege('anon','public.patrocinio_registrar_evento(text,text)','execute'),
  'una visita anónima no escribe eventos');
set local role authenticated;
select is(public.patrocinio_estadisticas(pg_temp.id(5))->'impresiones','null'::jsonb,
  'el panel pago comienza sin datos medidos');
select ok(not (select p ? 'exposicion' from public.patrocinio_catalogo('inicio',p_busqueda=>'Oferta métricas') p),
  'la cuenta con vínculo comercial no mide su propia campaña');
select pg_temp.sesion(2);
select set_config('test.exposicion',
  (select p->>'exposicion' from public.patrocinio_catalogo('promociones',p_busqueda=>'Oferta métricas') p),true);
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'impresion'),
  'fuera_de_ventana','una impresión inmediata no cumple la ventana del servidor');
select is(public.patrocinio_registrar_evento('credencial-inventada','apertura'),'invalida','rechaza prueba inventada');
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'contacto'),
  'invalida','se admiten exclusivamente dos tipos de evento');
select pg_temp.sesion(3);
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'apertura'),
  'invalida','una cuenta ajena no reutiliza la credencial');
select throws_ok($$select public.patrocinio_estadisticas(pg_temp.id(5))$$,
  '42501',null,'un lector no puede consultar rendimiento ajeno');
select pg_temp.sesion(2);
select pg_sleep(1.05);
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'impresion'),
  'registrado','primera impresión elegible');
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'impresion'),
  'duplicado','reintentar no suma otra impresión');
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'apertura'),
  'registrado','la apertura es independiente de la impresión');

select pg_temp.sesion(3,4);
select set_config('test.inicio',
  (select p->>'exposicion' from public.patrocinio_catalogo('inicio',p_busqueda=>'Oferta métricas') p),true);
select pg_temp.sesion(3);
select is(public.patrocinio_registrar_evento(current_setting('test.inicio'),'apertura'),
  'invalida','la credencial también está ligada a la sesión firmada');
select pg_temp.sesion(3,4);
select is(public.patrocinio_registrar_evento(current_setting('test.inicio'),'apertura'),
  'registrado','la superficie firmada cuenta de forma independiente');
select pg_temp.sesion(1);
select is(public.patrocinio_estadisticas(pg_temp.id(5))->>'impresiones','1','Premium ve impresiones reales');
select is(public.patrocinio_estadisticas(pg_temp.id(5))->>'aperturas','2','Premium ve aperturas reales');
select is(jsonb_array_length(public.patrocinio_estadisticas(pg_temp.id(5))->'superficies'),2,'desglose Premium por dos superficies');
select is(jsonb_array_length(public.patrocinio_estadisticas(pg_temp.id(5))->'promociones'),1,'desglose Premium por promoción');
select is(jsonb_array_length(public.patrocinio_estadisticas(pg_temp.id(5))->'dias'),1,'agrupación diaria Ecuador');

reset role;
-- Simular actividad previa para demostrar el tope diario sin generar tráfico.
insert into cercly_comercial_privado.metricas_recibos
select dia,seudonimo,gen_random_uuid(),'inicio','apertura'
from (select dia,seudonimo from cercly_comercial_privado.metricas_recibos
      where superficie='inicio' and tipo='apertura' limit 1) r cross join generate_series(1,99);
set local role authenticated;
select pg_temp.sesion(3,4);
select is(public.patrocinio_registrar_evento(
  (select p->>'exposicion' from public.patrocinio_catalogo('promociones',p_busqueda=>'Oferta métricas') p),'apertura'),
  'limite','tope diario del lector entre superficies');
select public.ugc_bloquear_responsable('promocion',pg_temp.id(6));
select is(public.patrocinio_registrar_evento(current_setting('test.inicio'),'apertura'),
  'no_elegible','bloqueo posterior a la consulta invalida la exposición');
reset role;
select cercly_comercial_privado.revertir_compra('simulado','metricas-b6','reembolsada','Reembolso sintético');
select pg_temp.sesion(2);
select is(public.patrocinio_registrar_evento(current_setting('test.exposicion'),'apertura'),
  'no_elegible','reembolso invalida una prueba aún firmada');
select pg_temp.sesion(1);
select is(public.patrocinio_estadisticas(pg_temp.id(5))->>'nivel','gratuitas','reportes limitados al derecho vigente');

insert into cercly_comercial_privado.metricas_recibos values
  ((now() at time zone 'America/Guayaquil')::date - 3, '\x0000'::bytea,pg_temp.id(6),'inicio','apertura');
insert into cercly_comercial_privado.metricas_diarias values
  (current_setting('test.asignacion')::uuid,(now() at time zone 'America/Guayaquil')::date - 90,'inicio',1,1);
select cercly_comercial_privado.metricas_purgar();
select ok(not exists(select 1 from cercly_comercial_privado.metricas_recibos where seudonimo='\x0000'::bytea),
  'purga recibos de días anteriores al período corto');
select ok(not exists(select 1 from cercly_comercial_privado.metricas_diarias
  where dia < (now() at time zone 'America/Guayaquil')::date - 89),'purga agregados al alcanzar 90 días');

-- Dos planes con hechos medidos para comprobar la proyección de cada nivel.
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable)
select pg_temp.id(n),pg_temp.id(1),(select id from public.categorias order by id limit 1),
  'Comercio proyección ' || n,'Dirección sintética',0,0,'aprobado',true from unnest(array[15,25]) n;
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin)
select pg_temp.id(n+1),pg_temp.id(n),'Oferta nivel ' || n,now()-interval '1 hour',now()+interval '1 day'
from unnest(array[15,25]) n;
select cercly_comercial_privado.fijar_autorizacion(pg_temp.id(1),pg_temp.id(n),true)
from unnest(array[15,25]) n;
select cercly_comercial_privado.registrar_resultado_compra(
  public.monetizacion_crear_intencion(pg_temp.id(n),plan,pg_temp.id(n+2)),
  'simulado','nivel-'||n,'aprobada',precio,'USD')
from (values (15,'impulso',400),(25,'estandar',800)) f(n,plan,precio);
select cercly_comercial_privado.resolver_asignacion(
  public.monetizacion_reservar_promocion(pg_temp.id(n),pg_temp.id(n+1),pg_temp.id(n+3)),true,'Nivel sintético')
from unnest(array[15,25]) n;
insert into cercly_comercial_privado.metricas_diarias
select id,(now() at time zone 'America/Guayaquil')::date,'promociones',1,1
from cercly_comercial_privado.asignaciones where establecimiento_id in (pg_temp.id(15),pg_temp.id(25));
set local role authenticated;
select is(public.patrocinio_estadisticas(pg_temp.id(15))->>'nivel','basicas','Impulso recibe totales básicos');
select is(public.patrocinio_estadisticas(pg_temp.id(15))->'promociones','null'::jsonb,'Impulso no recibe desglose');
select is(jsonb_array_length(public.patrocinio_estadisticas(pg_temp.id(25))->'promociones'),1,'Estándar recibe desglose por promoción');
select is(public.patrocinio_estadisticas(pg_temp.id(25))->'superficies','null'::jsonb,'Estándar no recibe el desglose Premium');
reset role;

select * from finish();
rollback;
