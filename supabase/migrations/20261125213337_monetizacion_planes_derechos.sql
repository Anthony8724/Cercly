begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create extension if not exists btree_gist with schema extensions;
create schema cercly_comercial_privado;
revoke all on schema cercly_comercial_privado from public, anon, authenticated, service_role;

create table cercly_comercial_privado.planes (
  codigo text not null check (codigo ~ '^[a-z][a-z0-9_]{1,31}$'),
  version integer not null check (version > 0),
  nombre text not null,
  importe_centavos integer not null check (importe_centavos > 0),
  moneda text not null check (moneda ~ '^[A-Z]{3}$'),
  dias integer not null check (dias in (8, 30)),
  cupos integer not null check (cupos between 1 and 9),
  carrusel text not null check (carrusel in ('sin_prioridad', 'rotacion', 'prioritario')),
  permite_principal boolean not null,
  estadisticas text not null check (estadisticas in ('basicas', 'por_promocion', 'avanzadas')),
  difusion_interna_prevista boolean not null default true,
  vigente boolean not null default true,
  primary key (codigo, version)
);
create unique index plan_version_vigente on cercly_comercial_privado.planes (codigo) where vigente;

insert into cercly_comercial_privado.planes
  (codigo, version, nombre, importe_centavos, moneda, dias, cupos, carrusel, permite_principal, estadisticas)
values
  ('impulso', 1, 'Impulso', 400, 'USD', 8, 1, 'rotacion', false, 'basicas'),
  ('estandar', 1, 'Estándar', 800, 'USD', 30, 6, 'sin_prioridad', false, 'por_promocion'),
  ('premium', 1, 'Premium', 1500, 'USD', 30, 9, 'prioritario', true, 'avanzadas');

-- Identidades mínimas. Los historiales no bloquean la eliminación de filas
-- orgánicas ni agregan FK que alteren el detector de dependencias de Auth.
create table cercly_comercial_privado.autorizaciones (
  establecimiento_id uuid not null references public.establecimientos(id) on delete cascade,
  usuario_id uuid not null,
  activa boolean not null,
  primary key (establecimiento_id, usuario_id)
);

create table cercly_comercial_privado.intenciones (
  id uuid primary key default gen_random_uuid(),
  establecimiento_id uuid not null,
  comprador_id uuid not null,
  solicitud_id uuid not null,
  codigo_plan text not null,
  version_plan integer not null,
  estado text not null default 'pendiente'
    check (estado in ('pendiente', 'vencida', 'rechazada', 'completada')),
  creada_en timestamptz not null,
  vence_en timestamptz not null check (vence_en > creada_en),
  foreign key (codigo_plan, version_plan) references cercly_comercial_privado.planes,
  unique (comprador_id, solicitud_id)
);
create unique index intencion_pendiente_por_establecimiento
  on cercly_comercial_privado.intenciones (establecimiento_id) where estado = 'pendiente';
create index intenciones_historial on cercly_comercial_privado.intenciones
  (establecimiento_id, comprador_id, creada_en desc, id desc);

create table cercly_comercial_privado.compras (
  id uuid primary key default gen_random_uuid(),
  intencion_id uuid not null references cercly_comercial_privado.intenciones,
  canal text not null check (canal in ('simulado', 'google_play')),
  referencia text not null check (char_length(referencia) between 1 and 512),
  importe_centavos integer not null check (importe_centavos >= 0),
  moneda text not null check (moneda ~ '^[A-Z]{3}$'),
  estado text not null check (estado in
    ('pendiente', 'rechazada', 'incompatible', 'aplicada', 'revocada', 'reembolsada')),
  creada_en timestamptz not null default clock_timestamp(),
  unique (canal, referencia)
);
create index compras_intencion on cercly_comercial_privado.compras (intencion_id);
create unique index una_compra_adjudicada_por_intencion
  on cercly_comercial_privado.compras (intencion_id)
  where estado in ('aplicada', 'revocada', 'reembolsada');

create table cercly_comercial_privado.derechos (
  id uuid primary key default gen_random_uuid(),
  compra_id uuid not null unique references cercly_comercial_privado.compras,
  establecimiento_id uuid not null,
  codigo_plan text not null,
  version_plan integer not null,
  inicia_en timestamptz not null,
  vence_en timestamptz not null check (vence_en > inicia_en),
  revocado_en timestamptz check (revocado_en >= inicia_en),
  periodo tstzrange generated always as
    (tstzrange(inicia_en, least(vence_en, coalesce(revocado_en, vence_en)), '[)')) stored,
  foreign key (codigo_plan, version_plan) references cercly_comercial_privado.planes,
  unique (id, establecimiento_id),
  exclude using gist (establecimiento_id with =, periodo with &&)
);
create index derechos_historial on cercly_comercial_privado.derechos (establecimiento_id, inicia_en desc);

create table cercly_comercial_privado.asignaciones (
  id uuid primary key default gen_random_uuid(),
  derecho_id uuid not null,
  establecimiento_id uuid not null,
  promocion_id uuid not null,
  solicitud_id uuid not null,
  solicitante_id uuid not null,
  principal boolean not null default false,
  estado text not null check (estado in ('reservada', 'rechazada', 'publicada')),
  version_creativa jsonb not null,
  creada_en timestamptz not null default clock_timestamp(),
  publicada_en timestamptz,
  foreign key (derecho_id, establecimiento_id) references cercly_comercial_privado.derechos (id, establecimiento_id),
  check ((estado = 'publicada') = (publicada_en is not null)),
  unique (establecimiento_id, solicitante_id, solicitud_id)
);
create index asignaciones_derecho on cercly_comercial_privado.asignaciones (derecho_id);
create unique index asignacion_por_promocion on cercly_comercial_privado.asignaciones
  (derecho_id, promocion_id) where estado in ('reservada', 'publicada');
create unique index asignacion_principal on cercly_comercial_privado.asignaciones
  (derecho_id) where principal and estado in ('reservada', 'publicada');

create table cercly_comercial_privado.auditoria (
  id bigint generated always as identity primary key,
  establecimiento_id uuid not null,
  entidad_id uuid not null,
  accion text not null,
  actor_id uuid,
  estado text,
  motivo text check (char_length(motivo) <= 200),
  creado_en timestamptz not null default clock_timestamp()
);
create index auditoria_establecimiento on cercly_comercial_privado.auditoria
  (establecimiento_id, creado_en desc);

do $$
declare
  tabla text;
begin
  foreach tabla in array array['planes', 'autorizaciones', 'intenciones', 'compras',
    'derechos', 'asignaciones', 'auditoria']
  loop
    execute format('alter table cercly_comercial_privado.%I enable row level security', tabla);
  end loop;
end
$$;
revoke all on all tables in schema cercly_comercial_privado from public, anon, authenticated, service_role;
revoke all on all sequences in schema cercly_comercial_privado from public, anon, authenticated, service_role;

create function cercly_comercial_privado.proteger_version_plan()
returns trigger language plpgsql set search_path = '' as $$
begin
  if (to_jsonb(new) - 'vigente') is distinct from (to_jsonb(old) - 'vigente') then
    raise exception 'Crea una versión nueva para cambiar los términos del plan' using errcode = '22023';
  end if;
  return new;
end
$$;
revoke all on function cercly_comercial_privado.proteger_version_plan() from public, anon, authenticated, service_role;
create trigger plan_version_inmutable before update on cercly_comercial_privado.planes
  for each row execute function cercly_comercial_privado.proteger_version_plan();
commit;
