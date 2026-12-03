begin;
set local lock_timeout='5s';

create or replace function cercly_comercial_privado.play_sesion_vigente(p_usuario uuid, p_sesion uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from auth.sessions s join auth.users u on u.id=s.user_id
    where s.id=p_sesion and s.user_id=p_usuario and not coalesce(u.is_anonymous,false)
      and (s.not_after is null or s.not_after>statement_timestamp())
      and (u.banned_until is null or u.banned_until<=statement_timestamp()));
$$;

-- El contexto opaco de Play permite recuperar una compra sin guardar el token
-- en Flutter ni elegir otra intención o negocio por coincidencia del SKU.
create function public.monetizacion_play_recuperar_contexto(p_contexto uuid,p_cuenta uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid := cercly_ugc_privado.exigir_sesion();
begin
  if not cercly_comercial_privado.play_sesion_vigente(u,(auth.jwt()->>'session_id')::uuid) then
    raise exception 'Sesión de compra no vigente' using errcode='28000';
  end if;
  return (select jsonb_build_object('intencion_id',i.id,'establecimiento_id',i.establecimiento_id,
    'producto',p.producto,'cuenta_opaca',p.cuenta,'contexto_opaco',p.contexto)
  from cercly_comercial_privado.play_intenciones p join cercly_comercial_privado.intenciones i on i.id=p.intencion_id
  where p.contexto=p_contexto and p.cuenta=p_cuenta and i.comprador_id=u
    and cercly_comercial_privado.autorizado(u,i.establecimiento_id));
end $$;
revoke all on function public.monetizacion_play_recuperar_contexto(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.monetizacion_play_recuperar_contexto(uuid,uuid) to authenticated;

-- El LOGIN futuro solo hereda esta puerta. No recibe acceso directo a tablas,
-- otros esquemas, escrituras comerciales, ni ningún RPC del cliente.
create role cercly_play_worker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema cercly_comercial_privado to cercly_play_worker;

create function cercly_comercial_privado.play_puerta_invocar(p_operacion text,p_args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if jsonb_typeof(p_args) is distinct from 'array' then
    raise exception 'Argumentos de Play inválidos' using errcode='22023';
  end if;
  case p_operacion
    when 'play_recibir_cliente' then
      return cercly_comercial_privado.play_recibir_cliente((p_args->>0)::uuid,(p_args->>1)::uuid,
        (p_args->>2)::uuid,p_args->>3,p_args->>4);
    when 'play_recibir_rtdn' then
      return to_jsonb(cercly_comercial_privado.play_recibir_rtdn(p_args->>0,p_args->>1,p_args->>2,(p_args->>3)::boolean));
    when 'play_reclamar' then
      return cercly_comercial_privado.play_reclamar();
    when 'play_cerrar_trabajo' then
      return to_jsonb(cercly_comercial_privado.play_cerrar_trabajo((p_args->>0)::uuid,(p_args->>1)::uuid,p_args->>2,p_args->>3));
    when 'play_aplicar_observacion' then
      return to_jsonb(cercly_comercial_privado.play_aplicar_observacion((p_args->>0)::uuid,
        (p_args->>1)::uuid,(p_args->>2)::uuid,(p_args->>3)::uuid,p_args->>4,p_args->>5,(p_args->>6)::boolean));
    when 'play_confirmar_consumo' then
      return to_jsonb(cercly_comercial_privado.play_confirmar_consumo((p_args->>0)::uuid,(p_args->>1)::uuid));
    when 'play_registrar_anulacion' then
      return to_jsonb(cercly_comercial_privado.play_registrar_anulacion(p_args->>0));
    else raise exception 'Operación de Play no autorizada' using errcode='42501';
  end case;
end $$;

revoke all on function cercly_comercial_privado.play_puerta_invocar(text,jsonb)
from public,anon,authenticated,service_role;
grant execute on function cercly_comercial_privado.play_puerta_invocar(text,jsonb) to cercly_play_worker;
commit;
