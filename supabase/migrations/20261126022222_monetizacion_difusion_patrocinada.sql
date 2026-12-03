begin;
set local lock_timeout = '5s';

create schema cercly_difusion_privado;
revoke all on schema cercly_difusion_privado from public, anon, authenticated, service_role;

create table cercly_difusion_privado.configuracion (
  unica boolean primary key default true check (unica),
  transporte text not null default 'apagado' check (transporte in ('apagado','simulado','fcm')),
  limite_diario integer not null default 1 check (limite_diario between 1 and 5),
  limite_semanal integer not null default 2 check (limite_semanal between 1 and 10),
  descanso_inicia time not null default '20:00',
  descanso_termina time not null default '08:00',
  alcance integer not null default 500 check (alcance between 1 and 5000),
  check (descanso_inicia <> descanso_termina)
);
insert into cercly_difusion_privado.configuracion default values;

create table cercly_difusion_privado.preferencias (
  usuario uuid primary key references auth.users(id) on delete cascade,
  ciudad text not null,
  provincia text not null,
  categorias uuid[] not null,
  etiquetas text[] not null,
  habilitada boolean not null,
  consentimiento_en timestamptz
);
create index difusion_audiencia_ciudad on cercly_difusion_privado.preferencias(provincia,ciudad,usuario)
  where habilitada and consentimiento_en is not null;

create table cercly_difusion_privado.instalaciones (
  id uuid primary key,
  fid text unique,
  usuario uuid not null references auth.users(id) on delete cascade,
  sesion uuid not null,
  generacion timestamptz not null,
  autorizada boolean not null,
  actualizada_en timestamptz not null default clock_timestamp(),
  check (not autorizada or fid is not null)
);
create index difusion_instalaciones_usuario on cercly_difusion_privado.instalaciones(usuario,actualizada_en desc,id)
  where autorizada;
create index difusion_instalaciones_sesion on cercly_difusion_privado.instalaciones(sesion);

create table cercly_difusion_privado.campanas (
  id uuid primary key default gen_random_uuid(),
  asignacion uuid not null unique references cercly_comercial_privado.asignaciones(id),
  establecimiento uuid not null,
  derecho uuid not null,
  revision uuid not null,
  propietario uuid not null,
  solicitud uuid not null,
  programada_en timestamptz not null,
  vence_en timestamptz not null,
  provincia text not null,
  ciudad text not null,
  categoria uuid not null,
  etiqueta text check (etiqueta in ('ofertas','novedades')),
  ampliada boolean not null,
  estado text not null default 'pendiente'
    check (estado in ('pendiente','programada','procesando','completada','sin_audiencia','rechazada','suspendida','cancelada','vencida')),
  transporte text not null check (transporte in ('simulado','fcm')),
  motivo text check (char_length(motivo) <= 200),
  creada_en timestamptz not null default clock_timestamp(),
  aceptadas integer not null default 0,
  abiertas integer not null default 0,
  fallidas integer not null default 0,
  inciertas integer not null default 0,
  check (programada_en < vence_en),
  foreign key (derecho,establecimiento) references cercly_comercial_privado.derechos(id,establecimiento_id),
  unique (establecimiento,propietario,solicitud)
);
create index difusion_programadas on cercly_difusion_privado.campanas(programada_en,id) where estado = 'programada';
create index difusion_campanas_negocio on cercly_difusion_privado.campanas(establecimiento,creada_en desc);

create table cercly_difusion_privado.entregas (
  id uuid primary key default gen_random_uuid(),
  campana uuid not null references cercly_difusion_privado.campanas(id),
  usuario uuid not null references auth.users(id) on delete cascade,
  instalacion uuid,
  sesion uuid,
  registro_en timestamptz,
  estado text not null default 'pendiente'
    check (estado in ('pendiente','arrendada','procesando','aceptada','fallida','cancelada','incierta')),
  disponible_en timestamptz not null default clock_timestamp(),
  arriendo uuid,
  arriendo_hasta timestamptz,
  frecuencia_en timestamptz,
  intentos integer not null default 0,
  resuelta_en timestamptz,
  abierta_en timestamptz,
  unique (campana,usuario)
);
create index difusion_cola on cercly_difusion_privado.entregas(disponible_en,id) where estado = 'pendiente';
create index difusion_frecuencia on cercly_difusion_privado.entregas(usuario,frecuencia_en desc) where frecuencia_en is not null;
create index difusion_arriendos on cercly_difusion_privado.entregas(arriendo_hasta) where estado in ('arrendada','procesando');
create index difusion_cierre on cercly_difusion_privado.entregas(campana) where estado in ('pendiente','arrendada','procesando');

create table cercly_difusion_privado.intentos (
  entrega uuid references cercly_difusion_privado.entregas(id) on delete cascade,
  numero integer,
  iniciado_en timestamptz not null,
  terminado_en timestamptz,
  resultado text check (resultado in ('aceptada','transitoria','no_registrada','fallida','incierta')),
  primary key (entrega,numero)
);

do $$
declare t text;
begin
  foreach t in array array['configuracion','preferencias','instalaciones','campanas','entregas','intentos'] loop
    execute format('alter table cercly_difusion_privado.%I enable row level security',t);
    execute format('revoke all on cercly_difusion_privado.%I from public, anon, authenticated, service_role',t);
  end loop;
end $$;

create function cercly_difusion_privado.sesion(p_usuario uuid,p_sesion uuid)
returns timestamptz language sql stable set search_path = '' as $$
  select s.created_at from auth.sessions s join auth.users u on u.id=s.user_id
  where s.id=p_sesion and s.user_id=p_usuario and not coalesce(u.is_anonymous,false)
    and (s.not_after is null or s.not_after > statement_timestamp())
    and (u.banned_until is null or u.banned_until <= statement_timestamp());
$$;

create function cercly_difusion_privado.exigir_sesion() returns uuid
language plpgsql stable set search_path = '' as $$
declare u uuid := cercly_ugc_privado.exigir_sesion();
begin
  if cercly_difusion_privado.sesion(u,(auth.jwt()->>'session_id')::uuid) is null then
    raise exception 'Sesión comercial no vigente' using errcode='28000';
  end if;
  return u;
end $$;

create function public.difusion_mis_preferencias() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion();
begin
  return coalesce((select to_jsonb(p)-'usuario' from cercly_difusion_privado.preferencias p where p.usuario=u),
    '{"habilitada":false,"consentimiento_en":null,"categorias":[],"etiquetas":[]}'::jsonb);
end $$;

create function public.difusion_configurar(p_ciudad text,p_provincia text,p_categorias uuid[],
  p_etiquetas text[],p_habilitada boolean,p_consentimiento boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion();
begin
  if p_habilitada is null or p_consentimiento is null
    or (p_habilitada and not p_consentimiento)
    or (p_consentimiento and (coalesce(char_length(btrim(p_ciudad)),0) not between 1 and 100
      or coalesce(char_length(btrim(p_provincia)),0) not between 1 and 100))
    or coalesce(cardinality(p_categorias),0)>30 or coalesce(cardinality(p_etiquetas),0)>2
    or exists(select 1 from unnest(p_categorias) c(id) where not exists(select 1 from public.categorias k where k.id=c.id))
    or not coalesce(p_etiquetas,'{}') <@ array['ofertas','novedades']::text[] then
    raise exception 'Preferencias comerciales inválidas' using errcode='22023';
  end if;
  insert into cercly_difusion_privado.preferencias as p
    values (u,case when p_consentimiento then lower(btrim(p_ciudad)) else '' end,
      case when p_consentimiento then lower(btrim(p_provincia)) else '' end,
      case when p_consentimiento then coalesce(p_categorias,'{}') else '{}' end,
      case when p_consentimiento then coalesce(p_etiquetas,'{}') else '{}' end,p_habilitada,
      case when p_consentimiento then clock_timestamp() end)
  on conflict (usuario) do update set ciudad=excluded.ciudad,provincia=excluded.provincia,
    categorias=excluded.categorias,etiquetas=excluded.etiquetas,habilitada=excluded.habilitada,
    consentimiento_en=case when p_consentimiento then coalesce(p.consentimiento_en,excluded.consentimiento_en) end;
  if not p_habilitada then
    update cercly_difusion_privado.instalaciones set autorizada=false,fid=null where usuario=u and autorizada;
  end if;
end $$;

create function public.difusion_registrar_instalacion(p_instalacion uuid,p_fid text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion();
  s uuid := (auth.jwt()->>'session_id')::uuid;
  g timestamptz := cercly_difusion_privado.sesion(u,s);
  modo text;
begin
  select transporte into modo from cercly_difusion_privado.configuracion;
  if modo='apagado' or ((p_fid like 'qa\_%' escape '\') <> (modo='simulado')) then
    raise exception 'Registro comercial deshabilitado para esta instalación' using errcode='42501';
  end if;
  if p_instalacion is null or p_fid is null or p_fid !~ '^[A-Za-z0-9_-]{16,128}$' then
    raise exception 'Instalación comercial inválida' using errcode='22023';
  end if;
  perform 1 from cercly_difusion_privado.preferencias p where p.usuario=u and p.habilitada
    and p.consentimiento_en is not null for update;
  if not found then raise exception 'Consentimiento comercial requerido' using errcode='42501'; end if;
  insert into cercly_difusion_privado.instalaciones as i(id,fid,usuario,sesion,generacion,autorizada)
  values (p_instalacion,p_fid,u,s,g,true)
  on conflict (id) do update set fid=excluded.fid,usuario=u,sesion=s,generacion=g,
    autorizada=true,actualizada_en=clock_timestamp()
    where (i.sesion=s and i.autorizada) or i.generacion < g;
  if not found then raise exception 'La sesión no puede registrar esta instalación' using errcode='42501'; end if;
exception when unique_violation then
  raise exception 'La instalación requiere una nueva vinculación' using errcode='42501';
end $$;

create function public.difusion_retirar_instalacion(p_instalacion uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion();
  s uuid := (auth.jwt()->>'session_id')::uuid;
begin
  -- La marca de baja también bloquea un registro tardío de esa sesión.
  insert into cercly_difusion_privado.instalaciones as i(id,usuario,sesion,generacion,autorizada)
  values (p_instalacion,u,s,cercly_difusion_privado.sesion(u,s),false)
  on conflict (id) do update set autorizada=false,fid=null,actualizada_en=clock_timestamp()
  where i.usuario=u and i.sesion=s;
end $$;

create function cercly_difusion_privado.campana_valida(c cercly_difusion_privado.campanas,t timestamptz)
returns boolean language sql stable set search_path = '' as $$
  select c.vence_en>t and cercly_comercial_privado.autorizado(c.propietario,c.establecimiento) and exists (
    select 1 from cercly_comercial_privado.asignaciones a
    join cercly_comercial_privado.derechos d on d.id=a.derecho_id
    join public.establecimientos e on e.id=a.establecimiento_id
    where a.id=c.asignacion and d.id=c.derecho and a.revision_id=c.revision
      and d.periodo @> t and d.revocado_en is null
      and lower(btrim(e.ciudad))=c.ciudad and lower(btrim(e.provincia))=c.provincia and e.categoria_id=c.categoria
      and (not c.ampliada or (d.codigo_plan='premium' and a.principal))
      and cercly_comercial_privado.patrocinio_visible(a,null,t)
  );
$$;

create function cercly_difusion_privado.auditar(c cercly_difusion_privado.campanas,u uuid)
returns void language sql set search_path = '' as $$
  insert into cercly_comercial_privado.auditoria(establecimiento_id,entidad_id,accion,actor_id,estado,motivo)
    values (c.establecimiento,c.id,'difusion_patrocinada',u,c.estado,c.motivo);
$$;

create function public.difusion_solicitar(p_establecimiento uuid,p_asignacion uuid,p_solicitud uuid,
  p_programada timestamptz,p_etiqueta text default null,p_ampliada boolean default false) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion(); c cercly_difusion_privado.campanas;
  a cercly_comercial_privado.asignaciones; d cercly_comercial_privado.derechos;
  e public.establecimientos; modo text; cupo integer; ahora timestamptz := clock_timestamp();
begin
  if not cercly_comercial_privado.autorizado(u,p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode='42501';
  end if;
  select * into e from public.establecimientos where id=p_establecimiento;
  -- El derecho serializa las solicitudes de un mismo plan.
  select x.* into d from cercly_comercial_privado.derechos x
    join cercly_comercial_privado.asignaciones y on y.derecho_id=x.id
    where y.id=p_asignacion and x.establecimiento_id=p_establecimiento for update of x;
  select * into c from cercly_difusion_privado.campanas
    where establecimiento=p_establecimiento and propietario=u and solicitud=p_solicitud;
  if found then
    if (c.asignacion,c.programada_en,c.etiqueta,c.ampliada) is distinct from
        (p_asignacion,p_programada,p_etiqueta,p_ampliada) then
      raise exception 'Solicitud reutilizada para otra difusión' using errcode='PT409';
    end if;
    return c.id;
  end if;
  if p_solicitud is null or p_programada is null or p_programada<ahora
    or p_ampliada is null or (p_etiqueta is not null and p_etiqueta not in ('ofertas','novedades')) then
    raise exception 'Programación inválida' using errcode='22023';
  end if;
  select transporte into modo from cercly_difusion_privado.configuracion;
  select * into a from cercly_comercial_privado.asignaciones where id=p_asignacion and derecho_id=d.id;
  select p.cupos into cupo from cercly_comercial_privado.planes p
    where (p.codigo,p.version)=(d.codigo_plan,d.version_plan) and p.difusion_interna_prevista;
  if modo='apagado' or cupo is null or a.id is null
    or p_programada >= least(d.vence_en,(a.version_creativa->>'fecha_fin')::timestamptz)
    or (p_etiqueta is not null and (d.codigo_plan='impulso' or p_ampliada))
    or (p_ampliada and (d.codigo_plan<>'premium' or not a.principal))
    or nullif(btrim(e.ciudad),'') is null or nullif(btrim(e.provincia),'') is null
    or exists(select 1 from cercly_difusion_privado.campanas x where x.asignacion=a.id)
    or (select count(*) from cercly_difusion_privado.campanas x where x.derecho=d.id)>=cupo then
    raise exception 'La promoción no tiene difusión disponible' using errcode='PT409';
  end if;
  c := row(gen_random_uuid(),a.id,e.id,d.id,a.revision_id,u,p_solicitud,p_programada,
    least(p_programada+interval '24 hours',d.vence_en,(a.version_creativa->>'fecha_fin')::timestamptz),
    lower(btrim(e.provincia)),lower(btrim(e.ciudad)),e.categoria_id,p_etiqueta,p_ampliada,
    'pendiente',modo,null,ahora,0,0,0,0);
  if not cercly_difusion_privado.campana_valida(c,ahora) then
    raise exception 'La promoción requiere un patrocinio activo y aprobado' using errcode='PT409';
  end if;
  insert into cercly_difusion_privado.campanas select c.*;
  perform cercly_difusion_privado.auditar(c,u);
  return c.id;
end $$;

create function public.difusion_decidir(p_campana uuid,p_accion text,p_motivo text) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion(); c cercly_difusion_privado.campanas;
  estado_nuevo text;
begin
  select * into c from cercly_difusion_privado.campanas where id=p_campana for update;
  if p_accion='cancelar' then
    if c.id is null or not cercly_comercial_privado.autorizado(u,c.establecimiento) then
      raise exception 'Autorización comercial requerida' using errcode='42501';
    end if;
    estado_nuevo := 'cancelada';
  else
    if not public.es_administrador() or not cercly_account_private.sesion_reciente(u) then
      raise exception 'Administrador con sesión reciente requerido' using errcode='42501';
    end if;
    if c.id is null then raise exception 'Campaña no encontrada' using errcode='PT404'; end if;
    if p_accion is null or p_accion not in ('aprobar','rechazar','suspender')
      or coalesce(char_length(btrim(p_motivo)),0) not between 1 and 200 then
      raise exception 'Decisión inválida' using errcode='22023';
    end if;
    estado_nuevo := case p_accion when 'aprobar' then 'programada'
      when 'rechazar' then 'rechazada' else 'suspendida' end;
  end if;
  if c.estado=estado_nuevo then return; end if;
  if not (c.estado='pendiente' or (c.estado='programada' and estado_nuevo in ('cancelada','suspendida'))
      or (c.estado='procesando' and estado_nuevo='suspendida'))
    or (estado_nuevo='programada' and not cercly_difusion_privado.campana_valida(c,clock_timestamp())) then
    raise exception 'La campaña cambió de estado o dejó de ser elegible' using errcode='PT409';
  end if;
  update cercly_difusion_privado.campanas set estado=estado_nuevo,
    motivo=case when estado_nuevo<>'cancelada' then btrim(p_motivo) end where id=c.id returning * into c;
  perform cercly_difusion_privado.auditar(c,u);
end $$;

create function cercly_difusion_privado.ficha(c cercly_difusion_privado.campanas) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id',c.id,'asignacion',c.asignacion,'estado',c.estado,'modo',c.transporte,
    'programada_ec',c.programada_en at time zone 'America/Guayaquil','vence_ec',c.vence_en at time zone 'America/Guayaquil',
    'ampliada',c.ampliada,'etiqueta',c.etiqueta,'motivo',c.motivo,
    'titulo',a.version_creativa->>'titulo','negocio',e.nombre,'ciudad',c.ciudad,
    'categoria',(select k.nombre from public.categorias k where k.id=c.categoria),
    'aceptadas',case when c.estado in ('procesando','completada','sin_audiencia') or c.aceptadas+c.fallidas+c.inciertas>0 then c.aceptadas end,
    'fallidas',case when c.estado in ('procesando','completada','sin_audiencia') or c.aceptadas+c.fallidas+c.inciertas>0 then c.fallidas end,
    'inciertas',case when c.estado in ('procesando','completada','sin_audiencia') or c.aceptadas+c.fallidas+c.inciertas>0 then c.inciertas end,
    'abiertas',case when c.aceptadas>0 then c.abiertas end)
  from cercly_comercial_privado.asignaciones a left join public.establecimientos e on e.id=c.establecimiento
  where a.id=c.asignacion;
$$;

create function public.difusion_panel(p_establecimiento uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion(); modo text;
begin
  if not cercly_comercial_privado.autorizado(u,p_establecimiento) then
    raise exception 'Autorización comercial requerida' using errcode='42501';
  end if;
  select transporte into modo from cercly_difusion_privado.configuracion;
  return jsonb_build_object('modo',modo,'cupos',(select greatest(p.cupos-
    (select count(*) from cercly_difusion_privado.campanas c where c.derecho=d.id),0)
    from cercly_comercial_privado.derechos d join cercly_comercial_privado.planes p
      on (p.codigo,p.version)=(d.codigo_plan,d.version_plan)
    where d.establecimiento_id=p_establecimiento and d.periodo @> statement_timestamp()),
    'campanas',coalesce((select jsonb_agg(x.ficha order by x.creada_en desc) from
      (select cercly_difusion_privado.ficha(c) ficha,c.creada_en from cercly_difusion_privado.campanas c
       where c.establecimiento=p_establecimiento order by c.creada_en desc limit 50) x),'[]'::jsonb));
end $$;

create function public.difusion_admin_pendientes(p_desde integer default 0) returns setof jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cercly_difusion_privado.exigir_sesion();
  if not public.es_administrador() then raise exception 'Administrador requerido' using errcode='42501'; end if;
  return query select cercly_difusion_privado.ficha(c)
    from cercly_difusion_privado.campanas c where c.estado in ('pendiente','programada','procesando')
    order by c.creada_en,c.id limit 30 offset greatest(0,p_desde);
end $$;

create function cercly_difusion_privado.proxima_hora(t timestamptz,f cercly_difusion_privado.configuracion)
returns timestamptz language sql stable set search_path = '' as $$
  select case
    when (f.descanso_inicia<f.descanso_termina and hora>=f.descanso_inicia and hora<f.descanso_termina)
      or (f.descanso_inicia>f.descanso_termina and (hora>=f.descanso_inicia or hora<f.descanso_termina))
    then ((dia + case when f.descanso_inicia>f.descanso_termina and hora>=f.descanso_inicia then 1 else 0 end)
      + f.descanso_termina) at time zone 'America/Guayaquil'
    else t end
  from (select (t at time zone 'America/Guayaquil')::date dia,(t at time zone 'America/Guayaquil')::time hora) x;
$$;

create function cercly_difusion_privado.segmento(c cercly_difusion_privado.campanas,p cercly_difusion_privado.preferencias)
returns boolean language sql stable set search_path = '' as $$
  select p.habilitada and p.consentimiento_en is not null and p.usuario<>c.propietario
    and p.ciudad=c.ciudad and p.provincia=c.provincia
    and (c.ampliada or (c.categoria=any(p.categorias) and (c.etiqueta is null or c.etiqueta=any(p.etiquetas))))
    and exists (select 1 from public.establecimientos e where e.id=c.establecimiento
      and p.usuario<>e.propietario_id and not exists(select 1 from cercly_ugc_privado.bloqueos b
        where (b.usuario_id=p.usuario and b.bloqueado_id=e.propietario_id)
           or (b.usuario_id=e.propietario_id and b.bloqueado_id=p.usuario)));
$$;

create function public.difusion_planificar(p_transporte text) returns integer
language plpgsql security definer set search_path = '' as $$
declare f cercly_difusion_privado.configuracion; c cercly_difusion_privado.campanas;
  t timestamptz:=clock_timestamp(); creadas integer;
begin
  select * into f from cercly_difusion_privado.configuracion;
  if p_transporte is distinct from f.transporte or f.transporte='apagado' then return null; end if;
  select x.* into c from cercly_difusion_privado.campanas x where x.estado='programada'
    and x.transporte=p_transporte and x.programada_en<=t order by x.programada_en,x.id limit 1 for update skip locked;
  if not found then return null; end if;
  if not cercly_difusion_privado.campana_valida(c,t) then
    update cercly_difusion_privado.campanas set estado=case when c.vence_en<=t then 'vencida' else 'cancelada' end
      where id=c.id returning * into c;
    perform cercly_difusion_privado.auditar(c,null);
    return 0;
  end if;
  insert into cercly_difusion_privado.entregas(campana,usuario,disponible_en)
    select c.id,p.usuario,cercly_difusion_privado.proxima_hora(t,f)
    from cercly_difusion_privado.preferencias p
    where p.ciudad=c.ciudad and p.provincia=c.provincia and p.habilitada and p.consentimiento_en is not null
      and cercly_difusion_privado.segmento(c,p)
      and exists (select 1 from cercly_difusion_privado.instalaciones i where i.usuario=p.usuario and i.autorizada
        and ((i.fid like 'qa\_%' escape '\') = (c.transporte='simulado'))
        and i.actualizada_en>t-interval '30 days' and cercly_difusion_privado.sesion(i.usuario,i.sesion) is not null)
    order by md5(c.id::text||p.usuario::text) limit f.alcance
    on conflict (campana,usuario) do nothing;
  get diagnostics creadas = row_count;
  update cercly_difusion_privado.campanas set estado=case when creadas=0 then 'sin_audiencia' else 'procesando' end
    where id=c.id returning * into c;
  perform cercly_difusion_privado.auditar(c,null);
  return creadas;
end $$;

create function public.difusion_tomar(p_transporte text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare e cercly_difusion_privado.entregas; t timestamptz:=clock_timestamp();
begin
  if not exists(select 1 from cercly_difusion_privado.configuracion f where f.transporte=p_transporte
    and f.transporte<>'apagado') then return null; end if;
  select x.* into e from cercly_difusion_privado.entregas x join cercly_difusion_privado.campanas c on c.id=x.campana
    where x.estado='pendiente' and x.disponible_en<=t and c.estado='procesando' and c.transporte=p_transporte
    order by x.disponible_en,x.id limit 1 for update of x skip locked;
  if not found then return null; end if;
  update cercly_difusion_privado.entregas set estado='arrendada',arriendo=gen_random_uuid(),arriendo_hasta=t+interval '1 minute'
    where id=e.id returning * into e;
  return jsonb_build_object('id',e.id,'arriendo',e.arriendo);
end $$;

create function public.difusion_preenvio(p_entrega uuid,p_arriendo uuid,p_transporte text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare e cercly_difusion_privado.entregas; c cercly_difusion_privado.campanas; f cercly_difusion_privado.configuracion;
  p cercly_difusion_privado.preferencias; i cercly_difusion_privado.instalaciones;
  t timestamptz; disponible timestamptz; dia timestamptz; diario integer; semanal integer;
begin
  select * into e from cercly_difusion_privado.entregas where id=p_entrega for update;
  if e.estado is distinct from 'arrendada' or e.arriendo is distinct from p_arriendo then return null; end if;
  perform pg_advisory_xact_lock(hashtextextended(e.usuario::text,72581));
  t:=clock_timestamp();
  if e.arriendo_hasta<=t then return null; end if;
  select * into c from cercly_difusion_privado.campanas where id=e.campana;
  select * into f from cercly_difusion_privado.configuracion;
  if f.transporte is distinct from p_transporte or c.transporte is distinct from p_transporte or f.transporte='apagado' then
    return null;
  end if;
  select * into p from cercly_difusion_privado.preferencias where usuario=e.usuario;
  if c.estado<>'procesando' or not cercly_difusion_privado.campana_valida(c,t)
    or not coalesce(cercly_difusion_privado.segmento(c,p),false) then
    update cercly_difusion_privado.entregas set estado='cancelada' where id=e.id;
    return null;
  end if;
  disponible := cercly_difusion_privado.proxima_hora(t,f);
  if disponible>t and disponible<c.vence_en then
    update cercly_difusion_privado.entregas set estado='pendiente',disponible_en=disponible where id=e.id;
    return null;
  end if;
  select x.* into i from cercly_difusion_privado.instalaciones x where x.usuario=e.usuario and x.autorizada
    and ((x.fid like 'qa\_%' escape '\') = (c.transporte='simulado'))
    and x.actualizada_en>t-interval '30 days' and cercly_difusion_privado.sesion(x.usuario,x.sesion) is not null
    order by x.actualizada_en desc,x.id limit 1;
  dia:=date_trunc('day',t,'America/Guayaquil');
  select count(*) filter (where x.frecuencia_en>=dia),count(*) into diario,semanal
    from cercly_difusion_privado.entregas x where x.usuario=e.usuario and x.id<>e.id
      and x.frecuencia_en>=t-interval '168 hours' and x.estado in ('procesando','aceptada','incierta');
  if i.id is null or disponible>=c.vence_en or diario>=f.limite_diario or semanal>=f.limite_semanal then
    update cercly_difusion_privado.entregas set estado='cancelada' where id=e.id;
    return null;
  end if;
  update cercly_difusion_privado.entregas set estado='procesando',intentos=intentos+1,frecuencia_en=t,
    arriendo_hasta=t+interval '2 minutes',instalacion=i.id,sesion=i.sesion,registro_en=i.actualizada_en where id=e.id returning * into e;
  insert into cercly_difusion_privado.intentos values (e.id,e.intentos,t,null,null);
  return jsonb_build_object('fid',i.fid,'id',e.id,'vence_en',c.vence_en);
end $$;

create function public.difusion_resultado(p_entrega uuid,p_arriendo uuid,p_resultado text,p_reintento_seg integer default 0)
returns boolean language plpgsql security definer set search_path = '' as $$
declare e cercly_difusion_privado.entregas; c cercly_difusion_privado.campanas;
  t timestamptz:=clock_timestamp(); siguiente timestamptz; estado_nuevo text;
begin
  if p_resultado is null or p_resultado not in ('aceptada','transitoria','no_registrada','fallida','incierta') then
    raise exception 'Resultado inválido' using errcode='22023';
  end if;
  select * into e from cercly_difusion_privado.entregas where id=p_entrega for update;
  if e.estado is distinct from 'procesando' or e.arriendo is distinct from p_arriendo then return false; end if;
  select * into c from cercly_difusion_privado.campanas where id=e.campana;
  siguiente:=t+make_interval(secs=>greatest(60*(1<<(e.intentos-1)),least(coalesce(p_reintento_seg,0),86400)));
  estado_nuevo:=case p_resultado when 'aceptada' then 'aceptada' when 'incierta' then 'incierta'
    when 'transitoria' then case when e.intentos<3 and siguiente<c.vence_en and c.estado='procesando'
      then 'pendiente' else 'fallida' end else 'fallida' end;
  update cercly_difusion_privado.intentos set resultado=p_resultado,terminado_en=t where entrega=e.id and numero=e.intentos;
  update cercly_difusion_privado.entregas set estado=estado_nuevo,disponible_en=siguiente,
    frecuencia_en=case when estado_nuevo in ('aceptada','incierta') then frecuencia_en end where id=e.id;
  if p_resultado='no_registrada' then
    update cercly_difusion_privado.instalaciones set autorizada=false,fid=null
      where id=e.instalacion and sesion=e.sesion and actualizada_en=e.registro_en;
  end if;
  if estado_nuevo<>'pendiente' then
    update cercly_difusion_privado.campanas set aceptadas=aceptadas+(estado_nuevo='aceptada')::int,
      fallidas=fallidas+(estado_nuevo='fallida')::int,inciertas=inciertas+(estado_nuevo='incierta')::int where id=c.id;
  end if;
  return true;
end $$;

create function public.difusion_mantener(p_transporte text) returns void
language plpgsql security definer set search_path = '' as $$
declare e cercly_difusion_privado.entregas; c cercly_difusion_privado.campanas; t timestamptz:=clock_timestamp();
begin
  if p_transporte is null or p_transporte not in ('simulado','fcm') then return; end if;
  -- Una caída anterior a preenvío se reanuda. Después de iniciar, el resultado es incierto.
  for e in select x.* from cercly_difusion_privado.entregas x join cercly_difusion_privado.campanas y on y.id=x.campana
    where x.estado in ('arrendada','procesando') and x.arriendo_hasta<=t and y.transporte=p_transporte
    order by x.arriendo_hasta limit 100 for update of x skip locked
  loop
    if e.estado='procesando' then
      perform public.difusion_resultado(e.id,e.arriendo,'incierta',0);
    else
      update cercly_difusion_privado.entregas set estado='pendiente',disponible_en=t where id=e.id;
    end if;
  end loop;
  for e in select x.* from cercly_difusion_privado.entregas x join cercly_difusion_privado.campanas y on y.id=x.campana
    where x.estado='pendiente' and y.transporte=p_transporte
      and (y.estado<>'procesando' or not cercly_difusion_privado.campana_valida(y,t))
    limit 500 for update of x skip locked
  loop
    update cercly_difusion_privado.entregas set estado='cancelada' where id=e.id;
  end loop;
  for c in select x.* from cercly_difusion_privado.campanas x where x.transporte=p_transporte
    and ((x.estado in ('pendiente','programada','procesando') and not cercly_difusion_privado.campana_valida(x,t))
      or (x.estado='procesando' and not exists (select 1 from cercly_difusion_privado.entregas q where q.campana=x.id
        and q.estado in ('pendiente','arrendada','procesando'))))
    order by x.programada_en limit 50 for update skip locked
  loop
    update cercly_difusion_privado.campanas set estado=case
      when c.vence_en<=t then 'vencida'
      when not cercly_difusion_privado.campana_valida(c,t) then 'cancelada'
      else 'completada' end where id=c.id returning * into c;
    perform cercly_difusion_privado.auditar(c,null);
  end loop;
end $$;

create function public.difusion_resolver(p_entrega uuid,p_instalacion uuid,p_apertura boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u uuid := cercly_difusion_privado.exigir_sesion(); e cercly_difusion_privado.entregas;
  c cercly_difusion_privado.campanas; p cercly_difusion_privado.preferencias;
  t timestamptz := clock_timestamp(); sesion_actual uuid := (auth.jwt()->>'session_id')::uuid;
begin
  if p_apertura is null then return null; end if;
  select * into e from cercly_difusion_privado.entregas where id=p_entrega and usuario=u and instalacion=p_instalacion
    and sesion=sesion_actual and estado='aceptada' for update;
  if not found then return null; end if;
  select * into c from cercly_difusion_privado.campanas where id=e.campana;
  select * into p from cercly_difusion_privado.preferencias where usuario=u;
  if c.estado not in ('procesando','completada') or not cercly_difusion_privado.campana_valida(c,t)
    or not coalesce(cercly_difusion_privado.segmento(c,p),false)
    or not exists(select 1 from cercly_difusion_privado.configuracion f where f.transporte=c.transporte
      and (p_apertura or cercly_difusion_privado.proxima_hora(t,f)=t))
    or not exists(select 1 from cercly_difusion_privado.instalaciones i where i.id=p_instalacion
      and i.autorizada and i.usuario=u and i.sesion=sesion_actual) then return null; end if;
  if p_apertura and e.resuelta_en is null then return null; end if;
  if p_apertura and e.abierta_en is null then
    update cercly_difusion_privado.entregas set abierta_en=t where id=e.id;
    update cercly_difusion_privado.campanas set abiertas=abiertas+1 where id=c.id;
  end if;
  if not p_apertura and e.resuelta_en is null then
    update cercly_difusion_privado.entregas set resuelta_en=t where id=e.id;
  end if;
  return (select jsonb_build_object('promocion',a.promocion_id,'establecimiento',c.establecimiento,
    'asignacion',c.asignacion,'titulo','Promoción patrocinada: '||left(a.version_creativa->>'titulo',100),
    'negocio',negocio.nombre) from cercly_comercial_privado.asignaciones a
    join public.establecimientos negocio on negocio.id=c.establecimiento where a.id=c.asignacion);
end $$;

create function public.difusion_purgar() returns void
language sql security definer set search_path = '' as $$
  delete from cercly_difusion_privado.entregas where campana in (
    select id from cercly_difusion_privado.campanas where vence_en<statement_timestamp()-interval '30 days');
  delete from cercly_difusion_privado.instalaciones where actualizada_en<statement_timestamp()-interval '90 days';
$$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure firma,p.proname,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='cercly_difusion_privado' or (n.nspname='public' and p.proname like 'difusion\_%' escape '\')
  loop
    execute format('revoke all on function %s from public,anon,authenticated,service_role',f.firma);
    if f.nspname='public' then
      if f.proname in ('difusion_planificar','difusion_tomar','difusion_preenvio','difusion_resultado','difusion_mantener','difusion_purgar') then
        execute format('grant execute on function %s to service_role',f.firma);
      else
        execute format('grant execute on function %s to authenticated',f.firma);
      end if;
    end if;
  end loop;
end $$;
commit;
