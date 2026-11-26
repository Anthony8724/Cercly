begin;
set local lock_timeout = '5s';

-- El estado contable conserva el consumo original. Los cambios de publicación
-- se registran aparte para no devolver un cupo ya consumido.
alter table cercly_comercial_privado.asignaciones
  add column suspendida_en timestamptz,
  add column cancelada_en timestamptz,
  add column revision_pendiente boolean not null default false,
  add column revision_id uuid not null default gen_random_uuid(),
  add column principal_solicitada boolean not null default false;
update cercly_comercial_privado.asignaciones set principal_solicitada = principal where principal;

create index asignaciones_patrocinio_revision
  on cercly_comercial_privado.asignaciones(creada_en, id)
  where cancelada_en is null and (estado = 'reservada' or revision_pendiente);

create index asignaciones_patrocinio_publicable
  on cercly_comercial_privado.asignaciones(establecimiento_id, derecho_id, promocion_id)
  where estado = 'publicada' and suspendida_en is null and cancelada_en is null and not revision_pendiente;

create or replace function cercly_comercial_privado.creativa_elegible(
  p_establecimiento uuid, p_promocion uuid, p_lector uuid, p_instante timestamptz
) returns jsonb language sql stable set search_path = '' as $$
  select to_jsonb(p) || case when o.id is null then '{}'::jsonb
    else jsonb_build_object('version_imagen',jsonb_build_object(
      'objeto',o.id,'version',to_jsonb(o)->>'version','etag',to_jsonb(o)->'metadata'->>'eTag','actualizada_en',to_jsonb(o)->>'updated_at'
    )) end
  from public.promociones p
  join public.establecimientos e on e.id = p.establecimiento_id
  left join storage.objects o on o.bucket_id = 'promociones-imagenes' and o.name = p.imagen_ruta_storage
  where (p.imagen_ruta_storage is null or o.id is not null)
    and p.id = p_promocion and e.id = p_establecimiento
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

-- El editor existente sube primero una versión de ruta diferente, cambia
-- la oferta y luego borra el objeto anterior. Una ruta revisada y aún enlazada
-- debe conservar su contenido hasta que la oferta cambie esa referencia.
create function cercly_comercial_privado.imagen_patrocinada_en_uso(ruta text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.promociones p
    join cercly_comercial_privado.asignaciones a on a.promocion_id = p.id
      and a.establecimiento_id = p.establecimiento_id
    join cercly_comercial_privado.derechos d on d.id = a.derecho_id
    where p.imagen_ruta_storage = ruta and a.version_creativa->>'imagen_ruta_storage' = ruta
      and a.cancelada_en is null and a.estado in ('reservada','publicada')
      and d.periodo @> statement_timestamp()
  );
$$;

create policy patrocinio_imagen_version_update on storage.objects as restrictive
for update to authenticated
using (bucket_id <> 'promociones-imagenes' or not cercly_comercial_privado.imagen_patrocinada_en_uso(name))
with check (bucket_id <> 'promociones-imagenes' or not cercly_comercial_privado.imagen_patrocinada_en_uso(name));

create policy patrocinio_imagen_version_delete on storage.objects as restrictive
for delete to authenticated
using (bucket_id <> 'promociones-imagenes' or not cercly_comercial_privado.imagen_patrocinada_en_uso(name));

create or replace function public.monetizacion_reservar_promocion(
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
    if asignacion.promocion_id <> p_promocion or asignacion.principal_solicitada <> p_principal then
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
    (derecho_id, establecimiento_id, promocion_id, solicitud_id, solicitante_id, principal, principal_solicitada, estado, version_creativa)
  values (derecho, p_establecimiento, p_promocion, p_solicitud, usuario, p_principal, p_principal, 'reservada', creativa)
  returning * into asignacion;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, actor_id, estado)
  values (p_establecimiento, asignacion.id, 'reserva_promocion', usuario, 'reservada');
  return asignacion.id;
end
$$;

create or replace function cercly_comercial_privado.resolver_asignacion(p_asignacion uuid, p_aprobar boolean, p_motivo text)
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
      asignacion.establecimiento_id, asignacion.promocion_id, asignacion.solicitante_id, instante
    ) is distinct from asignacion.version_creativa
  ) then
    raise exception 'La reserva ya no es publicable' using errcode = 'PT409';
  end if;

  resultado := case when p_aprobar then 'publicada' else 'rechazada' end;
  update cercly_comercial_privado.asignaciones
  set estado = resultado, publicada_en = case when p_aprobar then instante end,
    principal = p_aprobar and principal
  where id = p_asignacion;
  insert into cercly_comercial_privado.auditoria (establecimiento_id, entidad_id, accion, actor_id, estado, motivo)
  values (asignacion.establecimiento_id, p_asignacion, 'revision_promocion', auth.uid(), resultado, btrim(p_motivo));
  return resultado;
end
$$;

create function cercly_comercial_privado.patrocinio_visible(
  a cercly_comercial_privado.asignaciones, lector uuid, instante timestamptz
) returns boolean language sql stable set search_path = '' as $$
  select a.estado = 'publicada' and a.cancelada_en is null and a.suspendida_en is null
    and not a.revision_pendiente
    and cercly_comercial_privado.autorizado(a.solicitante_id, a.establecimiento_id)
    and not exists (
      select 1 from cercly_ugc_privado.bloqueos b
      join public.establecimientos e on e.propietario_id = b.bloqueado_id
      where e.id = a.establecimiento_id and b.usuario_id = a.solicitante_id
    )
    and cercly_comercial_privado.creativa_elegible(a.establecimiento_id, a.promocion_id, lector, instante)
      is not distinct from a.version_creativa;
$$;

create function cercly_comercial_privado.patrocinio_estado(
  a cercly_comercial_privado.asignaciones, d cercly_comercial_privado.derechos
) returns text language sql stable set search_path = '' as $$
  select case
    when a.cancelada_en is not null then 'cancelada'
    when a.estado = 'rechazada' then 'rechazada'
    when d.revocado_en is not null then 'revocada'
    when not (d.periodo @> statement_timestamp())
      or (a.version_creativa->>'fecha_fin')::timestamptz <= statement_timestamp() then 'vencida'
    when a.revision_pendiente or a.estado = 'reservada' then 'pendiente'
    when a.suspendida_en is not null then 'suspendida'
    when cercly_comercial_privado.patrocinio_visible(a, null, statement_timestamp()) then 'activa'
    else 'no_elegible'
  end;
$$;

create function public.patrocinio_elegibilidad(p_establecimiento uuid)
returns table (promocion_id uuid, estado text)
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := cercly_ugc_privado.exigir_sesion();
begin
  if not cercly_comercial_privado.autorizado(u, p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode = '42501';
  end if;
  return query
  select p.id, case
    when d.id is null then 'sin_plan'
    when a.id is not null then cercly_comercial_privado.patrocinio_estado(a, d)
    when cercly_comercial_privado.creativa_elegible(p_establecimiento, p.id, u, statement_timestamp()) is null
      then 'no_elegible'
    when (select count(*) from cercly_comercial_privado.asignaciones c
          where c.derecho_id = d.id and c.estado in ('reservada','publicada')) >= plan.cupos
      then 'sin_cupos'
    else 'elegible' end
  from public.promociones p
  left join cercly_comercial_privado.derechos d
    on d.establecimiento_id = p.establecimiento_id and d.periodo @> statement_timestamp()
  left join cercly_comercial_privado.planes plan on (plan.codigo,plan.version) = (d.codigo_plan,d.version_plan)
  left join cercly_comercial_privado.asignaciones a
    on a.derecho_id = d.id and a.promocion_id = p.id and a.estado in ('reservada','publicada')
  where p.establecimiento_id = p_establecimiento;
end
$$;

create function cercly_comercial_privado.patrocinio_ficha(
  a cercly_comercial_privado.asignaciones, d cercly_comercial_privado.derechos
) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id',a.id, 'establecimiento_id',a.establecimiento_id, 'promocion_id',a.promocion_id,
    'negocio',(select e.nombre from public.establecimientos e where e.id = a.establecimiento_id),
    'plan',d.codigo_plan, 'principal',a.principal, 'revision_id',a.revision_id,
    'estado',cercly_comercial_privado.patrocinio_estado(a,d),
    'consumida',a.publicada_en is not null, 'creada_en',a.creada_en,
    'activada_ec',a.publicada_en at time zone 'America/Guayaquil',
    'vence_ec',least(d.vence_en,(a.version_creativa->>'fecha_fin')::timestamptz) at time zone 'America/Guayaquil',
    'titulo',a.version_creativa->>'titulo', 'descripcion',a.version_creativa->>'descripcion',
    'imagen',a.version_creativa->>'imagen_ruta_storage',
    'decision',(select x.motivo from cercly_comercial_privado.auditoria x
      where x.establecimiento_id = a.establecimiento_id and x.entidad_id = a.id
        and x.accion in ('revision_promocion','decision_patrocinio')
        and x.estado in ('rechazada','suspendida','cancelada')
        and x.creado_en >= coalesce((a.version_creativa->>'actualizado_en')::timestamptz, a.creada_en)
      order by x.id desc limit 1)
  );
$$;

create function public.patrocinio_historial(p_establecimiento uuid, p_antes_de timestamptz default null)
returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
declare u uuid := cercly_ugc_privado.exigir_sesion();
begin
  if not cercly_comercial_privado.autorizado(u, p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode = '42501';
  end if;
  return query select cercly_comercial_privado.patrocinio_ficha(a,d)
  from cercly_comercial_privado.asignaciones a
  join cercly_comercial_privado.derechos d on d.id = a.derecho_id
  where a.establecimiento_id = p_establecimiento
    and (p_antes_de is null or a.creada_en < p_antes_de)
  order by a.creada_en desc, a.id desc limit 100;
end
$$;

create function public.patrocinio_accion_propietario(
  p_establecimiento uuid, p_asignacion uuid, p_accion text
) returns void language plpgsql security definer set search_path = '' as $$
declare
  u uuid := cercly_ugc_privado.exigir_sesion();
  a cercly_comercial_privado.asignaciones;
  d cercly_comercial_privado.derechos;
  creativa jsonb;
  instante timestamptz;
begin
  perform cercly_comercial_privado.serializar(p_establecimiento);
  if not cercly_comercial_privado.autorizado(u, p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode = '42501';
  end if;
  select x.* into a from cercly_comercial_privado.asignaciones x
    where x.id = p_asignacion and x.establecimiento_id = p_establecimiento;
  if not found then raise exception 'Campaña no disponible' using errcode = 'PT409'; end if;
  if p_accion = 'cancelar' then
    if a.cancelada_en is not null then return; end if;
    if a.estado = 'rechazada' then raise exception 'Campaña resuelta' using errcode = 'PT409'; end if;
    update cercly_comercial_privado.asignaciones
    set cancelada_en = clock_timestamp(), principal = false, revision_pendiente = false,
      estado = case when estado = 'reservada' then 'rechazada' else estado end
    where id = a.id;
  else
    instante := clock_timestamp();
    select x.* into d from cercly_comercial_privado.derechos x where x.id = a.derecho_id;
    if a.cancelada_en is not null or not (d.periodo @> instante) then
      raise exception 'Campaña fuera del período comercial' using errcode = 'PT409';
    end if;
    if p_accion = 'principal' then
      if not exists (select 1 from cercly_comercial_privado.planes p
          where (p.codigo,p.version) = (d.codigo_plan,d.version_plan) and p.permite_principal)
        or not cercly_comercial_privado.patrocinio_visible(a,u,instante) then
        raise exception 'Principal requiere una promoción Premium activa' using errcode = 'PT409';
      end if;
      if a.principal then return; end if;
      update cercly_comercial_privado.asignaciones set principal = false
        where derecho_id = d.id and principal;
      update cercly_comercial_privado.asignaciones set principal = true where id = a.id;
    elsif p_accion = 'solicitar_revision' then
      perform public.ugc_exigir_normas();
      creativa := cercly_comercial_privado.creativa_elegible(p_establecimiento,a.promocion_id,u,instante);
      if creativa is null or a.estado = 'rechazada'
        or not cercly_comercial_privado.autorizado(a.solicitante_id, p_establecimiento) then
        raise exception 'Promoción no elegible para revisión' using errcode = 'PT409';
      end if;
      if creativa = a.version_creativa and (a.estado = 'reservada' or a.revision_pendiente
        or a.suspendida_en is null) then return; end if;
      -- Una revisión posterior usa la plaza ya consumida por la misma promoción.
      update cercly_comercial_privado.asignaciones set revision_id = gen_random_uuid(),
        version_creativa = creativa, revision_pendiente = (a.estado = 'publicada')
      where id = a.id;
    else
      raise exception 'Acción inválida' using errcode = '22023';
    end if;
  end if;
  insert into cercly_comercial_privado.auditoria (establecimiento_id,entidad_id,accion,actor_id,estado)
  values (p_establecimiento,a.id,'accion_patrocinio',u,p_accion);
end
$$;

create function public.patrocinio_admin_pendientes(p_pendientes boolean default true, p_desde integer default 0)
returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform cercly_ugc_privado.exigir_sesion();
  if not public.es_administrador() then
    raise exception 'Administrador requerido' using errcode = '42501';
  end if;
  return query select cercly_comercial_privado.patrocinio_ficha(a,d)
  from cercly_comercial_privado.asignaciones a
  join cercly_comercial_privado.derechos d on d.id = a.derecho_id
  where (not p_pendientes or (d.periodo @> statement_timestamp() and a.cancelada_en is null
    and (a.estado = 'reservada' or a.revision_pendiente)))
  order by a.creada_en desc,a.id desc limit 30 offset greatest(0,coalesce(p_desde,0));
end
$$;

create function public.patrocinio_admin_decidir(
  p_asignacion uuid, p_revision uuid, p_accion text, p_motivo text
) returns void language plpgsql security definer set search_path = '' as $$
declare
  u uuid := cercly_ugc_privado.exigir_sesion();
  a cercly_comercial_privado.asignaciones;
  d cercly_comercial_privado.derechos;
  estado_nuevo text;
  instante timestamptz;
begin
  if not public.es_administrador() or not cercly_account_private.sesion_reciente(u) then
    raise exception 'Administrador con sesión reciente requerido' using errcode = '42501';
  end if;
  if p_accion is null or p_accion not in ('aprobar','rechazar','suspender','retirar')
    or p_motivo is null or char_length(btrim(p_motivo)) not between 1 and 200 then
    raise exception 'Decisión o motivo inválido' using errcode = '22023';
  end if;
  select x.* into a from cercly_comercial_privado.asignaciones x where x.id = p_asignacion;
  if not found then raise exception 'Campaña no disponible' using errcode = 'PT409'; end if;
  perform cercly_comercial_privado.serializar(a.establecimiento_id);
  select x.* into strict a from cercly_comercial_privado.asignaciones x where x.id = p_asignacion;
  if p_revision is distinct from a.revision_id then
    raise exception 'La versión cambió, vuelve a revisar' using errcode = 'PT409';
  end if;
  if a.cancelada_en is not null or a.estado = 'rechazada' then return; end if;
  instante := clock_timestamp();
  if p_accion in ('aprobar','rechazar') then
    if a.estado = 'reservada' then
      perform cercly_comercial_privado.resolver_asignacion(a.id,p_accion = 'aprobar',p_motivo);
      return;
    end if;
    if not a.revision_pendiente then return; end if;
    if p_accion = 'aprobar' then
      select x.* into d from cercly_comercial_privado.derechos x where x.id = a.derecho_id;
      if not (d.periodo @> instante)
        or not cercly_comercial_privado.autorizado(a.solicitante_id,a.establecimiento_id)
        or cercly_comercial_privado.creativa_elegible(a.establecimiento_id,a.promocion_id,a.solicitante_id,instante)
          is distinct from a.version_creativa then
        raise exception 'La versión ya no es publicable' using errcode = 'PT409';
      end if;
    end if;
    update cercly_comercial_privado.asignaciones set revision_pendiente = false,
      suspendida_en = case when p_accion = 'rechazar' then instante end
    where id = a.id;
    estado_nuevo := case when p_accion = 'aprobar' then 'publicada' else 'rechazada' end;
  elsif p_accion = 'suspender' then
    if a.estado <> 'publicada' or (a.suspendida_en is not null and not a.revision_pendiente) then return; end if;
    update cercly_comercial_privado.asignaciones
    set suspendida_en = instante, revision_pendiente = false where id = a.id;
    estado_nuevo := 'suspendida';
  else
    update cercly_comercial_privado.asignaciones set cancelada_en = instante,
      revision_pendiente = false, principal = false,
      estado = case when estado = 'reservada' then 'rechazada' else estado end
    where id = a.id;
    estado_nuevo := 'cancelada';
  end if;
  insert into cercly_comercial_privado.auditoria (establecimiento_id,entidad_id,accion,actor_id,estado,motivo)
  values (a.establecimiento_id,a.id,'decision_patrocinio',u,estado_nuevo,btrim(p_motivo));
end
$$;

-- Cerrar el patrocinio al eliminar la oferta impide reutilizar un UUID
-- orgánico para revivir la asignación original.
create function cercly_comercial_privado.cerrar_patrocinio_borrado()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform cercly_comercial_privado.serializar(old.establecimiento_id);
  with cerradas as (
    update cercly_comercial_privado.asignaciones a
    set cancelada_en = clock_timestamp(), principal = false, revision_pendiente = false,
      estado = case when a.estado = 'reservada' then 'rechazada' else a.estado end
    where a.establecimiento_id = old.establecimiento_id and a.promocion_id = old.id
      and a.cancelada_en is null and a.estado in ('reservada','publicada')
    returning a.id, a.establecimiento_id
  )
  insert into cercly_comercial_privado.auditoria(establecimiento_id,entidad_id,accion,actor_id,estado)
  select c.establecimiento_id,c.id,'eliminar_promocion_organica',auth.uid(),'cancelada' from cerradas c;
  return old;
end
$$;

create trigger cerrar_patrocinio_al_borrar
after delete on public.promociones for each row
execute function cercly_comercial_privado.cerrar_patrocinio_borrado();

create or replace function public.monetizacion_promociones_vigentes(p_establecimiento uuid)
returns table (promocion_id uuid, principal boolean, carrusel text, vence_en timestamptz)
language sql stable security definer set search_path = '' as $$
  select a.promocion_id, a.principal, p.carrusel,
    least(d.vence_en,(a.version_creativa->>'fecha_fin')::timestamptz)
  from cercly_comercial_privado.derechos d
  join cercly_comercial_privado.planes p on (p.codigo,p.version) = (d.codigo_plan,d.version_plan)
  join cercly_comercial_privado.asignaciones a on a.derecho_id = d.id
  where d.establecimiento_id = p_establecimiento and d.periodo @> statement_timestamp()
    and cercly_comercial_privado.patrocinio_visible(a,auth.uid(),statement_timestamp())
  order by a.publicada_en,a.id;
$$;

create or replace function public.monetizacion_resumen(p_establecimiento uuid)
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
           count(*) filter (where cercly_comercial_privado.patrocinio_visible(a,null,statement_timestamp())) as publicadas_vigentes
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


create function cercly_comercial_privado.patrocinio_rango(
  indice bigint, grupo bigint, ventana bigint, premium boolean, limite integer
) returns bigint language sql immutable strict set search_path = '' as $$
  select case
    when limite = 1 then
      2 * turno + case when premium = (ventana % 3 <> 2) then 1 else 2 end
    when limite = 2 then
      2 * turno + case when premium then 1 else 2 end
    when premium then turno + turno / 2 + 1
    else 3 * (turno + 1) end
  from (select (indice + grupo - ventana % grupo) % grupo as turno) x;
$$;

-- La rotación es reproducible dentro de cada ventana. Cambiar la ventana
-- avanza una posición por grupo, sin acumular datos de audiencia.
create function public.patrocinio_catalogo(
  p_superficie text, p_latitud double precision default null, p_longitud double precision default null,
  p_radio_metros double precision default null, p_ciudad text default null, p_provincia text default null,
  p_categoria uuid default null, p_busqueda text default null, p_limite integer default 8,
  p_subcategoria uuid default null
) returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  ahora timestamptz := statement_timestamp();
  punto extensions.geography;
  ventana bigint := floor(extract(epoch from ahora) / 300);
begin
  if p_superficie is null or p_superficie not in ('inicio','promociones')
    or p_limite is null or p_limite not between 1 and 20
    or (p_latitud is null) <> (p_longitud is null)
    or (p_latitud is not null and not (p_latitud between -90 and 90 and p_longitud between -180 and 180))
    or (p_radio_metros is not null and (p_latitud is null or not (p_radio_metros > 0 and p_radio_metros <= 100000)))
    or char_length(coalesce(p_busqueda,'')) > 120 then
    raise exception 'Filtros de patrocinio inválidos' using errcode = '22023';
  end if;
  if p_latitud is not null then
    punto := extensions.st_setsrid(extensions.st_makepoint(p_longitud,p_latitud),4326)::extensions.geography;
  end if;

  return query
  with elegibles as (
    select a.id, e.id as negocio, p.id as promo, a.principal, plan.carrusel,
      a.publicada_en, e.nombre as nombre_negocio, c.nombre as categoria, e.categoria_id,
      e.latitud, e.longitud, p.titulo, p.descripcion, p.imagen_ruta_storage,
      p.radio_alerta_metros, p.fecha_inicio, p.fecha_fin,
      least(d.vence_en,p.fecha_fin) as vence_en,
      case when punto is not null then extensions.st_distance(e.ubicacion,punto) end as distancia
    from public.establecimientos e
    join public.categorias c on c.id = e.categoria_id
    join cercly_comercial_privado.asignaciones a on a.establecimiento_id = e.id
    join cercly_comercial_privado.derechos d on d.id = a.derecho_id and d.periodo @> ahora
    join cercly_comercial_privado.planes plan on (plan.codigo,plan.version) = (d.codigo_plan,d.version_plan)
    join public.promociones p on p.id = a.promocion_id and p.establecimiento_id = e.id
    where e.estado = 'aprobado' and e.publicable
      and (p_categoria is null or e.categoria_id = p_categoria)
      and (p_subcategoria is null or exists (
        select 1 from public.establecimiento_categorias ec
        where ec.establecimiento_id = e.id and ec.subcategoria_id = p_subcategoria
      ))
      and (p_ciudad is null or lower(e.ciudad) = lower(p_ciudad))
      and (p_provincia is null or lower(e.provincia) = lower(p_provincia))
      and (p_radio_metros is null or extensions.st_dwithin(e.ubicacion,punto,p_radio_metros))
      and (p_superficie = 'promociones' or plan.carrusel in ('rotacion','prioritario'))
      and (nullif(btrim(p_busqueda),'') is null
        or strpos(lower(concat_ws(' ',p.titulo,p.descripcion,e.nombre,c.nombre)),lower(btrim(p_busqueda))) > 0)
      and a.estado = 'publicada' and a.suspendida_en is null and a.cancelada_en is null and not a.revision_pendiente
      and cercly_comercial_privado.patrocinio_visible(a,auth.uid(),ahora)
  ), por_negocio as (
    select x.*, row_number() over (partition by x.negocio order by x.principal desc,x.publicada_en,x.id) as ficha
    from elegibles x
  ), grupos as (
    select x.*, row_number() over (partition by x.carrusel order by x.negocio) - 1 as turno,
      count(*) over (partition by x.carrusel) as grupo
    from por_negocio x where p_superficie = 'inicio' and x.ficha = 1
  ), orden as (
    select x.id, cercly_comercial_privado.patrocinio_rango(
      x.turno,x.grupo,ventana,x.carrusel = 'prioritario',p_limite) as orden
    from grupos x
    union all
    select x.id, row_number() over (order by x.distancia nulls last,x.vence_en,x.id)
    from elegibles x where p_superficie = 'promociones'
  )
  select jsonb_build_object(
    'asignacion_id',x.id,'id',x.promo,'titulo',x.titulo,'descripcion',x.descripcion,
    'imagen_ruta_storage',x.imagen_ruta_storage,'radio_alerta_metros',x.radio_alerta_metros,
    'fecha_inicio',x.fecha_inicio,'fecha_fin',x.fecha_fin,'vence_patrocinio',x.vence_en,
    'distancia_metros',x.distancia,'activa',true,
    'establecimientos',jsonb_build_object('id',x.negocio,'nombre',x.nombre_negocio,
      'categoria_id',x.categoria_id,'latitud',x.latitud,'longitud',x.longitud,
      'categorias',jsonb_build_object('nombre',x.categoria))
  )
  from orden o join elegibles x on x.id = o.id
  order by o.orden
  limit case when p_superficie = 'inicio' then least(p_limite,8) else p_limite end;
end
$$;

create function public.patrocinio_publico_vigente(p_asignacion uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from cercly_comercial_privado.asignaciones a
    join cercly_comercial_privado.derechos d on d.id = a.derecho_id
    where a.id = p_asignacion and d.periodo @> statement_timestamp()
      and cercly_comercial_privado.patrocinio_visible(a,auth.uid(),statement_timestamp())
  );
$$;

revoke all on all functions in schema cercly_comercial_privado from public, anon, authenticated, service_role;
grant execute on function cercly_comercial_privado.imagen_patrocinada_en_uso(text) to authenticated;
revoke all on function public.patrocinio_elegibilidad(uuid), public.patrocinio_historial(uuid,timestamptz),
  public.patrocinio_accion_propietario(uuid,uuid,text), public.patrocinio_admin_pendientes(boolean,integer),
  public.patrocinio_admin_decidir(uuid,uuid,text,text), public.patrocinio_publico_vigente(uuid),
  public.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid)
from public, anon, authenticated, service_role;
grant execute on function public.patrocinio_elegibilidad(uuid), public.patrocinio_historial(uuid,timestamptz),
  public.patrocinio_accion_propietario(uuid,uuid,text), public.patrocinio_admin_pendientes(boolean,integer),
  public.patrocinio_admin_decidir(uuid,uuid,text,text) to authenticated;
grant execute on function public.patrocinio_publico_vigente(uuid),
  public.patrocinio_catalogo(text,double precision,double precision,double precision,text,text,uuid,text,integer,uuid)
to anon, authenticated;

commit;
