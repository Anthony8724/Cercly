begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create function cercly_comercial_privado.serializar(p_establecimiento uuid)
returns void language sql set search_path = '' as $$
  select pg_advisory_xact_lock(hashtextextended('cercly.comercial:' || p_establecimiento::text, 0));
$$;

create function cercly_comercial_privado.vinculo_comercial(p_usuario uuid, p_establecimiento uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.establecimientos e
    join public.usuarios u on u.id = p_usuario
    where e.id = p_establecimiento
      and (e.propietario_id = u.id or exists (
        select 1 from public.miembros_establecimiento m
        where m.establecimiento_id = e.id and m.usuario_id = u.id and m.activo
      ))
  );
$$;

create function cercly_comercial_privado.autorizado(p_usuario uuid, p_establecimiento uuid)
returns boolean language sql stable set search_path = '' as $$
  select cercly_comercial_privado.vinculo_comercial(p_usuario, p_establecimiento)
    and exists (
      select 1 from cercly_comercial_privado.autorizaciones a
      where a.establecimiento_id = p_establecimiento and a.usuario_id = p_usuario and a.activa
    );
$$;

create function cercly_comercial_privado.fijar_autorizacion(
  p_usuario uuid, p_establecimiento uuid, p_activa boolean
) returns void language plpgsql set search_path = '' as $$
begin
  perform cercly_comercial_privado.serializar(p_establecimiento);
  if p_activa and not cercly_comercial_privado.vinculo_comercial(p_usuario, p_establecimiento) then
    raise exception 'Se requiere vínculo vigente con el establecimiento' using errcode = '42501';
  end if;
  insert into cercly_comercial_privado.autorizaciones as a (establecimiento_id, usuario_id, activa)
  values (p_establecimiento, p_usuario, p_activa)
  on conflict (establecimiento_id, usuario_id) do update set activa = excluded.activa
  where a.activa is distinct from excluded.activa;
  if found then
    insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado)
    values (p_establecimiento, p_usuario, 'autorizacion', case when p_activa then 'activa' else 'retirada' end);
  end if;
end
$$;

-- Los operadores pueden ver originales retirados en su UI de moderación.
-- La elegibilidad comercial comprueba las retiradas incluso para esos operadores.
create function cercly_comercial_privado.creativa_elegible(
  p_establecimiento uuid, p_promocion uuid, p_lector uuid, p_instante timestamptz
) returns jsonb language sql stable set search_path = '' as $$
  select to_jsonb(p)
  from public.promociones p
  join public.establecimientos e on e.id = p.establecimiento_id
  where p.id = p_promocion and e.id = p_establecimiento
    and p.activa and p_instante >= p.fecha_inicio and p_instante < p.fecha_fin
    and e.estado = 'aprobado' and e.publicable
    and not exists (
      select 1 from cercly_ugc_privado.retirados r
      where (r.tipo = 'promocion' and r.objetivo_id = p.id)
         or (r.tipo = 'establecimiento' and r.objetivo_id = e.id)
         or (r.tipo = 'propietario' and r.responsable_id = e.propietario_id)
    )
    and not exists (
      select 1 from cercly_ugc_privado.bloqueos b
      where b.usuario_id = p_lector and b.bloqueado_id = e.propietario_id
    );
$$;

create function public.monetizacion_planes()
returns table (
  codigo text, version integer, nombre text, importe_centavos integer, moneda text,
  dias integer, cupos integer, carrusel text, permite_principal boolean,
  estadisticas text, difusion_interna_prevista boolean
) language sql stable security definer set search_path = '' as $$
  select p.codigo, p.version, p.nombre, p.importe_centavos, p.moneda, p.dias, p.cupos,
         p.carrusel, p.permite_principal, p.estadisticas, p.difusion_interna_prevista
  from cercly_comercial_privado.planes p
  where p.vigente
  order by p.importe_centavos;
$$;

create function public.monetizacion_crear_intencion(
  p_establecimiento uuid, p_plan text, p_solicitud uuid
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  comprador uuid := cercly_ugc_privado.exigir_sesion();
  instante timestamptz;
  version_plan integer;
  intencion cercly_comercial_privado.intenciones;
begin
  if p_establecimiento is null or p_plan is null or p_solicitud is null then
    raise exception 'La intención requiere establecimiento, plan y solicitud' using errcode = '22023';
  end if;
  perform cercly_comercial_privado.serializar(p_establecimiento);
  if not cercly_comercial_privado.autorizado(comprador, p_establecimiento) then
    raise exception 'Sin autorización comercial para este establecimiento' using errcode = '42501';
  end if;
  select i.* into intencion from cercly_comercial_privado.intenciones i
  where i.comprador_id = comprador and i.solicitud_id = p_solicitud;
  if not found then
    instante := clock_timestamp();
    select p.version into version_plan from cercly_comercial_privado.planes p
    where p.codigo = p_plan and p.vigente;
    if version_plan is null then
      raise exception 'Plan indisponible' using errcode = '22023';
    end if;
    if exists (
      select 1 from cercly_comercial_privado.derechos d
      where d.establecimiento_id = p_establecimiento and d.periodo @> instante
    ) then
      raise exception 'El establecimiento ya tiene un plan activo' using errcode = 'PT409';
    end if;
    with vencidas as (
      update cercly_comercial_privado.intenciones i set estado = 'vencida'
      where i.establecimiento_id = p_establecimiento and i.estado = 'pendiente' and i.vence_en <= instante
      returning i.id
    )
    insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado)
    select p_establecimiento, v.id, 'intencion', 'vencida' from vencidas v;
    if exists (
      select 1 from cercly_comercial_privado.intenciones i
      where i.establecimiento_id = p_establecimiento and i.estado = 'pendiente'
    ) then
      raise exception 'Ya existe una intención pendiente' using errcode = 'PT409';
    end if;
    insert into cercly_comercial_privado.intenciones
      (establecimiento_id, comprador_id, solicitud_id, codigo_plan, version_plan, creada_en, vence_en)
    values (p_establecimiento, comprador, p_solicitud, p_plan, version_plan, instante, instante + interval '30 minutes')
    on conflict (comprador_id, solicitud_id) do nothing returning * into intencion;
    if found then
      insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, actor_id, estado)
      values (p_establecimiento, intencion.id, 'intencion', comprador, 'pendiente');
    else
      select i.* into strict intencion from cercly_comercial_privado.intenciones i
      where i.comprador_id = comprador and i.solicitud_id = p_solicitud;
    end if;
  end if;
  if intencion.establecimiento_id <> p_establecimiento or intencion.codigo_plan <> p_plan then
    raise exception 'La solicitud ya se usó con otros datos' using errcode = 'PT409';
  end if;
  return intencion.id;
end
$$;

-- Entrada privada para un orquestador confiable que ya verificó el pago.
-- En esta etapa se invoca únicamente en la base sintética. Sin RPC de simulación.
create function cercly_comercial_privado.registrar_resultado_compra(
  p_intencion uuid, p_canal text, p_referencia text, p_resultado text,
  p_importe_centavos integer, p_moneda text
) returns text language plpgsql set search_path = '' as $$
declare
  intencion cercly_comercial_privado.intenciones;
  plan cercly_comercial_privado.planes;
  compra cercly_comercial_privado.compras;
  instante timestamptz;
  resultado text;
  nueva boolean;
  motivo text;
begin
  if p_resultado is null or p_resultado not in ('pendiente', 'aprobada', 'rechazada')
    or p_referencia is null or btrim(p_referencia) <> p_referencia or p_referencia ~ '[[:cntrl:]]' then
    raise exception 'Resultado o referencia de compra inválidos' using errcode = '22023';
  end if;
  select i.* into strict intencion from cercly_comercial_privado.intenciones i where i.id = p_intencion;
  perform cercly_comercial_privado.serializar(intencion.establecimiento_id);
  select i.* into strict intencion from cercly_comercial_privado.intenciones i where i.id = p_intencion;
  select p.* into strict plan from cercly_comercial_privado.planes p
  where p.codigo = intencion.codigo_plan and p.version = intencion.version_plan;

  insert into cercly_comercial_privado.compras
    (intencion_id, canal, referencia, importe_centavos, moneda, estado)
  values (p_intencion, p_canal, p_referencia, p_importe_centavos, p_moneda, 'pendiente')
  on conflict (canal, referencia) do nothing returning * into compra;
  nueva := found;
  if not nueva then
    select c.* into strict compra from cercly_comercial_privado.compras c
    where c.canal = p_canal and c.referencia = p_referencia;
    if compra.intencion_id <> p_intencion then
      return 'duplicada';
    end if;
    if compra.importe_centavos <> p_importe_centavos or compra.moneda <> p_moneda then
      return 'incompatible';
    end if;
    if compra.estado <> 'pendiente' or p_resultado = 'pendiente' then
      return compra.estado;
    end if;
  end if;

  instante := clock_timestamp();
  if intencion.estado <> 'pendiente' or instante >= intencion.vence_en
    or not cercly_comercial_privado.autorizado(intencion.comprador_id, intencion.establecimiento_id)
    or exists (
      select 1 from cercly_comercial_privado.derechos d
      where d.establecimiento_id = intencion.establecimiento_id and d.periodo @> instante
    )
  then
    resultado := 'incompatible';
    motivo := 'intencion_no_adjudicable';
  elsif compra.importe_centavos <> plan.importe_centavos or compra.moneda <> plan.moneda then
    resultado := 'incompatible';
    motivo := 'importe_o_moneda';
  elsif exists (
    select 1 from cercly_comercial_privado.compras c
    where c.intencion_id = p_intencion and c.id <> compra.id and c.estado = 'pendiente'
  ) then
    resultado := 'incompatible';
    motivo := 'otro_pago_pendiente';
  elsif p_resultado = 'aprobada' then
    resultado := 'aplicada';
  else
    resultado := p_resultado;
  end if;

  update cercly_comercial_privado.compras set estado = resultado where id = compra.id;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado, motivo)
  values (intencion.establecimiento_id, compra.id, 'compra', resultado, motivo);

  if resultado = 'aplicada' then
    update cercly_comercial_privado.intenciones set estado = 'completada' where id = p_intencion;
    insert into cercly_comercial_privado.derechos
      (compra_id, establecimiento_id, codigo_plan, version_plan, inicia_en, vence_en)
    values (compra.id, intencion.establecimiento_id, plan.codigo, plan.version,
      instante, instante + make_interval(hours => plan.dias * 24));
  elsif resultado = 'rechazada' then
    update cercly_comercial_privado.intenciones set estado = 'rechazada' where id = p_intencion;
  elsif intencion.estado = 'pendiente' and instante >= intencion.vence_en then
    update cercly_comercial_privado.intenciones set estado = 'vencida' where id = p_intencion;
    insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado)
    values (intencion.establecimiento_id, intencion.id, 'intencion', 'vencida');
  end if;
  return resultado;
end
$$;

create function cercly_comercial_privado.revertir_compra(
  p_canal text, p_referencia text, p_resultado text, p_motivo text
) returns text language plpgsql set search_path = '' as $$
declare
  compra cercly_comercial_privado.compras;
  establecimiento uuid;
begin
  if p_resultado is null or p_resultado not in ('revocada', 'reembolsada')
    or p_motivo is null or char_length(btrim(p_motivo)) not between 1 and 200 then
    raise exception 'Resultado o motivo de reversión inválido' using errcode = '22023';
  end if;
  select i.establecimiento_id into strict establecimiento
  from cercly_comercial_privado.compras c
  join cercly_comercial_privado.intenciones i on i.id = c.intencion_id
  where c.canal = p_canal and c.referencia = p_referencia;
  perform cercly_comercial_privado.serializar(establecimiento);
  select c.* into strict compra from cercly_comercial_privado.compras c
  where c.canal = p_canal and c.referencia = p_referencia;
  if compra.estado in (p_resultado, 'reembolsada') then
    return compra.estado;
  end if;
  if compra.estado not in ('pendiente', 'aplicada', 'revocada') then
    return compra.estado;
  end if;

  update cercly_comercial_privado.compras set estado = p_resultado where id = compra.id;
  if compra.estado = 'pendiente' then
    update cercly_comercial_privado.intenciones set estado = 'rechazada'
    where id = compra.intencion_id and estado = 'pendiente';
  end if;
  update cercly_comercial_privado.derechos set revocado_en = clock_timestamp()
  where compra_id = compra.id and revocado_en is null;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado, motivo)
  values (establecimiento, compra.id, 'reversion_compra', p_resultado, btrim(p_motivo));
  return p_resultado;
end
$$;

create function public.monetizacion_reservar_promocion(
  p_establecimiento uuid, p_promocion uuid, p_solicitud uuid, p_principal boolean default false
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  usuario uuid := cercly_ugc_privado.exigir_sesion();
  instante timestamptz;
  asignacion cercly_comercial_privado.asignaciones;
  derecho uuid;
  cupos_plan integer;
  permite_principal boolean;
  creativa jsonb;
begin
  if p_establecimiento is null or p_promocion is null or p_solicitud is null or p_principal is null then
    raise exception 'La reserva requiere datos completos' using errcode = '22023';
  end if;
  perform cercly_comercial_privado.serializar(p_establecimiento);
  if not cercly_comercial_privado.autorizado(usuario, p_establecimiento) then
    raise exception 'Sin autorización comercial para este establecimiento' using errcode = '42501';
  end if;
  select a.* into asignacion from cercly_comercial_privado.asignaciones a
  where a.establecimiento_id = p_establecimiento and a.solicitante_id = usuario and a.solicitud_id = p_solicitud;
  if found then
    if asignacion.promocion_id <> p_promocion or asignacion.principal <> p_principal then
      raise exception 'La solicitud ya se usó con otros datos' using errcode = 'PT409';
    end if;
    return asignacion.id;
  end if;

  perform public.ugc_exigir_normas();
  instante := clock_timestamp();
  select d.id, p.cupos, p.permite_principal into derecho, cupos_plan, permite_principal
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.planes p on (p.codigo, p.version) = (d.codigo_plan, d.version_plan)
  where d.establecimiento_id = p_establecimiento and d.periodo @> instante;
  if derecho is null then
    raise exception 'El establecimiento no tiene un plan activo' using errcode = 'PT409';
  end if;
  if p_principal and not permite_principal then
    raise exception 'El plan no permite una promoción principal' using errcode = 'PT409';
  end if;
  if (select count(*) from cercly_comercial_privado.asignaciones a
      where a.derecho_id = derecho and a.estado in ('reservada', 'publicada')) >= cupos_plan then
    raise exception 'Cupos agotados' using errcode = 'PT409';
  end if;
  if exists (
    select 1 from cercly_comercial_privado.asignaciones a
    where a.derecho_id = derecho and a.promocion_id = p_promocion and a.estado in ('reservada', 'publicada')
  ) then
    raise exception 'La promoción ya usa un cupo de este plan' using errcode = 'PT409';
  end if;
  if p_principal and exists (
    select 1 from cercly_comercial_privado.asignaciones a
    where a.derecho_id = derecho and a.principal and a.estado in ('reservada', 'publicada')
  ) then
    raise exception 'El plan ya tiene una promoción principal' using errcode = 'PT409';
  end if;
  creativa := cercly_comercial_privado.creativa_elegible(p_establecimiento, p_promocion, usuario, instante);
  if creativa is null then
    raise exception 'Promoción no elegible para este establecimiento' using errcode = 'PT409';
  end if;

  insert into cercly_comercial_privado.asignaciones
    (derecho_id, establecimiento_id, promocion_id, solicitud_id, solicitante_id, principal, estado, version_creativa)
  values (derecho, p_establecimiento, p_promocion, p_solicitud, usuario, p_principal, 'reservada', creativa)
  returning * into asignacion;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, actor_id, estado)
  values (p_establecimiento, asignacion.id, 'reserva_promocion', usuario, 'reservada');
  return asignacion.id;
end
$$;

create function cercly_comercial_privado.resolver_asignacion(p_asignacion uuid, p_aprobar boolean, p_motivo text)
returns text language plpgsql set search_path = '' as $$
declare
  asignacion cercly_comercial_privado.asignaciones;
  instante timestamptz;
  resultado text;
begin
  if p_aprobar is null or p_motivo is null or char_length(btrim(p_motivo)) not between 1 and 200 then
    raise exception 'La revisión requiere una decisión y un motivo' using errcode = '22023';
  end if;
  select a.* into strict asignacion from cercly_comercial_privado.asignaciones a where a.id = p_asignacion;
  perform cercly_comercial_privado.serializar(asignacion.establecimiento_id);
  select a.* into strict asignacion from cercly_comercial_privado.asignaciones a where a.id = p_asignacion;
  if asignacion.estado <> 'reservada' then
    return asignacion.estado;
  end if;

  instante := clock_timestamp();
  if p_aprobar and (
    not cercly_comercial_privado.autorizado(asignacion.solicitante_id, asignacion.establecimiento_id)
    or not exists (
      select 1 from cercly_comercial_privado.derechos d
      where d.id = asignacion.derecho_id and d.periodo @> instante
    )
    or cercly_comercial_privado.creativa_elegible(
      asignacion.establecimiento_id, asignacion.promocion_id, null, instante
    ) is distinct from asignacion.version_creativa
  ) then
    raise exception 'La reserva ya no es publicable' using errcode = 'PT409';
  end if;

  resultado := case when p_aprobar then 'publicada' else 'rechazada' end;
  update cercly_comercial_privado.asignaciones
  set estado = resultado, publicada_en = case when p_aprobar then instante end
  where id = p_asignacion;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, estado, motivo)
  values (asignacion.establecimiento_id, p_asignacion, 'revision_promocion', resultado, btrim(p_motivo));
  return resultado;
end
$$;

-- Proyección de elegibilidad, todavía sin conexión al catálogo Flutter o al carrusel.
create function public.monetizacion_promociones_vigentes(p_establecimiento uuid)
returns table (promocion_id uuid, principal boolean, carrusel text, vence_en timestamptz)
language sql stable security definer set search_path = '' as $$
  select a.promocion_id, a.principal, p.carrusel, d.vence_en
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.planes p on (p.codigo, p.version) = (d.codigo_plan, d.version_plan)
  join cercly_comercial_privado.asignaciones a on a.derecho_id = d.id
  where d.establecimiento_id = p_establecimiento and d.periodo @> statement_timestamp()
    and a.estado = 'publicada'
    and cercly_comercial_privado.creativa_elegible(
      d.establecimiento_id, a.promocion_id, auth.uid(), statement_timestamp()
    ) = a.version_creativa
  order by a.publicada_en, a.id;
$$;

-- Resumen de inventario, no mide impresiones ni comparte referencias de pago.
create function public.monetizacion_resumen(p_establecimiento uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  usuario uuid := cercly_ugc_privado.exigir_sesion();
  derecho jsonb;
  historial jsonb;
begin
  if not cercly_comercial_privado.autorizado(usuario, p_establecimiento) then
    raise exception 'Sin autorización comercial para este establecimiento' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'id', d.id, 'plan', p.codigo, 'version', p.version, 'inicia_en', d.inicia_en, 'vence_en', d.vence_en,
    'inicia_ec', d.inicia_en at time zone 'America/Guayaquil',
    'vence_ec', d.vence_en at time zone 'America/Guayaquil', 'zona_horaria', 'America/Guayaquil',
    'cupos', p.cupos, 'reservados', conteos.reservados, 'consumidos', conteos.consumidos,
    'disponibles', p.cupos - conteos.reservados - conteos.consumidos, 'estadisticas', p.estadisticas,
    'publicadas_vigentes', conteos.publicadas_vigentes
  ) into derecho
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.planes p on (p.codigo, p.version) = (d.codigo_plan, d.version_plan)
  cross join lateral (
    select count(*) filter (where a.estado = 'reservada') as reservados,
           count(*) filter (where a.estado = 'publicada') as consumidos,
           count(*) filter (where a.estado = 'publicada'
             and cercly_comercial_privado.creativa_elegible(
               d.establecimiento_id, a.promocion_id, null, statement_timestamp()
             ) = a.version_creativa) as publicadas_vigentes
    from cercly_comercial_privado.asignaciones a where a.derecho_id = d.id
  ) conteos
  where d.establecimiento_id = p_establecimiento and d.periodo @> statement_timestamp();

  select coalesce(jsonb_agg(to_jsonb(h) order by h.creada_en desc, h.id desc), '[]'::jsonb) into historial
  from (
    select i.id, i.codigo_plan as plan, i.version_plan as version, i.creada_en,
      i.creada_en at time zone 'America/Guayaquil' as creada_ec, i.vence_en,
      case when i.estado = 'pendiente' and i.vence_en <= statement_timestamp() then 'vencida'
        else i.estado end as estado,
      coalesce((
        select jsonb_agg(jsonb_build_object('estado', c.estado, 'canal', c.canal,
          'importe_centavos', c.importe_centavos, 'moneda', c.moneda, 'creada_en', c.creada_en)
          order by c.creada_en desc, c.id desc)
        from cercly_comercial_privado.compras c where c.intencion_id = i.id
      ), '[]'::jsonb) as compras
    from cercly_comercial_privado.intenciones i
    where i.establecimiento_id = p_establecimiento and i.comprador_id = usuario
    order by i.creada_en desc, i.id desc limit 50
  ) h;
  return jsonb_build_object('derecho_activo', derecho, 'historial_propio', historial);
end
$$;

revoke all on all functions in schema cercly_comercial_privado from public, anon, authenticated, service_role;
revoke all on function public.monetizacion_planes(), public.monetizacion_crear_intencion(uuid,text,uuid),
  public.monetizacion_reservar_promocion(uuid,uuid,uuid,boolean), public.monetizacion_resumen(uuid),
  public.monetizacion_promociones_vigentes(uuid) from public, anon, authenticated, service_role;
grant execute on function public.monetizacion_planes(), public.monetizacion_crear_intencion(uuid,text,uuid),
  public.monetizacion_reservar_promocion(uuid,uuid,uuid,boolean), public.monetizacion_resumen(uuid) to authenticated;
grant execute on function public.monetizacion_promociones_vigentes(uuid) to anon, authenticated;
commit;
