begin;

-- La ficha muestra el último período real, incluso cuando ya no otorga cupos.
create function public.monetizacion_panel_resumen(p_establecimiento uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  resumen jsonb := public.monetizacion_resumen(p_establecimiento);
  periodo jsonb;
  campanas jsonb;
begin
  select jsonb_build_object(
    'plan', d.codigo_plan,
    'vence_ec', d.vence_en at time zone 'America/Guayaquil',
    'estado', case
      when d.periodo @> statement_timestamp() then 'activo'
      when d.revocado_en is not null then c.estado
      when d.vence_en <= statement_timestamp() then 'vencido'
      else 'pendiente'
    end
  ) into periodo
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.compras c on c.id = d.compra_id
  where d.establecimiento_id = p_establecimiento
  order by d.inicia_en desc, d.id desc limit 1;
  select coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) into campanas
  from public.monetizacion_promociones_vigentes(p_establecimiento) p;
  return resumen || jsonb_build_object('ultimo_periodo', periodo, 'campanas', campanas);
end
$$;

revoke all on function public.monetizacion_panel_resumen(uuid)
from public, anon, authenticated, service_role;
grant execute on function public.monetizacion_panel_resumen(uuid) to authenticated;

commit;
