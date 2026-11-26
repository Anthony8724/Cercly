begin;
set local lock_timeout = '5s';
create extension if not exists pgcrypto with schema extensions;

create table cercly_comercial_privado.metricas_clave (
  unica boolean primary key default true check (unica),
  secreto text not null
);
insert into cercly_comercial_privado.metricas_clave(secreto)
values (encode(extensions.gen_random_bytes(32),'hex'));

-- La hora comercial es la de Ecuador. El seudónimo cambia cada día.
create table cercly_comercial_privado.metricas_recibos (
  dia date not null,
  seudonimo bytea not null,
  asignacion_id uuid not null,
  superficie text not null check (superficie in ('inicio','promociones')),
  tipo text not null check (tipo in ('impresion','apertura')),
  primary key (dia,seudonimo,asignacion_id,superficie,tipo)
);
create table cercly_comercial_privado.metricas_diarias (
  asignacion_id uuid not null references cercly_comercial_privado.asignaciones(id),
  dia date not null,
  superficie text not null check (superficie in ('inicio','promociones')),
  impresiones bigint not null check (impresiones >= 0),
  aperturas bigint not null check (aperturas >= 0),
  primary key (asignacion_id,dia,superficie)
);
create index metricas_diarias_retencion on cercly_comercial_privado.metricas_diarias(dia);

alter table cercly_comercial_privado.metricas_clave enable row level security;
alter table cercly_comercial_privado.metricas_recibos enable row level security;
alter table cercly_comercial_privado.metricas_diarias enable row level security;
revoke all on cercly_comercial_privado.metricas_clave, cercly_comercial_privado.metricas_recibos,
  cercly_comercial_privado.metricas_diarias from public,anon,authenticated,service_role;

alter function public.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid)
  set schema cercly_comercial_privado;
revoke all on function cercly_comercial_privado.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid)
  from public,anon,authenticated,service_role;

create function public.patrocinio_catalogo(
  p_superficie text, p_latitud double precision default null, p_longitud double precision default null,
  p_radio_metros double precision default null, p_ciudad text default null, p_provincia text default null,
  p_categoria uuid default null, p_busqueda text default null, p_limite integer default 8,
  p_subcategoria uuid default null
) returns setof jsonb language sql stable security definer set search_path = '' as $$
  select filas.oferta || case when sesion.id is null or
    cercly_comercial_privado.vinculo_comercial(auth.uid(),a.establecimiento_id)
    then '{}'::jsonb
    else jsonb_build_object('exposicion', dato.payload || '.' || encode(
      extensions.hmac(dato.payload || ':' || sesion.id::text || ':' || auth.uid()::text,
        clave.secreto,'sha256'),'hex'))
    end
  from cercly_comercial_privado.patrocinio_catalogo(p_superficie,p_latitud,p_longitud,p_radio_metros,
    p_ciudad,p_provincia,p_categoria,p_busqueda,p_limite,p_subcategoria) with ordinality filas(oferta,orden)
  join cercly_comercial_privado.asignaciones a on a.id = (filas.oferta->>'asignacion_id')::uuid
  cross join cercly_comercial_privado.metricas_clave clave
  left join auth.sessions sesion on sesion.user_id = auth.uid()
    and sesion.id::text = auth.jwt()->>'session_id'
  cross join lateral (select concat_ws(':',a.id,p_superficie,a.revision_id,
    floor(extract(epoch from statement_timestamp()) * 1000)::bigint) as payload) dato
  order by filas.orden;
$$;

create function public.patrocinio_registrar_evento(p_exposicion text, p_tipo text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  usuario uuid := cercly_ugc_privado.exigir_sesion();
  sesion text := auth.jwt()->>'session_id';
  ahora timestamptz := clock_timestamp();
  dia_evento date := (ahora at time zone 'America/Guayaquil')::date;
  clave text;
  payload text;
  firmada text;
  piezas text[];
  asignacion uuid;
  superficie_evento text;
  revision uuid;
  edad bigint;
  seudonimo_evento bytea;
begin
  if p_tipo is null or p_tipo not in ('impresion','apertura') or p_exposicion is null
    or length(p_exposicion) > 180 or p_exposicion !~
       '^[0-9a-f-]{36}:(inicio|promociones):[0-9a-f-]{36}:[0-9]{13}[.][0-9a-f]{64}$' then
    return 'invalida';
  end if;
  select k.secreto into strict clave from cercly_comercial_privado.metricas_clave k;
  payload := split_part(p_exposicion,'.',1);
  firmada := encode(extensions.hmac(payload || ':' || sesion || ':' || usuario::text,clave,'sha256'),'hex');
  -- Separar la comparación de la firma del valor recibido y de sus prefijos.
  if extensions.hmac(firmada,clave,'sha256') <> extensions.hmac(split_part(p_exposicion,'.',2),clave,'sha256') then
    return 'invalida';
  end if;
  piezas := string_to_array(payload,':');
  asignacion := piezas[1]::uuid;
  superficie_evento := piezas[2];
  revision := piezas[3]::uuid;
  edad := floor(extract(epoch from ahora) * 1000)::bigint - piezas[4]::bigint;
  if edad < 0 or edad > 60000 or (p_tipo = 'impresion' and edad < 1000) then
    return 'fuera_de_ventana';
  end if;

  seudonimo_evento := extensions.hmac('lector:' || dia_evento || ':' || usuario::text,clave,'sha256');
  perform pg_advisory_xact_lock(hashtextextended('cercly.metricas:' || encode(seudonimo_evento,'hex'),0));
  ahora := clock_timestamp();
  if (ahora at time zone 'America/Guayaquil')::date <> dia_evento
    or floor(extract(epoch from ahora) * 1000)::bigint - piezas[4]::bigint > 60000 then
    return 'fuera_de_ventana';
  end if;
  if not exists (
    select 1 from cercly_comercial_privado.asignaciones a
    join cercly_comercial_privado.derechos d on d.id = a.derecho_id
    join cercly_comercial_privado.planes p on (p.codigo,p.version) = (d.codigo_plan,d.version_plan)
    where a.id = asignacion and a.revision_id = revision and d.periodo @> ahora
      and (superficie_evento = 'promociones' or p.carrusel in ('rotacion','prioritario'))
      and not cercly_comercial_privado.vinculo_comercial(usuario,a.establecimiento_id)
      and cercly_comercial_privado.patrocinio_visible(a,usuario,ahora)
  ) then
    return 'no_elegible';
  end if;
  if exists (
    select 1 from cercly_comercial_privado.metricas_recibos r
    where r.dia = dia_evento and r.seudonimo = seudonimo_evento
      and (r.asignacion_id,r.superficie,r.tipo) = (asignacion,superficie_evento,p_tipo)
  ) then
    return 'duplicado';
  end if;
  if (select count(*) from cercly_comercial_privado.metricas_recibos r
      where r.dia = dia_evento and r.seudonimo = seudonimo_evento and r.tipo = p_tipo) >= 100 then
    return 'limite';
  end if;
  insert into cercly_comercial_privado.metricas_recibos(dia,seudonimo,asignacion_id,superficie,tipo)
  values (dia_evento,seudonimo_evento,asignacion,superficie_evento,p_tipo);
  insert into cercly_comercial_privado.metricas_diarias as m(asignacion_id,dia,superficie,impresiones,aperturas)
  values (asignacion,dia_evento,superficie_evento,(p_tipo = 'impresion')::integer,(p_tipo = 'apertura')::integer)
  on conflict (asignacion_id,dia,superficie) do update set
    impresiones = m.impresiones + excluded.impresiones, aperturas = m.aperturas + excluded.aperturas;
  return 'registrado';
end
$$;

create function public.patrocinio_estadisticas(p_establecimiento uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  lector uuid := cercly_ugc_privado.exigir_sesion();
  derecho uuid;
  nivel text;
  datos jsonb;
begin
  if not cercly_comercial_privado.autorizado(lector,p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode = '42501';
  end if;
  select d.id,p.estadisticas into derecho,nivel
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.planes p on (p.codigo,p.version) = (d.codigo_plan,d.version_plan)
  where d.establecimiento_id = p_establecimiento and d.periodo @> statement_timestamp();
  if derecho is null then return jsonb_build_object('nivel','gratuitas'); end if;

  with eventos as (
    select m.dia,m.superficie,m.impresiones,m.aperturas,a.promocion_id,
      a.version_creativa->>'titulo' as titulo
    from cercly_comercial_privado.asignaciones a
    join cercly_comercial_privado.metricas_diarias m on m.asignacion_id = a.id
    where a.derecho_id = derecho
  )
  select jsonb_build_object(
    'nivel',nivel, 'impresiones',sum(e.impresiones), 'aperturas',sum(e.aperturas),
    'promociones',case when nivel in ('por_promocion','avanzadas') then (
      select jsonb_agg(to_jsonb(p) order by p.titulo,p.promocion_id) from (
        select promocion_id,max(titulo) titulo,sum(impresiones) impresiones,sum(aperturas) aperturas
        from eventos group by promocion_id
      ) p
    ) end,
    'superficies',case when nivel = 'avanzadas' then (
      select jsonb_agg(to_jsonb(s) order by s.superficie) from (
        select superficie,sum(impresiones) impresiones,sum(aperturas) aperturas
        from eventos group by superficie
      ) s
    ) end,
    'dias',case when nivel = 'avanzadas' then (
      select jsonb_agg(to_jsonb(d) order by d.dia) from (
        select dia,sum(impresiones) impresiones,sum(aperturas) aperturas from eventos group by dia
      ) d
    ) end
  ) into datos from eventos e;
  return datos;
end
$$;

create function cercly_comercial_privado.metricas_purgar()
returns void language plpgsql set search_path = '' as $$
declare hoy date := (statement_timestamp() at time zone 'America/Guayaquil')::date;
begin
  delete from cercly_comercial_privado.metricas_recibos where dia < hoy - 1;
  delete from cercly_comercial_privado.metricas_diarias where dia < hoy - 89;
end
$$;

revoke all on function cercly_comercial_privado.metricas_purgar() from public,anon,authenticated,service_role;
do $$
begin
  if current_setting('shared_preload_libraries') ~ '(^|[,[:space:]])pg_cron([,[:space:]]|$)'
    and exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
  end if;
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('cercly-retencion-metricas','15 * * * *',
      'select cercly_comercial_privado.metricas_purgar()');
  end if;
end
$$;

revoke all on function public.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid),
  public.patrocinio_registrar_evento(text,text),public.patrocinio_estadisticas(uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid)
  to anon,authenticated;
grant execute on function public.patrocinio_registrar_evento(text,text), public.patrocinio_estadisticas(uuid) to authenticated;
commit;
