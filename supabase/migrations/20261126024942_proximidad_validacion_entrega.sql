begin;
set local lock_timeout = '5s';

create table cercly_notification_private.proximidad_controles (
  unica boolean primary key default true check (unica),
  radar boolean not null default false,
  geofencing boolean not null default false,
  fcm boolean not null default false
);
insert into cercly_notification_private.proximidad_controles default values;
alter table cercly_notification_private.proximidad_controles enable row level security;
revoke all on cercly_notification_private.proximidad_controles from public,anon,authenticated,service_role;

alter table public.push_preferences
  add column radar_consented_at timestamptz;
alter table public.promotion_push_reservations
  drop constraint promotion_push_reservations_channel_check,
  add constraint promotion_push_reservations_channel_check check (channel in ('radar','geofencing','fcm')),
  add column authorized_session_id uuid,
  add column presentation_expires_at timestamptz,
  add column presentation_started_at timestamptz,
  add column radius_required integer,
  add column business_position bytea,
  add column utc_offset_minutes smallint;

create function cercly_notification_private.canal_habilitado(p_canal text)
returns boolean language sql stable set search_path='' as $$
  select case p_canal when 'radar' then radar when 'geofencing' then geofencing when 'fcm' then fcm else false end
  from cercly_notification_private.proximidad_controles;
$$;

create function cercly_notification_private.sesion_vigente(p_usuario uuid,p_sesion uuid)
returns boolean language sql stable set search_path='' as $$
  select exists (
    select 1 from auth.sessions s join auth.users u on u.id=s.user_id
    where s.id=p_sesion and s.user_id=p_usuario and not coalesce(u.is_anonymous,false)
      and (s.not_after is null or s.not_after>statement_timestamp())
      and (u.banned_until is null or u.banned_until<=statement_timestamp())
  );
$$;

create or replace function cercly_notification_private.exigir_sesion_activa()
returns void language plpgsql security definer set search_path='' as $$
declare s uuid;
begin
  begin s := (auth.jwt()->>'session_id')::uuid;
  exception when invalid_text_representation then s := null;
  end;
  if not cercly_notification_private.sesion_vigente(auth.uid(),s) then
    raise exception 'active session required' using errcode='28000';
  end if;
end $$;

-- Aquí no se permite la excepción UGC de propietario o administrador.
create function cercly_notification_private.promocion_elegible(
  p public.promociones,e public.establecimientos,u uuid,t timestamptz
) returns boolean language sql stable set search_path='' as $$
  select p.establecimiento_id=e.id and p.activa and p.fecha_inicio<=t and p.fecha_fin>t
    and e.estado='aprobado' and e.publicable
    and not exists(select 1 from cercly_ugc_privado.retirados r
      where (r.tipo='promocion' and r.objetivo_id=p.id)
        or (r.tipo='establecimiento' and r.objetivo_id=e.id)
        or (r.tipo='propietario' and r.responsable_id=e.propietario_id))
    and not exists(select 1 from cercly_ugc_privado.bloqueos b
      where (b.usuario_id=u and b.bloqueado_id=e.propietario_id)
        or (b.usuario_id=e.propietario_id and b.bloqueado_id=u))
    and (not exists(select 1 from public.preferencias_usuario_categorias c where c.usuario_id=u)
      or exists(select 1 from public.preferencias_usuario_categorias c
        where c.usuario_id=u and c.categoria_id=e.categoria_id));
$$;

create function cercly_notification_private.consentimiento(canal text,p public.push_preferences)
returns boolean language sql immutable set search_path='' as $$
  select case canal
    when 'radar' then p.radar_consented_at is not null
    when 'geofencing' then p.geofencing_enabled and p.geofencing_consented_at is not null and p.geofencing_location_consented_at is not null
    when 'fcm' then p.enabled and p.consented_at is not null and p.location_consent_at is not null
    else false end;
$$;

create function public.proximidad_configurar_radar(p_consentimiento boolean,p_radio integer,p_limite integer,
  p_descanso_inicio integer,p_descanso_fin integer) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid := auth.uid();
begin
  perform cercly_notification_private.exigir_sesion_activa();
  if p_consentimiento is null or p_radio is null or p_radio not in (1000,1500,3000,5000,10000)
    or p_limite is null or p_limite not in (3,6,10)
    or (p_descanso_inicio is null)<>(p_descanso_fin is null)
    or p_descanso_inicio not between 0 and 1439 or p_descanso_fin not between 0 and 1439
    or p_descanso_inicio=p_descanso_fin then
    raise exception 'Preferencias de proximidad inválidas' using errcode='22023';
  end if;
  insert into public.push_preferences as p(user_id,radar_consented_at,radius_meters,daily_limit,quiet_start_minutes,quiet_end_minutes)
    values(u,case when p_consentimiento then clock_timestamp() end,p_radio,p_limite,p_descanso_inicio,p_descanso_fin)
  on conflict(user_id) do update set
    radar_consented_at=case when p_consentimiento then coalesce(p.radar_consented_at,excluded.radar_consented_at) end,
    radius_meters=excluded.radius_meters,daily_limit=excluded.daily_limit,
    quiet_start_minutes=excluded.quiet_start_minutes,quiet_end_minutes=excluded.quiet_end_minutes,
    geofencing_enabled=p_consentimiento and p.geofencing_enabled,
    geofencing_consented_at=case when p_consentimiento then p.geofencing_consented_at end,
    geofencing_location_consented_at=case when p_consentimiento then p.geofencing_location_consented_at end,
    updated_at=clock_timestamp();
end $$;

create function public.proximidad_candidatas(p_latitud double precision,p_longitud double precision,p_radio integer)
returns setof jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid := auth.uid(); t timestamptz:=statement_timestamp(); punto extensions.geography;
begin
  perform cercly_notification_private.exigir_sesion_activa();
  if p_latitud is null or p_longitud is null or p_radio is null or p_latitud not between -90 and 90
    or p_longitud not between -180 and 180 or p_radio not between 1 and 25000 then
    raise exception 'Radio o ubicación inválidos' using errcode='22023';
  end if;
  punto := extensions.st_setsrid(extensions.st_makepoint(p_longitud,p_latitud),4326)::extensions.geography;
  return query select jsonb_build_object('id',p.id,'titulo',p.titulo,'descripcion',p.descripcion,'activa',p.activa,
    'fecha_inicio',p.fecha_inicio,'fecha_fin',p.fecha_fin,'radio_alerta_metros',p.radio_alerta_metros,
    'distancia_metros',extensions.st_distance(e.ubicacion,punto),'establecimientos',
    jsonb_build_object('id',e.id,'nombre',e.nombre,'latitud',e.latitud,'longitud',e.longitud,
      'categorias',jsonb_build_object('nombre',c.nombre)))
  from public.establecimientos e join public.categorias c on c.id=e.categoria_id
  join public.promociones p on p.establecimiento_id=e.id
  where extensions.st_dwithin(e.ubicacion,punto,p_radio)
    and cercly_notification_private.promocion_elegible(p,e,u,t)
  order by extensions.st_distance(e.ubicacion,punto),p.id limit 100;
end $$;

create function public.proximidad_puede_abrir(p_promocion uuid,p_establecimiento uuid)
returns boolean language plpgsql stable security definer set search_path='' as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  return exists(select 1 from public.promociones p join public.establecimientos e on e.id=p.establecimiento_id
    where p.id=p_promocion and e.id=p_establecimiento and
      cercly_notification_private.promocion_elegible(p,e,auth.uid(),statement_timestamp()));
end $$;

create or replace function cercly_notification_private.reservar_comun(
  p_channel text,
  p_promotion_id uuid,
  p_user_id uuid,
  p_installation_id uuid,
  p_event_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_meters double precision,
  p_observed_at timestamptz,
  p_utc_offset_minutes smallint
)
returns table (
  reservation_id uuid,
  event_id uuid,
  promotion_id uuid,
  establishment_id uuid,
  fcm_installation_id text,
  promotion_title text,
  promotion_description text,
  establishment_name text
)
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $function$
declare
  v_preferences public.push_preferences%rowtype;
  v_session uuid;
  v_t timestamptz := clock_timestamp();
  v_point extensions.geography;
  v_local_time timestamp;
  v_local_minute integer;
  v_promotion public.promociones%rowtype;
  v_establishment public.establecimientos%rowtype;
  v_token text;
  v_reservation_id uuid;
begin
  if p_channel is null or p_channel not in ('fcm','geofencing','radar')
     or (p_channel='fcm' and p_installation_id is null)
     or (p_channel in ('geofencing','radar') and p_promotion_id is null)
     or p_user_id is null or p_event_id is null
     or p_latitude is null or p_longitude is null
     or p_accuracy_meters is null or p_observed_at is null
     or p_utc_offset_minutes is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180
     or p_accuracy_meters <= 0 or p_accuracy_meters > 100
     or p_utc_offset_minutes not between -840 and 840
     or p_observed_at < v_t - interval '2 minutes'
     or p_observed_at > v_t + interval '15 seconds' then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));
  v_t := clock_timestamp();
  if p_observed_at < v_t - interval '2 minutes' then return; end if;
  if not cercly_notification_private.canal_habilitado(p_channel) then return; end if;
  v_point := extensions.st_setsrid(extensions.st_makepoint(p_longitude,p_latitude),4326)::extensions.geography;
  if p_channel <> 'fcm' then v_session := (auth.jwt()->>'session_id')::uuid; end if;

  if exists (
    select 1 from public.promotion_push_reservations r
    where r.user_id = p_user_id and r.event_id = p_event_id
  ) then
    return;
  end if;

  select p.* into v_preferences
  from public.push_preferences p
  where p.user_id = p_user_id
  for update;
  if not found then return; end if;
  if not cercly_notification_private.consentimiento(p_channel,v_preferences) then return; end if;

  if p_channel='fcm' then
  select i.fcm_installation_id,i.authorized_session_id into v_token,v_session
  from public.fcm_installations i
  where i.installation_id = p_installation_id
    and i.user_id = p_user_id
    and i.active;
  if not found then return; end if;
  update public.fcm_installations i
  set last_seen_at = v_t
  where i.installation_id = p_installation_id;
  end if;

  if not cercly_notification_private.sesion_vigente(p_user_id,v_session) then return; end if;

  v_local_time := (v_t at time zone 'UTC')
    + make_interval(mins => p_utc_offset_minutes);
  v_local_minute := extract(hour from v_local_time)::integer * 60
    + extract(minute from v_local_time)::integer;
  if v_preferences.quiet_start_minutes is not null then
    if v_preferences.quiet_start_minutes < v_preferences.quiet_end_minutes then
      if v_local_minute >= v_preferences.quiet_start_minutes
         and v_local_minute < v_preferences.quiet_end_minutes then
        return;
      end if;
    elsif v_local_minute >= v_preferences.quiet_start_minutes
       or v_local_minute < v_preferences.quiet_end_minutes then
      return;
    end if;
  end if;

  if exists (
    select 1 from public.promotion_push_reservations r
    where r.user_id = p_user_id
      and r.created_at > v_t - interval '24 hours'
  ) and (
    select count(*) from public.promotion_push_reservations r
    where r.user_id = p_user_id
      and r.created_at > v_t - interval '24 hours'
  ) >= v_preferences.daily_limit then
    return;
  end if;
  if exists (
    select 1 from public.promotion_push_reservations r
    where r.user_id = p_user_id
      and r.created_at > v_t - interval '15 minutes'
  ) then
    return;
  end if;

  select p.*
  into v_promotion
  from public.promociones p
  join public.establecimientos e on e.id = p.establecimiento_id
  where (p_promotion_id is null or p.id=p_promotion_id)
    and cercly_notification_private.promocion_elegible(p,e,p_user_id,v_t)
    and extensions.st_dwithin(e.ubicacion,v_point,1500)
    and p_accuracy_meters <= p.radio_alerta_metros::double precision / 2
    and extensions.st_distance(e.ubicacion,v_point) + p_accuracy_meters <= least(
      1500.0, v_preferences.radius_meters::double precision, p.radio_alerta_metros::double precision
    )
    and not exists (
      select 1 from public.promotion_push_reservations r
      where r.user_id = p_user_id and r.promotion_id = p.id
    )
    and not exists (
      select 1 from public.promotion_push_reservations r
      where r.user_id = p_user_id
        and r.establishment_id = e.id
        and r.created_at > v_t - interval '4 hours'
    )
  order by extensions.st_distance(e.ubicacion,v_point), p.id
  limit 1
  for share of p, e;
  if not found then return; end if;

  select e.* into v_establishment
  from public.establecimientos e
  where e.id = v_promotion.establecimiento_id
    and e.estado = 'aprobado'::public.estado_establecimiento
    and e.publicable
  for share;
  if not found then return; end if;

  insert into public.promotion_push_reservations (
    user_id, installation_id, promotion_id, establishment_id, event_id, channel,
    authorized_session_id, presentation_expires_at, radius_required, business_position, utc_offset_minutes
  ) values (
    p_user_id, case when p_channel='fcm' then p_installation_id else null end, v_promotion.id,
    v_establishment.id, p_event_id, p_channel,
    v_session, least(v_t+interval '25 seconds',p_observed_at+interval '2 minutes'),
    ceil(extensions.st_distance(v_establishment.ubicacion,v_point)+p_accuracy_meters)::integer,
    extensions.digest(convert_to(v_establishment.ubicacion::text,'UTF8'),'sha256'),p_utc_offset_minutes
  ) returning id into v_reservation_id;

  return query select
    v_reservation_id,
    p_event_id,
    v_promotion.id,
    v_establishment.id,
    v_token,
    left(v_promotion.titulo::text, 120),
    v_promotion.descripcion::text,
    left(v_establishment.nombre::text, 120);
end;
$function$;

create function public.proximidad_reservar_radar(p_promotion_id uuid,p_event_id uuid,p_latitude double precision,
  p_longitude double precision,p_accuracy_meters double precision,p_observed_at timestamptz,p_utc_offset_minutes smallint)
returns uuid language plpgsql security definer set search_path='' as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  return (select r.reservation_id from cercly_notification_private.reservar_comun('radar',p_promotion_id,auth.uid(),null,
    p_event_id,p_latitude,p_longitude,p_accuracy_meters,p_observed_at,p_utc_offset_minutes) r);
end $$;

-- Una reserva se autoriza una sola vez. Los estados inciertos preservan la
-- deduplicación. La última validación nunca confía en un título del cliente.
create function cercly_notification_private.autorizar_presentacion(p_reserva uuid,p_usuario uuid,p_sesion uuid,p_fcm boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.promotion_push_reservations; v public.push_preferences;
  t timestamptz; minuto integer; ficha jsonb;
begin
  select * into r from public.promotion_push_reservations where id=p_reserva for update;
  t:=clock_timestamp();
  if r.status is distinct from 'reserved' or r.presentation_started_at is not null
    or r.presentation_expires_at is null or r.presentation_expires_at<=t
    or r.authorized_session_id is distinct from p_sesion
    or ((r.channel='fcm') is distinct from p_fcm)
    or (not p_fcm and r.user_id is distinct from p_usuario)
    or not cercly_notification_private.canal_habilitado(r.channel)
    or not cercly_notification_private.sesion_vigente(r.user_id,p_sesion) then return null; end if;
  select * into v from public.push_preferences where user_id=r.user_id;
  if not found or not cercly_notification_private.consentimiento(r.channel,v) then return null; end if;
  if p_fcm and not exists(
    select 1 from public.fcm_installations i where i.installation_id=r.installation_id and i.user_id=r.user_id
      and i.active and i.authorized_session_id=p_sesion
      and extensions.digest(convert_to(i.fcm_installation_id,'UTF8'),'sha256')=r.fcm_token_sha256
      and i.fcm_token_generation=r.fcm_token_generation
      and not exists(select 1 from cercly_notification_private.fcm_retired_sessions x
        where x.installation_id=i.installation_id and x.session_id=p_sesion)
  ) then return null; end if;

  minuto := extract(hour from (t at time zone 'UTC')+make_interval(mins=>r.utc_offset_minutes))::integer*60
    + extract(minute from (t at time zone 'UTC')+make_interval(mins=>r.utc_offset_minutes))::integer;
  if v.quiet_start_minutes is not null and (case when v.quiet_start_minutes<v.quiet_end_minutes
    then minuto>=v.quiet_start_minutes and minuto<v.quiet_end_minutes
    else minuto>=v.quiet_start_minutes or minuto<v.quiet_end_minutes end) then return null; end if;

  select jsonb_build_object('promotion_id',p.id,'establishment_id',e.id,
    'titulo',left(p.titulo,120),'negocio',left(e.nombre,120)) into ficha
  from public.promociones p join public.establecimientos e on e.id=p.establecimiento_id
  where p.id=r.promotion_id and e.id=r.establishment_id
    and r.radius_required<=least(1500,v.radius_meters,p.radio_alerta_metros)
    and r.business_position=extensions.digest(convert_to(e.ubicacion::text,'UTF8'),'sha256')
    and cercly_notification_private.promocion_elegible(p,e,r.user_id,t);
  if not found then return null; end if;
  update public.promotion_push_reservations set presentation_started_at=t,radius_required=null,business_position=null
    where id=r.id;
  return ficha;
end $$;

create function public.proximidad_autorizar_presentacion(p_reserva uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  return cercly_notification_private.autorizar_presentacion(p_reserva,auth.uid(),(auth.jwt()->>'session_id')::uuid,false);
end $$;

create or replace function public.entrega_fcm_autorizada(p_reservation_id uuid,p_session_id uuid) returns boolean
language sql security definer set search_path='' as $$
  select cercly_notification_private.autorizar_presentacion(p_reservation_id,null,p_session_id,true) is not null;
$$;

create function public.proximidad_finalizar(p_reservation_id uuid,p_status text)
returns void language plpgsql security definer set search_path='' as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  if p_status is null or p_status not in ('sent','failed') then
    raise exception 'invalid delivery status' using errcode='22023';
  end if;
  update public.promotion_push_reservations set status=p_status,completed_at=clock_timestamp(),
    radius_required=null,business_position=null
  where id=p_reservation_id and user_id=auth.uid() and channel in ('radar','geofencing') and status='reserved'
    and authorized_session_id=(auth.jwt()->>'session_id')::uuid
    and (p_status='failed' or presentation_started_at is not null);
end $$;

create or replace function public.finalizar_reserva_geofencing(p_reservation_id uuid,p_status text)
returns void language plpgsql security definer set search_path='' as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  if p_status is null or p_status not in ('sent','failed') then
    raise exception 'invalid delivery status' using errcode='22023';
  end if;
  if exists(select 1 from public.promotion_push_reservations where id=p_reservation_id
    and user_id=auth.uid() and channel='geofencing'
    and authorized_session_id=(auth.jwt()->>'session_id')::uuid) then
    perform public.proximidad_finalizar(p_reservation_id,p_status);
  end if;
end $$;

revoke all on function cercly_notification_private.canal_habilitado(text),
  cercly_notification_private.sesion_vigente(uuid,uuid),
  cercly_notification_private.promocion_elegible(public.promociones,public.establecimientos,uuid,timestamptz),
  cercly_notification_private.consentimiento(text,public.push_preferences),
  cercly_notification_private.autorizar_presentacion(uuid,uuid,uuid,boolean)
from public,anon,authenticated,service_role;
revoke all on function public.proximidad_configurar_radar(boolean,integer,integer,integer,integer),
  public.proximidad_candidatas(double precision,double precision,integer), public.proximidad_puede_abrir(uuid,uuid),
  public.proximidad_reservar_radar(uuid,uuid,double precision,double precision,double precision,timestamptz,smallint),
  public.proximidad_autorizar_presentacion(uuid), public.proximidad_finalizar(uuid,text)
from public,anon,authenticated,service_role;
grant execute on function public.proximidad_configurar_radar(boolean,integer,integer,integer,integer),
  public.proximidad_candidatas(double precision,double precision,integer), public.proximidad_puede_abrir(uuid,uuid),
  public.proximidad_reservar_radar(uuid,uuid,double precision,double precision,double precision,timestamptz,smallint),
  public.proximidad_autorizar_presentacion(uuid), public.proximidad_finalizar(uuid,text)
to authenticated;
commit;
