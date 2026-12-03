-- Calificaciones por estrellas de establecimientos (Bloque 1).
--
-- Diseño (ver docs/ACTUALIZACION_CALIFICACIONES_BUSQUEDA.md):
-- * Las calificaciones individuales viven en un esquema privado sin acceso
--   directo desde la API. Nadie, ni el propio autor, lee o escribe la tabla
--   por REST: todo pasa por RPC que validan sesión, rango y autorización.
-- * El resumen público (total, suma, promedio) es una tabla precalculada
--   mantenida por trigger con deltas conmutativos bajo bloqueo de fila. Es
--   legible por columnas concretas y nunca escribible por clientes. La
--   distribución por estrellas solo se entrega a quien gestiona el negocio.
-- * Una fila por persona y establecimiento (restricción única + upsert),
--   rango 1..5 entero, propietarios y miembros activos excluidos en servidor,
--   solo establecimientos aprobados, publicables, no retirados ni bloqueados.
-- * La eliminación de cuentas borra en cascada las calificaciones (datos
--   personales) y el trigger corrige el resumen. Las FK nuevas se registran
--   en la lista cerrada de referencias de identidad para no forzar revisión.
-- * La moderación administrativa no cambia estrellas: excluye o restaura una
--   calificación con motivo obligatorio y deja traza sin datos de identidad.
--   Exige administrador con sesión reciente, como ugc_revisar_denuncia. El
--   listado administrativo solo exige administrador, como ugc_denuncias_admin.

begin;

create schema if not exists cercly_calificaciones_privado;
revoke all on schema cercly_calificaciones_privado from public, anon, authenticated, service_role;

create table cercly_calificaciones_privado.calificaciones (
  id uuid primary key default gen_random_uuid(),
  establecimiento_id uuid not null
    references public.establecimientos(id) on delete cascade,
  usuario_id uuid not null
    references auth.users(id) on delete cascade,
  estrellas smallint not null,
  excluida boolean not null default false,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint calificaciones_estrellas_rango check (estrellas between 1 and 5),
  constraint calificaciones_una_por_usuario unique (usuario_id, establecimiento_id)
);
-- La restricción única cubre búsquedas por usuario; este índice cubre el
-- borrado en cascada y los listados administrativos por establecimiento.
create index calificaciones_por_establecimiento
  on cercly_calificaciones_privado.calificaciones (establecimiento_id, creado_en desc);
-- Cuota antiabuso de altas recientes por persona.
create index calificaciones_cuota_usuario
  on cercly_calificaciones_privado.calificaciones (usuario_id, creado_en);

-- Traza de moderación. No guarda usuario_id del autor ni FK a la calificación
-- para que sobreviva a la supresión de la cuenta sin conservar identidad.
create table cercly_calificaciones_privado.moderacion (
  id bigint generated always as identity primary key,
  calificacion_id uuid not null,
  establecimiento_id uuid not null
    references public.establecimientos(id) on delete cascade,
  accion text not null check (accion in ('excluir', 'restaurar')),
  motivo text not null check (char_length(btrim(motivo)) between 10 and 500),
  actor_id uuid references auth.users(id) on delete set null,
  creado_en timestamptz not null default now()
);
create index moderacion_calificaciones_por_establecimiento
  on cercly_calificaciones_privado.moderacion (establecimiento_id, creado_en desc);

alter table cercly_calificaciones_privado.calificaciones enable row level security;
alter table cercly_calificaciones_privado.moderacion enable row level security;
revoke all on cercly_calificaciones_privado.calificaciones from public, anon, authenticated, service_role;
revoke all on cercly_calificaciones_privado.moderacion from public, anon, authenticated, service_role;

-- Resumen público precalculado: una fila por establecimiento con al menos una
-- calificación vigente. Sin fila significa «Sin calificaciones».
create table public.resumen_calificaciones (
  establecimiento_id uuid primary key
    references public.establecimientos(id) on delete cascade,
  total integer not null default 0 check (total >= 0),
  suma integer not null default 0 check (suma >= 0),
  estrellas_1 integer not null default 0 check (estrellas_1 >= 0),
  estrellas_2 integer not null default 0 check (estrellas_2 >= 0),
  estrellas_3 integer not null default 0 check (estrellas_3 >= 0),
  estrellas_4 integer not null default 0 check (estrellas_4 >= 0),
  estrellas_5 integer not null default 0 check (estrellas_5 >= 0),
  promedio numeric(3, 2) generated always as (
    case when total > 0 then round(suma::numeric / total, 2) end
  ) stored,
  actualizado_en timestamptz not null default now(),
  constraint resumen_coherente check (
    total = estrellas_1 + estrellas_2 + estrellas_3 + estrellas_4 + estrellas_5
    and suma = estrellas_1 + 2 * estrellas_2 + 3 * estrellas_3
             + 4 * estrellas_4 + 5 * estrellas_5
  )
);
alter table public.resumen_calificaciones enable row level security;
revoke all on public.resumen_calificaciones from public, anon, authenticated, service_role;
-- Solo columnas agregadas públicas. La distribución queda fuera de la API.
grant select (establecimiento_id, total, promedio, actualizado_en)
  on public.resumen_calificaciones to anon, authenticated;

-- El resumen hereda la visibilidad del catálogo: la subconsulta aplica el
-- RLS del solicitante sobre establecimientos (aprobación, retiro y bloqueos).
create policy resumen_calificaciones_visible on public.resumen_calificaciones
for select to anon, authenticated using (
  exists (
    select 1 from public.establecimientos e
    where e.id = resumen_calificaciones.establecimiento_id
  )
);

-- Mantenimiento del resumen. SECURITY DEFINER porque escribe una tabla sin
-- grants de cliente; solo lo invoca el trigger, no tiene EXECUTE público.
create function cercly_calificaciones_privado.aplicar_delta(
  p_establecimiento_id uuid, p_estrellas smallint, p_signo integer
) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_signo > 0 then
    insert into public.resumen_calificaciones as r (
      establecimiento_id, total, suma,
      estrellas_1, estrellas_2, estrellas_3, estrellas_4, estrellas_5
    ) values (
      p_establecimiento_id, 1, p_estrellas,
      (p_estrellas = 1)::int, (p_estrellas = 2)::int, (p_estrellas = 3)::int,
      (p_estrellas = 4)::int, (p_estrellas = 5)::int
    )
    on conflict (establecimiento_id) do update set
      total = r.total + 1,
      suma = r.suma + excluded.suma,
      estrellas_1 = r.estrellas_1 + excluded.estrellas_1,
      estrellas_2 = r.estrellas_2 + excluded.estrellas_2,
      estrellas_3 = r.estrellas_3 + excluded.estrellas_3,
      estrellas_4 = r.estrellas_4 + excluded.estrellas_4,
      estrellas_5 = r.estrellas_5 + excluded.estrellas_5,
      actualizado_en = now();
  else
    -- Solo UPDATE: durante el borrado en cascada de un establecimiento la
    -- fila del resumen puede no existir ya y no debe recrearse.
    update public.resumen_calificaciones r set
      total = r.total - 1,
      suma = r.suma - p_estrellas,
      estrellas_1 = r.estrellas_1 - (p_estrellas = 1)::int,
      estrellas_2 = r.estrellas_2 - (p_estrellas = 2)::int,
      estrellas_3 = r.estrellas_3 - (p_estrellas = 3)::int,
      estrellas_4 = r.estrellas_4 - (p_estrellas = 4)::int,
      estrellas_5 = r.estrellas_5 - (p_estrellas = 5)::int,
      actualizado_en = now()
    where r.establecimiento_id = p_establecimiento_id;
    delete from public.resumen_calificaciones
    where establecimiento_id = p_establecimiento_id and total = 0;
  end if;
end;
$$;

create function cercly_calificaciones_privado.mantener_resumen()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op in ('UPDATE', 'DELETE') and not old.excluida then
    perform cercly_calificaciones_privado.aplicar_delta(old.establecimiento_id, old.estrellas, -1);
  end if;
  if tg_op in ('INSERT', 'UPDATE') and not new.excluida then
    perform cercly_calificaciones_privado.aplicar_delta(new.establecimiento_id, new.estrellas, 1);
  end if;
  return null;
end;
$$;

create trigger calificaciones_mantener_resumen
after insert or update of estrellas, excluida, establecimiento_id or delete
on cercly_calificaciones_privado.calificaciones
for each row execute function cercly_calificaciones_privado.mantener_resumen();

-- Evita cambios de autoría o de establecimiento por cualquier vía.
create function cercly_calificaciones_privado.proteger_identidad()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.usuario_id <> old.usuario_id
     or new.establecimiento_id <> old.establecimiento_id
     or new.creado_en <> old.creado_en then
    raise exception using errcode = '42501',
      message = 'La autoría y el establecimiento de una calificación no se pueden cambiar.';
  end if;
  return new;
end;
$$;

create trigger calificaciones_proteger_identidad
before update on cercly_calificaciones_privado.calificaciones
for each row execute function cercly_calificaciones_privado.proteger_identidad();

-- Reglas de negocio del establecimiento calificable para la persona actual.
create function cercly_calificaciones_privado.exigir_calificable(
  p_usuario_id uuid, p_establecimiento_id uuid
) returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_propietario uuid;
begin
  select e.propietario_id into v_propietario
  from public.establecimientos e
  where e.id = p_establecimiento_id
    and e.estado = 'aprobado'::public.estado_establecimiento
    and e.publicable
    and not exists (
      select 1 from cercly_ugc_privado.retirados r
      where (r.tipo = 'establecimiento' and r.objetivo_id = e.id)
         or (r.tipo = 'propietario' and e.propietario_id is not null
             and r.responsable_id = e.propietario_id)
    )
    and not exists (
      select 1 from cercly_ugc_privado.bloqueos b
      where b.usuario_id = p_usuario_id and b.bloqueado_id = e.propietario_id
    );

  if not found then
    raise exception using errcode = 'P0002',
      message = 'El establecimiento no está disponible para calificar.';
  end if;

  if v_propietario = p_usuario_id or exists (
    select 1 from public.miembros_establecimiento m
    where m.establecimiento_id = p_establecimiento_id
      and m.usuario_id = p_usuario_id
      and m.activo
  ) then
    raise exception using errcode = '42501',
      message = 'No puedes calificar un establecimiento que administras.';
  end if;
end;
$$;

-- Cuota antiabuso: altas nuevas por persona en 24 horas. Editar o eliminar
-- no consume cuota. Ajustable sin cambiar el cliente.
create function cercly_calificaciones_privado.cuota_altas_diarias()
returns integer language sql immutable set search_path = '' as $$ select 30 $$;

create function public.calificar_establecimiento(
  p_establecimiento_id uuid, p_estrellas integer
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_usuario uuid := cercly_ugc_privado.exigir_sesion();
  v_nueva boolean;
begin
  if p_estrellas is null or p_estrellas < 1 or p_estrellas > 5 then
    raise exception using errcode = '22023',
      message = 'La calificación debe ser un número entero entre 1 y 5.';
  end if;

  perform cercly_calificaciones_privado.exigir_calificable(v_usuario, p_establecimiento_id);

  -- Serializa las altas de la misma persona para que la cuota sea exacta
  -- bajo solicitudes simultáneas.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cercly_calificacion:' || v_usuario::text, 0)
  );

  if not exists (
    select 1 from cercly_calificaciones_privado.calificaciones
    where usuario_id = v_usuario and establecimiento_id = p_establecimiento_id
  ) and (
    select count(*) from cercly_calificaciones_privado.calificaciones
    where usuario_id = v_usuario and creado_en > now() - interval '24 hours'
  ) >= cercly_calificaciones_privado.cuota_altas_diarias() then
    raise exception using errcode = '54000',
      message = 'Has alcanzado el límite diario de nuevas calificaciones. Inténtalo mañana.';
  end if;

  insert into cercly_calificaciones_privado.calificaciones as c
    (establecimiento_id, usuario_id, estrellas)
  values (p_establecimiento_id, v_usuario, p_estrellas)
  on conflict (usuario_id, establecimiento_id) do update
    set estrellas = excluded.estrellas,
        actualizado_en = case when c.estrellas = excluded.estrellas
                              then c.actualizado_en else now() end
  returning (xmax = 0) into v_nueva;

  return jsonb_build_object(
    'estrellas', p_estrellas,
    'nueva', v_nueva,
    'total', coalesce((select total from public.resumen_calificaciones
                       where establecimiento_id = p_establecimiento_id), 0),
    'promedio', (select promedio from public.resumen_calificaciones
                 where establecimiento_id = p_establecimiento_id)
  );
end;
$$;

create function public.eliminar_mi_calificacion(p_establecimiento_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_usuario uuid := cercly_ugc_privado.exigir_sesion();
begin
  delete from cercly_calificaciones_privado.calificaciones
  where usuario_id = v_usuario and establecimiento_id = p_establecimiento_id;
  return found;
end;
$$;

-- Calificación propia. Devuelve null si no existe. Una calificación excluida
-- por moderación se sigue mostrando a su autor para que pueda cambiarla.
create function public.mi_calificacion_establecimiento(p_establecimiento_id uuid)
returns smallint
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_usuario uuid := cercly_ugc_privado.exigir_sesion();
begin
  return (
    select estrellas from cercly_calificaciones_privado.calificaciones
    where usuario_id = v_usuario and establecimiento_id = p_establecimiento_id
  );
end;
$$;

-- Estadísticas para quien gestiona el negocio (propietario, miembro activo o
-- administración). Solo agregados; nunca identidades.
create function public.estadisticas_calificaciones_establecimiento(p_establecimiento_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  r public.resumen_calificaciones;
begin
  perform cercly_ugc_privado.exigir_sesion();
  if not public.puede_gestionar_establecimiento(p_establecimiento_id) then
    raise exception using errcode = '42501',
      message = 'No tienes permiso para consultar estas estadísticas.';
  end if;

  select * into r from public.resumen_calificaciones
  where establecimiento_id = p_establecimiento_id;

  return jsonb_build_object(
    'total', coalesce(r.total, 0),
    'promedio', r.promedio,
    'distribucion', jsonb_build_object(
      '1', coalesce(r.estrellas_1, 0), '2', coalesce(r.estrellas_2, 0),
      '3', coalesce(r.estrellas_3, 0), '4', coalesce(r.estrellas_4, 0),
      '5', coalesce(r.estrellas_5, 0)
    ),
    'ultimos_30_dias', (
      select count(*) from cercly_calificaciones_privado.calificaciones c
      where c.establecimiento_id = p_establecimiento_id
        and not c.excluida and c.actualizado_en > now() - interval '30 days'
    ),
    'actualizado_en', r.actualizado_en
  );
end;
$$;

-- Administración: listado sin identidad con señales de abuso.
create function public.admin_calificaciones_establecimiento(
  p_establecimiento_id uuid, p_limite integer default 50, p_desplazamiento integer default 0
) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform cercly_ugc_privado.exigir_sesion();
  if not public.es_administrador() then
    raise exception using errcode = '42501', message = 'Acción reservada a administración.';
  end if;
  if p_limite < 1 or p_limite > 100 or p_desplazamiento < 0 then
    raise exception using errcode = '22023', message = 'Paginación no válida.';
  end if;

  return coalesce((
    select jsonb_agg(fila order by (fila->>'creado_en') desc)
    from (
      select jsonb_build_object(
        'id', c.id,
        'estrellas', c.estrellas,
        'excluida', c.excluida,
        'creado_en', c.creado_en,
        'actualizado_en', c.actualizado_en,
        -- Señales agregadas, sin revelar quién calificó.
        'cuenta_reciente', u.created_at > c.creado_en - interval '7 days',
        'altas_autor_24h', (
          select count(*) from cercly_calificaciones_privado.calificaciones o
          where o.usuario_id = c.usuario_id
            and o.creado_en between c.creado_en - interval '24 hours' and c.creado_en
        )
      ) as fila
      from cercly_calificaciones_privado.calificaciones c
      join auth.users u on u.id = c.usuario_id
      where c.establecimiento_id = p_establecimiento_id
      order by c.creado_en desc
      limit p_limite offset p_desplazamiento
    ) t
  ), '[]'::jsonb);
end;
$$;

create function public.admin_moderar_calificacion(
  p_calificacion_id uuid, p_accion text, p_motivo text
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := cercly_ugc_privado.exigir_sesion();
  v_establecimiento uuid;
begin
  -- Mismo requisito que ugc_revisar_denuncia: una decisión de moderación exige
  -- administrador con sesión iniciada hace menos de 5 minutos.
  if not public.es_administrador() or not cercly_account_private.sesion_reciente(v_actor) then
    raise exception using errcode = '42501', message = 'Administrador con sesión reciente requerido';
  end if;
  if p_accion not in ('excluir', 'restaurar') then
    raise exception using errcode = '22023', message = 'Acción de moderación no válida.';
  end if;
  if p_motivo is null or char_length(btrim(p_motivo)) not between 10 and 500 then
    raise exception using errcode = '22023',
      message = 'El motivo debe tener entre 10 y 500 caracteres.';
  end if;

  update cercly_calificaciones_privado.calificaciones
  set excluida = (p_accion = 'excluir')
  where id = p_calificacion_id and excluida = (p_accion = 'restaurar')
  returning establecimiento_id into v_establecimiento;

  if not found then
    raise exception using errcode = 'P0002',
      message = 'La calificación no existe o ya tiene ese estado.';
  end if;

  insert into cercly_calificaciones_privado.moderacion
    (calificacion_id, establecimiento_id, accion, motivo, actor_id)
  values (p_calificacion_id, v_establecimiento, p_accion, btrim(p_motivo), v_actor);
end;
$$;

-- Permisos explícitos: solo sesiones autenticadas ejecutan los RPC públicos;
-- los helpers privados no son invocables desde la API.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as firma, n.nspname
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'cercly_calificaciones_privado')
       or (n.nspname = 'public' and p.proname in (
         'calificar_establecimiento', 'eliminar_mi_calificacion',
         'mi_calificacion_establecimiento', 'estadisticas_calificaciones_establecimiento',
         'admin_calificaciones_establecimiento', 'admin_moderar_calificacion'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.firma);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to authenticated', f.firma);
    end if;
  end loop;
end $$;

-- Eliminación de cuentas: las calificaciones son datos personales que se
-- suprimen en cascada; la traza de moderación pierde el actor. Se amplía la
-- lista cerrada de referencias reconocidas con dos filas al final. La
-- definición es IDÉNTICA a la de 20261202230000_registrar_fk_monetizacion_eliminacion.sql
-- (que ya incluye estas dos filas), para que el resultado no dependa del orden
-- en que se apliquen. Toda redefinición futura debe mantener ambas copias iguales.
create or replace function cercly_account_private.es_referencia_identidad_plataforma(p_constraint oid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists (
  select 1 from pg_catalog.pg_constraint c
  join pg_catalog.pg_class t on t.oid=c.conrelid
  join pg_catalog.pg_namespace n on n.oid=t.relnamespace
  join (values
    ('auth','identities','identities_user_id_fkey','user_id','c'),
    ('auth','mfa_factors','mfa_factors_user_id_fkey','user_id','c'),
    ('auth','mfa_recovery_code_sets','mfa_recovery_code_sets_user_id_fkey','user_id','c'),
    ('auth','oauth_authorizations','oauth_authorizations_user_id_fkey','user_id','c'),
    ('auth','oauth_consents','oauth_consents_user_id_fkey','user_id','c'),
    ('auth','one_time_tokens','one_time_tokens_user_id_fkey','user_id','c'),
    ('auth','scim_users','scim_users_user_id_fkey','user_id','n'),
    ('auth','sessions','sessions_user_id_fkey','user_id','c'),
    ('auth','webauthn_challenges','webauthn_challenges_user_id_fkey','user_id','c'),
    ('auth','webauthn_credentials','webauthn_credentials_user_id_fkey','user_id','c'),
    ('cercly_account_private','planes_supresion','planes_supresion_revisor_id_fkey','revisor_id','c'),
    ('cercly_account_private','planes_supresion','planes_supresion_sujeto_id_fkey','sujeto_id','c'),
    ('cercly_account_private','sujetos_qa_supresion','sujetos_qa_supresion_usuario_id_fkey','usuario_id','c'),
    ('cercly_rutas_privado','rutas_limites_usuarios','rutas_limites_usuarios_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','aceptaciones','aceptaciones_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','bloqueos','bloqueos_usuario_id_fkey','usuario_id','c'),
    ('cercly_ugc_privado','bloqueos','bloqueos_bloqueado_id_fkey','bloqueado_id','c'),
    ('cercly_ugc_privado','denuncias','denuncias_denunciante_id_fkey','denunciante_id','n'),
    ('cercly_ugc_privado','denuncias','denuncias_responsable_id_fkey','responsable_id','n'),
    ('cercly_ugc_privado','retirados','retirados_responsable_id_fkey','responsable_id','n'),
    ('cercly_ugc_privado','revisiones','revisiones_revisor_id_fkey','revisor_id','n'),
    ('cercly_difusion_privado','preferencias','preferencias_usuario_fkey','usuario','c'),
    ('cercly_difusion_privado','instalaciones','instalaciones_usuario_fkey','usuario','c'),
    ('cercly_difusion_privado','entregas','entregas_usuario_fkey','usuario','c'),
    ('cercly_comercial_privado','play_usb_piloto','play_usb_piloto_tester_fkey','tester','c'),
    ('cercly_calificaciones_privado','calificaciones','calificaciones_usuario_id_fkey','usuario_id','c'),
    ('cercly_calificaciones_privado','moderacion','moderacion_actor_id_fkey','actor_id','n')
  ) known(schema_name,table_name,constraint_name,column_name,delete_action)
   on n.nspname=known.schema_name and t.relname=known.table_name and c.conname=known.constraint_name
  where c.oid=p_constraint and c.contype='f' and c.convalidated
   and c.confrelid='auth.users'::regclass and c.confdeltype::text=known.delete_action
   and c.conkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.conrelid and a.attname=known.column_name and not a.attisdropped)]
   and c.confkey=array[(select a.attnum::smallint from pg_catalog.pg_attribute a
     where a.attrelid=c.confrelid and a.attname='id' and not a.attisdropped)]
 );
$$;
revoke all on function cercly_account_private.es_referencia_identidad_plataforma(oid)
  from public, anon, authenticated, service_role;

commit;
