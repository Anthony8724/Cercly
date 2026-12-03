begin;
set local lock_timeout = '5s';

-- Controles operativos, independientes de la autorización de compras y envíos.
create table cercly_comercial_privado.actualizacion_103 (
  unica boolean primary key default true check (unica),
  comercial boolean not null default false
);
alter table cercly_comercial_privado.actualizacion_103 enable row level security;
revoke all on cercly_comercial_privado.actualizacion_103 from public, anon, authenticated, service_role;
insert into cercly_comercial_privado.actualizacion_103 default values;

-- Lectura de disponibilidad para el arranque de Cercly. No devuelve datos de cuentas.
create function public.cercly_actualizacion_103()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'comercial', coalesce((select comercial from cercly_comercial_privado.actualizacion_103), false),
    'radar', coalesce(cercly_notification_private.canal_habilitado('radar'), false),
    'geofencing', coalesce(cercly_notification_private.canal_habilitado('geofencing'), false),
    'fcm', coalesce(cercly_notification_private.canal_habilitado('fcm'), false)
  );
$$;
revoke all on function public.cercly_actualizacion_103() from public, anon, authenticated, service_role;
grant execute on function public.cercly_actualizacion_103() to anon, authenticated;

-- El aviso de Android solo contiene una referencia opaca. El detalle exige la
-- instalación y sesión originales, consentimiento y contenido todavía vigente.
create function public.proximidad_abrir_aviso_fcm(p_evento uuid,p_promocion uuid,p_establecimiento uuid)
returns boolean language plpgsql stable security definer set search_path = ''
as $$
begin
  perform cercly_notification_private.exigir_sesion_activa();
  return coalesce(cercly_notification_private.canal_habilitado('fcm'),false) and exists (
    select 1 from public.promotion_push_reservations r
    join public.push_preferences v on v.user_id=r.user_id
    join public.fcm_installations i on i.installation_id=r.installation_id and i.user_id=r.user_id
    join public.promociones p on p.id=r.promotion_id
    join public.establecimientos e on e.id=r.establishment_id
    where r.user_id=auth.uid() and r.event_id=p_evento and r.promotion_id=p_promocion
      and r.establishment_id=p_establecimiento and r.channel='fcm' and r.status in ('sent','reserved')
      and r.presentation_started_at>statement_timestamp()-interval '1 day'
      and r.authorized_session_id=(auth.jwt()->>'session_id')::uuid
      and i.active and i.authorized_session_id=r.authorized_session_id
      and i.fcm_token_generation=r.fcm_token_generation
      and not exists(select 1 from cercly_notification_private.fcm_retired_sessions x
        where x.installation_id=i.installation_id and x.session_id=r.authorized_session_id)
      and cercly_notification_private.consentimiento('fcm',v)
      and cercly_notification_private.promocion_elegible(p,e,r.user_id,statement_timestamp())
  );
end;
$$;
revoke all on function public.proximidad_abrir_aviso_fcm(uuid,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.proximidad_abrir_aviso_fcm(uuid,uuid,uuid) to authenticated;

commit;
