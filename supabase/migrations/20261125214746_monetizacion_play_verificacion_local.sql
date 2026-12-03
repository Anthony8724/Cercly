-- Adaptador local y sintético. Los puertos de proveedor no se exponen.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create table cercly_comercial_privado.play_productos (
  codigo_plan text not null,
  version_plan integer not null,
  producto text not null unique,
  primary key (codigo_plan, version_plan),
  foreign key (codigo_plan, version_plan) references cercly_comercial_privado.planes
);
insert into cercly_comercial_privado.play_productos values
  ('impulso', 1, 'cercly_impulso_8d'),
  ('estandar', 1, 'cercly_estandar_30d'),
  ('premium', 1, 'cercly_premium_30d');

create table cercly_comercial_privado.play_cuentas (
  comprador_id uuid primary key,
  cuenta uuid not null unique default gen_random_uuid()
);
create table cercly_comercial_privado.play_intenciones (
  intencion_id uuid primary key references cercly_comercial_privado.intenciones,
  cuenta uuid not null references cercly_comercial_privado.play_cuentas(cuenta),
  contexto uuid not null unique default gen_random_uuid(),
  producto text not null references cercly_comercial_privado.play_productos(producto)
);

-- Huella canónica. Una anulación verificada puede preceder al primer registro de la compra.
create table cercly_comercial_privado.play_recibos (
  huella text primary key check (huella ~ '^[a-f0-9]{64}$'),
  intencion_id uuid references cercly_comercial_privado.play_intenciones,
  estado text not null check (estado in
    ('pendiente', 'rechazada', 'incompatible', 'cancelada', 'aplicada', 'revocada', 'reembolsada')),
  consumida_en timestamptz,
  actualizado_en timestamptz not null default clock_timestamp(),
  check (intencion_id is not null or estado = 'reembolsada')
);
create index play_recibos_intencion on cercly_comercial_privado.play_recibos (intencion_id);

create table cercly_comercial_privado.play_trabajos (
  id uuid primary key default gen_random_uuid(),
  tipo text not null check (tipo in ('cliente', 'rtdn', 'consumo')),
  huella text not null check (huella ~ '^[a-f0-9]{64}$'),
  sobre text check (char_length(sobre) between 40 and 4096),
  intencion_id uuid references cercly_comercial_privado.play_intenciones,
  sesion_id uuid,
  evento_id text check (char_length(evento_id) between 1 and 160),
  esperar_anulacion boolean not null default false,
  estado text not null default 'en_cola' check (estado in ('en_cola', 'espera_sesion', 'finalizado', 'revision')),
  resultado text,
  siguiente_en timestamptz not null default clock_timestamp(),
  lease uuid,
  lease_hasta timestamptz,
  fallos integer not null default 0 check (fallos >= 0),
  check ((tipo = 'rtdn') = (evento_id is not null)),
  check ((tipo = 'cliente') = (sesion_id is not null)),
  check (tipo = 'rtdn' or intencion_id is not null),
  check ((lease is null) = (lease_hasta is null)),
  check ((estado = 'finalizado') = (sobre is null))
);
create unique index play_trabajo_cliente on cercly_comercial_privado.play_trabajos (intencion_id, huella)
  where tipo = 'cliente';
create unique index play_trabajo_rtdn on cercly_comercial_privado.play_trabajos (evento_id) where tipo = 'rtdn';
create unique index play_trabajo_consumo on cercly_comercial_privado.play_trabajos (huella) where tipo = 'consumo';
create index play_anulaciones_por_confirmar on cercly_comercial_privado.play_trabajos (huella)
  where tipo = 'rtdn' and esperar_anulacion and estado in ('en_cola','revision');
create index play_trabajos_listos on cercly_comercial_privado.play_trabajos (siguiente_en, id) where estado = 'en_cola';

alter table cercly_comercial_privado.play_productos enable row level security;
alter table cercly_comercial_privado.play_cuentas enable row level security;
alter table cercly_comercial_privado.play_intenciones enable row level security;
alter table cercly_comercial_privado.play_recibos enable row level security;
alter table cercly_comercial_privado.play_trabajos enable row level security;

create function public.monetizacion_play_productos()
returns table (plan text, version integer, producto text, compra_habilitada boolean)
language sql stable security definer set search_path = '' as $$
  select m.codigo_plan,m.version_plan,m.producto,false
  from cercly_comercial_privado.play_productos m
  join cercly_comercial_privado.planes p on (p.codigo,p.version) = (m.codigo_plan,m.version_plan)
  where p.vigente
  order by p.importe_centavos;
$$;

create function public.monetizacion_play_preparar(p_establecimiento uuid, p_plan text, p_solicitud uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  comprador uuid := cercly_ugc_privado.exigir_sesion();
  identificador uuid;
  cuenta_opaca uuid;
  enlace cercly_comercial_privado.play_intenciones;
  intencion cercly_comercial_privado.intenciones;
begin
  identificador := public.monetizacion_crear_intencion(p_establecimiento, p_plan, p_solicitud);
  select i.* into strict intencion from cercly_comercial_privado.intenciones i where i.id = identificador;
  insert into cercly_comercial_privado.play_cuentas(comprador_id) values (comprador) on conflict do nothing;
  select c.cuenta into strict cuenta_opaca from cercly_comercial_privado.play_cuentas c where c.comprador_id = comprador;
  insert into cercly_comercial_privado.play_intenciones (intencion_id, cuenta, producto)
  select identificador, cuenta_opaca, p.producto
  from cercly_comercial_privado.play_productos p
  where (p.codigo_plan, p.version_plan) = (intencion.codigo_plan, intencion.version_plan)
  on conflict do nothing;
  select e.* into enlace from cercly_comercial_privado.play_intenciones e where e.intencion_id = identificador;
  if not found then
    raise exception 'La versión del plan no tiene producto Play' using errcode = 'PT409';
  end if;
  return jsonb_build_object(
    'intencion_id', identificador, 'establecimiento_id', p_establecimiento, 'plan', p_plan,
    'version', intencion.version_plan, 'producto', enlace.producto, 'cuenta_opaca', enlace.cuenta,
    'contexto_opaco', enlace.contexto, 'vence_en', intencion.vence_en,
    'vence_ec', intencion.vence_en at time zone 'America/Guayaquil',
    'estado', case when intencion.estado = 'pendiente' and intencion.vence_en <= statement_timestamp()
      then 'vencida' else intencion.estado end);
end
$$;

create function cercly_comercial_privado.play_sesion_vigente(p_usuario uuid, p_sesion uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from auth.sessions s where s.id = p_sesion and s.user_id = p_usuario);
$$;

create function cercly_comercial_privado.play_recibir_cliente(
  p_intencion uuid, p_usuario uuid, p_sesion uuid, p_huella text, p_sobre text
) returns jsonb language plpgsql set search_path = '' as $$
declare
  intencion cercly_comercial_privado.intenciones;
  trabajo cercly_comercial_privado.play_trabajos;
begin
  select i.* into intencion from cercly_comercial_privado.intenciones i
  join cercly_comercial_privado.play_intenciones e on e.intencion_id = i.id
  where i.id = p_intencion and i.comprador_id = p_usuario;
  if not found or not cercly_comercial_privado.play_sesion_vigente(p_usuario, p_sesion)
    or not cercly_comercial_privado.autorizado(p_usuario, intencion.establecimiento_id) then
    return jsonb_build_object('estado', 'sin_autorizacion');
  end if;

  perform pg_advisory_xact_lock(hashtextextended('cercly.play.ingreso:' || p_intencion::text, 0));
  select t.* into trabajo from cercly_comercial_privado.play_trabajos t
  where t.tipo = 'cliente' and t.intencion_id = p_intencion and t.huella = p_huella
  for update;
  if found then
    if trabajo.estado in ('en_cola','espera_sesion') and trabajo.sesion_id <> p_sesion then
      update cercly_comercial_privado.play_trabajos
      set sesion_id = p_sesion, sobre = p_sobre, estado = 'en_cola', resultado = null,
          lease = null, lease_hasta = null, fallos = 0, siguiente_en = clock_timestamp()
      where id = trabajo.id returning * into trabajo;
    end if;
  else
    if (select count(*) from cercly_comercial_privado.play_trabajos t
        where t.tipo = 'cliente' and t.intencion_id = p_intencion) >= 8 then
      return jsonb_build_object('estado', 'limite_intencion');
    end if;
    insert into cercly_comercial_privado.play_trabajos(tipo,intencion_id,sesion_id,huella,sobre)
    values ('cliente',p_intencion,p_sesion,p_huella,p_sobre) returning * into trabajo;
  end if;
  return jsonb_build_object('estado', trabajo.estado, 'solicitud_id', trabajo.id);
end
$$;

create function cercly_comercial_privado.play_recibir_rtdn(
  p_evento text, p_huella text, p_sobre text, p_esperar_anulacion boolean
) returns text language plpgsql set search_path = '' as $$
begin
  perform cercly_comercial_privado.play_bloquear_huella(p_huella);
  insert into cercly_comercial_privado.play_trabajos(tipo,evento_id,huella,sobre,esperar_anulacion)
  values ('rtdn',p_evento,p_huella,p_sobre,p_esperar_anulacion) on conflict do nothing;
  return case when found then 'encolada' else 'duplicada' end;
end
$$;

create function cercly_comercial_privado.play_reclamar()
returns jsonb language sql set search_path = '' as $$
  with candidato as (
    select t.id from cercly_comercial_privado.play_trabajos t
    where t.estado = 'en_cola' and t.siguiente_en <= clock_timestamp()
      and (t.lease is null or t.lease_hasta <= clock_timestamp())
    order by t.siguiente_en,t.id limit 1 for update skip locked
  ), reclamado as (
    update cercly_comercial_privado.play_trabajos t
    set lease = gen_random_uuid(), lease_hasta = clock_timestamp() + interval '1 minute'
    from candidato c where t.id = c.id
    returning t.id,t.tipo,t.huella,t.sobre,t.lease,t.esperar_anulacion,t.intencion_id
  )
  select to_jsonb(r) from reclamado r;
$$;

-- Cada respuesta se aplica exclusivamente al lease que la originó.
create function cercly_comercial_privado.play_cerrar_trabajo(
  p_trabajo uuid, p_lease uuid, p_resultado text, p_siguiente text
) returns text language plpgsql set search_path = '' as $$
begin
  update cercly_comercial_privado.play_trabajos
  set estado = case when p_siguiente = 'error_temporal' and fallos >= 7 then 'revision'
        when p_siguiente in ('error_temporal','reconsultar') then 'en_cola' else p_siguiente end,
      resultado = p_resultado, lease = null, lease_hasta = null,
      sobre = case when p_siguiente = 'finalizado' then null else sobre end,
      fallos = case when p_siguiente = 'error_temporal' then fallos + 1 else 0 end,
      siguiente_en = clock_timestamp() + case when p_siguiente = 'error_temporal'
        then make_interval(secs => least(600, 5 * (1 << least(fallos,7))))
        else interval '30 seconds' end
  where id = p_trabajo and estado = 'en_cola' and lease = p_lease and lease_hasta > clock_timestamp();
  return case when found then p_resultado else 'lease_perdido' end;
end
$$;

create function cercly_comercial_privado.play_bloquear_huella(p_huella text)
returns void language sql set search_path = '' as $$
  select pg_advisory_xact_lock(hashtextextended('cercly.play:' || p_huella, 0));
$$;

create function cercly_comercial_privado.play_registrar_anulacion(p_huella text)
returns text language plpgsql set search_path = '' as $$
declare
  recibo cercly_comercial_privado.play_recibos;
begin
  perform cercly_comercial_privado.play_bloquear_huella(p_huella);
  select r.* into recibo from cercly_comercial_privado.play_recibos r where r.huella = p_huella;
  if recibo.estado in ('aplicada','revocada','pendiente') then
    perform cercly_comercial_privado.revertir_compra('google_play',p_huella,'reembolsada','Anulación verificada por Play');
  end if;
  insert into cercly_comercial_privado.play_recibos as r(huella,estado)
  values (p_huella,'reembolsada')
  on conflict (huella) do update set estado = excluded.estado, actualizado_en = clock_timestamp()
  where r.estado <> excluded.estado;
  return 'reembolsada';
end
$$;

create function cercly_comercial_privado.play_aplicar_observacion(
  p_trabajo uuid, p_lease uuid, p_cuenta uuid, p_contexto uuid, p_producto text,
  p_estado text, p_consumida boolean
) returns text language plpgsql set search_path = '' as $$
declare
  trabajo cercly_comercial_privado.play_trabajos;
  enlace cercly_comercial_privado.play_intenciones;
  intencion cercly_comercial_privado.intenciones;
  plan cercly_comercial_privado.planes;
  recibo cercly_comercial_privado.play_recibos;
  resultado text;
  siguiente text := 'finalizado';
begin
  select t.* into trabajo from cercly_comercial_privado.play_trabajos t
  where t.id = p_trabajo and t.lease = p_lease and t.lease_hasta > clock_timestamp() for update;
  if not found then return 'lease_perdido'; end if;
  perform cercly_comercial_privado.play_bloquear_huella(trabajo.huella);
  if trabajo.lease_hasta <= clock_timestamp() then return 'lease_perdido'; end if;

  select e.* into enlace from cercly_comercial_privado.play_intenciones e
  where e.contexto = p_contexto and e.cuenta = p_cuenta and e.producto = p_producto;
  if not found or (trabajo.intencion_id is not null and trabajo.intencion_id <> enlace.intencion_id) then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'compra_no_coincide','finalizado');
  end if;

  select i.* into strict intencion from cercly_comercial_privado.intenciones i where i.id = enlace.intencion_id;
  perform cercly_comercial_privado.serializar(intencion.establecimiento_id);
  if trabajo.lease_hasta <= clock_timestamp() then return 'lease_perdido'; end if;
  if trabajo.tipo = 'cliente' and not cercly_comercial_privado.play_sesion_vigente(
    intencion.comprador_id,trabajo.sesion_id
  ) then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'sesion_cambio','espera_sesion');
  end if;
  select r.* into recibo from cercly_comercial_privado.play_recibos r where r.huella = trabajo.huella;
  if recibo.intencion_id is not null and recibo.intencion_id <> enlace.intencion_id then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'compra_no_coincide','finalizado');
  end if;
  if recibo.estado in ('incompatible','cancelada','revocada','reembolsada','rechazada') then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,recibo.estado,'finalizado');
  end if;

  if p_estado <> 'cancelada' and exists (
    select 1 from cercly_comercial_privado.play_trabajos t
    where t.tipo = 'rtdn' and t.huella = trabajo.huella and t.esperar_anulacion
      and t.estado in ('en_cola','revision')
  ) then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'anulacion_por_confirmar','error_temporal');
  end if;

  select p.* into strict plan from cercly_comercial_privado.planes p
  where (p.codigo,p.version) = (intencion.codigo_plan,intencion.version_plan);
  if p_estado = 'cancelada' and recibo.estado = 'aplicada' then
    resultado := cercly_comercial_privado.revertir_compra(
      'google_play',trabajo.huella,'revocada','Cancelación verificada por Play');
  elsif trabajo.tipo = 'consumo' then
    if recibo.estado <> 'aplicada' or recibo.estado is null then
      return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'sin_compra_aplicada','revision');
    end if;
    if p_estado <> 'aprobada' then
      return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'estado_consumo_incierto','error_temporal');
    end if;
    return case when p_consumida then 'consumo_confirmado' else 'consumir' end;
  elsif p_estado = 'rechazada' and recibo.estado = 'aplicada' then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'estado_compra_incierto','error_temporal');
  elsif p_consumida and recibo.estado is distinct from 'aplicada' and p_estado = 'aprobada' then
    resultado := 'incompatible';
    insert into cercly_comercial_privado.auditoria(establecimiento_id,entidad_id,accion,estado,motivo)
    values (intencion.establecimiento_id,intencion.id,'play_compra',resultado,'consumida_sin_adjudicacion');
  else
    resultado := cercly_comercial_privado.registrar_resultado_compra(
      enlace.intencion_id,'google_play',trabajo.huella,
      case when p_estado = 'cancelada' then 'rechazada' else p_estado end,plan.importe_centavos,plan.moneda);
    if resultado = 'rechazada' and p_estado = 'cancelada' then resultado := 'cancelada'; end if;
  end if;

  if resultado = 'duplicada' then
    return cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,'compra_no_coincide','finalizado');
  end if;
  insert into cercly_comercial_privado.play_recibos as r(huella,intencion_id,estado)
  values (trabajo.huella,enlace.intencion_id,resultado)
  on conflict (huella) do update set estado = excluded.estado, actualizado_en = clock_timestamp()
  where r.estado <> excluded.estado;
  if resultado = 'aplicada' then
    insert into cercly_comercial_privado.play_trabajos(tipo,intencion_id,huella,sobre)
    values ('consumo',enlace.intencion_id,trabajo.huella,trabajo.sobre) on conflict do nothing;
  elsif resultado = 'pendiente' then
    siguiente := 'reconsultar';
  end if;
  if cercly_comercial_privado.play_cerrar_trabajo(p_trabajo,p_lease,resultado,siguiente) = 'lease_perdido' then
    -- Revierte también cualquier adjudicación si el lease expiró durante la transición.
    raise exception 'Plazo de procesamiento agotado' using errcode = 'PT409';
  end if;
  return resultado;
end
$$;

create function cercly_comercial_privado.play_confirmar_consumo(p_trabajo uuid, p_lease uuid)
returns text language plpgsql set search_path = '' as $$
declare
  trabajo cercly_comercial_privado.play_trabajos;
  recibo cercly_comercial_privado.play_recibos;
  resultado text;
begin
  select t.* into trabajo from cercly_comercial_privado.play_trabajos t
  where t.id = p_trabajo and t.tipo = 'consumo' and t.lease = p_lease and t.lease_hasta > clock_timestamp() for update;
  if not found then return 'lease_perdido'; end if;
  perform cercly_comercial_privado.play_bloquear_huella(trabajo.huella);
  if trabajo.lease_hasta <= clock_timestamp() then return 'lease_perdido'; end if;
  select r.* into strict recibo from cercly_comercial_privado.play_recibos r where r.huella = trabajo.huella;
  if recibo.estado = 'aplicada' then
    update cercly_comercial_privado.play_recibos set consumida_en = clock_timestamp()
    where huella = trabajo.huella and consumida_en is null;
    if found then
      insert into cercly_comercial_privado.auditoria(establecimiento_id,entidad_id,accion,estado)
      select i.establecimiento_id,i.id,'play_consumo','consumida'
      from cercly_comercial_privado.intenciones i where i.id = trabajo.intencion_id;
    end if;
  end if;
  resultado := cercly_comercial_privado.play_cerrar_trabajo(
    p_trabajo,p_lease,case when recibo.estado = 'aplicada' then 'consumida' else recibo.estado end,'finalizado');
  if resultado = 'lease_perdido' then
    raise exception 'Plazo de procesamiento agotado' using errcode = 'PT409';
  end if;
  return resultado;
end
$$;

create function public.monetizacion_play_estado(p_intencion uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  usuario uuid := cercly_ugc_privado.exigir_sesion();
  intencion cercly_comercial_privado.intenciones;
begin
  select i.* into intencion from cercly_comercial_privado.intenciones i
  join cercly_comercial_privado.play_intenciones p on p.intencion_id = i.id
  where i.id = p_intencion and i.comprador_id = usuario;
  if not found or not cercly_comercial_privado.autorizado(usuario,intencion.establecimiento_id) then
    raise exception 'Sin autorización para esta intención' using errcode = '42501';
  end if;
  return jsonb_build_object('intencion_id',intencion.id,'establecimiento_id',intencion.establecimiento_id,
    'estado',case when intencion.estado = 'pendiente' and intencion.vence_en <= statement_timestamp()
      then 'vencida' else intencion.estado end,
    'compras',coalesce((
      select jsonb_agg(jsonb_build_object('estado',r.estado,'consumida',r.consumida_en is not null)
                       order by r.actualizado_en desc,r.huella)
      from cercly_comercial_privado.play_recibos r where r.intencion_id = p_intencion
    ), '[]'::jsonb),
    'verificaciones',coalesce((
      select jsonb_agg(jsonb_build_object('solicitud_id',t.id,'estado',t.estado,'resultado',t.resultado)
                       order by t.siguiente_en desc,t.id)
      from cercly_comercial_privado.play_trabajos t where t.tipo = 'cliente' and t.intencion_id = p_intencion
    ), '[]'::jsonb));
end
$$;

revoke all on all tables in schema cercly_comercial_privado from public, anon, authenticated, service_role;
revoke all on all functions in schema cercly_comercial_privado from public, anon, authenticated, service_role;
revoke all on function public.monetizacion_play_productos(),
  public.monetizacion_play_preparar(uuid,text,uuid), public.monetizacion_play_estado(uuid)
from public, anon, authenticated, service_role;
grant execute on function public.monetizacion_play_productos(),
  public.monetizacion_play_preparar(uuid,text,uuid), public.monetizacion_play_estado(uuid)
to authenticated;
commit;
