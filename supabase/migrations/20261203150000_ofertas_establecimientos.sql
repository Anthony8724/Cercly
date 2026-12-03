-- Productos, servicios y palabras clave de los establecimientos (Bloque 3).
--
-- Diseño (ver docs/ACTUALIZACION_CALIFICACIONES_BUSQUEDA.md, Bloque 3):
-- * No había estructura reutilizable: cercly_comercial_privado.play_productos
--   es el catálogo de facturación de Google Play, no oferta de negocios. Se crea
--   public.ofertas_establecimiento (una fila por producto, servicio o palabra
--   clave). No es una tienda: sin precios, inventario, pedidos ni facturación.
-- * Sin columnas de identidad ni FK hacia auth.users: la fila pertenece al
--   establecimiento y desaparece en cascada con él. No hace falta registrar
--   nada en es_referencia_identidad_plataforma (la guarda de la suite de
--   calificaciones lo comprueba igualmente).
-- * Lectura pública por RLS solo de filas publicadas de fichas aprobadas,
--   publicables y visibles según la moderación UGC (retiros y bloqueos). Quien
--   gestiona el negocio ve también las ocultas.
-- * Los clientes no escriben la tabla: todo pasa por RPC SECURITY DEFINER que
--   exigen sesión vigente, normas UGC aceptadas (ugc_exigir_normas),
--   puede_gestionar_establecimiento y que ni la ficha, ni su responsable, ni el
--   elemento estén retirados por moderación. El disparador UGC de publicación
--   también se instala en la tabla como defensa en profundidad.
-- * Validación en servidor: longitudes, cantidad por ficha, cuota diaria,
--   normalización (espacios, mayúsculas, tildes) y antiduplicados por nombre
--   normalizado; las palabras clave tienen reglas antispam más estrictas.
-- * Moderación: se integra en la existente con el nuevo tipo de denuncia
--   'oferta' (denunciar, retirar, contexto para administración).
-- * Buscador v2: los elementos publicados son coincidencia directa con más
--   peso que la categoría genérica y que los sinónimos del diccionario. Las
--   fichas sin elementos siguen encontrándose por su nombre, descripción,
--   taxonomía y promociones: nada desaparece de las búsquedas.
-- * No se insertan datos: nunca se inventan productos para negocios reales.

begin;

create table public.ofertas_establecimiento (
  id uuid primary key default gen_random_uuid(),
  establecimiento_id uuid not null
    references public.establecimientos(id) on delete cascade,
  tipo text not null
    constraint ofertas_tipo_valido check (tipo in ('producto', 'servicio', 'palabra_clave')),
  -- Texto visible, ya recortado y con espacios simples (lo garantiza el RPC y
  -- lo exige la restricción).
  nombre varchar(60) not null
    constraint ofertas_nombre_limpio check (
      nombre::text = btrim(regexp_replace(nombre::text, '\s+', ' ', 'g'))
      and char_length(nombre) between 2 and 60),
  -- Clave de duplicados y de búsqueda: minúsculas, sin tildes ni signos.
  nombre_norm text generated always as (cercly_busqueda.normalizar(nombre::text)) stored,
  descripcion varchar(160) not null default ''
    constraint ofertas_descripcion_limpia check (
      descripcion::text = btrim(regexp_replace(descripcion::text, '\s+', ' ', 'g'))),
  publicado boolean not null default true,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint ofertas_nombre_util check (char_length(nombre_norm) >= 2),
  constraint ofertas_palabra_clave_corta check (
    tipo <> 'palabra_clave' or (char_length(nombre) <= 40 and descripcion = '')),
  -- Antiduplicados: «Hamburguesas», «HAMBURGUESAS» y «hamburguesas!» son el
  -- mismo elemento, también entre tipos distintos.
  constraint ofertas_sin_duplicados unique (establecimiento_id, nombre_norm)
);
comment on table public.ofertas_establecimiento is
  'Productos, servicios y palabras clave que un establecimiento ofrece. Alimenta '
  'el buscador v2. Escritura solo mediante RPC; lectura pública por RLS.';

create index ofertas_por_establecimiento
  on public.ofertas_establecimiento (establecimiento_id, tipo, nombre);
create index ofertas_cuota_diaria
  on public.ofertas_establecimiento (establecimiento_id, creado_en);
-- Índice parcial del buscador: solo lo publicado.
create index ofertas_busqueda_fts_idx on public.ofertas_establecimiento
  using gin (cercly_busqueda.documento(nombre::text, descripcion::text))
  where publicado;

alter table public.ofertas_establecimiento enable row level security;
revoke all on public.ofertas_establecimiento from public, anon, authenticated, service_role;
grant select (id, establecimiento_id, tipo, nombre, descripcion, publicado, actualizado_en)
  on public.ofertas_establecimiento to anon, authenticated;

-- Moderación UGC: nuevo tipo 'oferta' ---------------------------------------
alter table cercly_ugc_privado.denuncias drop constraint denuncias_tipo_check;
alter table cercly_ugc_privado.denuncias add constraint denuncias_tipo_check
  check (tipo in ('establecimiento', 'fotografia', 'promocion', 'propietario', 'oferta'));

create or replace function cercly_ugc_privado.negocio(p_tipo text,p_id uuid) returns uuid language sql stable security definer set search_path='' as $$
 select case when p_tipo in ('establecimiento','propietario') then (select id from public.establecimientos where id=p_id)
 when p_tipo='fotografia' then (select establecimiento_id from public.fotos_establecimiento where id=p_id)
 when p_tipo='promocion' then (select establecimiento_id from public.promociones where id=p_id)
 when p_tipo='oferta' then (select establecimiento_id from public.ofertas_establecimiento where id=p_id) end;
$$;

create or replace function cercly_ugc_privado.visible_objetivo(p_tipo text,p_id uuid)
returns boolean language sql stable set search_path='' as $$
 select coalesce((
   select cercly_ugc_privado.visible_fila(p_tipo,p_id,e.id,e.propietario_id)
   from public.establecimientos e
   where e.id=cercly_ugc_privado.negocio(p_tipo,p_id)
     and (p_tipo<>'promocion' or exists (
       select 1 from public.promociones p
       where p.id=p_id and p.activa and now() between p.fecha_inicio and p.fecha_fin
     ))
     and (p_tipo<>'oferta' or exists (
       select 1 from public.ofertas_establecimiento o where o.id=p_id and o.publicado
     ))
 ),false);
$$;

create or replace function public.ugc_denunciar(p_tipo text,p_objetivo_id uuid,p_motivo text,p_detalle text default '') returns uuid language plpgsql security definer set search_path='' as $$
declare u uuid:=cercly_ugc_privado.exigir_sesion(); b uuid; responsable uuid; r uuid;
begin
 if p_tipo not in ('establecimiento','fotografia','promocion','propietario','oferta') or p_tipo is null
 or p_motivo not in ('ofensivo','ilegal','enganoso','discriminatorio','derechos','privacidad','spam','otro') or p_motivo is null
 or p_detalle is null or char_length(p_detalle)>500 then raise exception using errcode='22023',message='Denuncia inválida'; end if;
 b:=cercly_ugc_privado.negocio(p_tipo,p_objetivo_id);
 select propietario_id into responsable from public.establecimientos where id=b and estado='aprobado' and publicable;
 if not found or not cercly_ugc_privado.visible_objetivo(p_tipo,p_objetivo_id) or responsable=u or (p_tipo='propietario' and responsable is null) then raise exception using errcode='42501',message='Contenido no disponible para denunciar'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,20261120));
 select id into r from cercly_ugc_privado.denuncias where denunciante_id=u and tipo=p_tipo and objetivo_id=p_objetivo_id and estado in ('nueva','en_revision');
 if found then return r; end if;
 if (select count(*) from cercly_ugc_privado.denuncias where denunciante_id=u and creada_en>now()-interval '1 hour')>=10
 or (select count(*) from cercly_ugc_privado.denuncias where denunciante_id=u and creada_en>now()-interval '1 day')>=20 then
 raise exception using errcode='P0001',message='Límite de denuncias alcanzado. Inténtalo más tarde.'; end if;
 insert into cercly_ugc_privado.denuncias(denunciante_id,tipo,objetivo_id,responsable_id,motivo,detalle) values(u,p_tipo,p_objetivo_id,responsable,p_motivo,trim(p_detalle)) returning id into r;
 return r;
end $$;

create or replace function public.ugc_contexto_denuncia(p_denuncia_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare d cercly_ugc_privado.denuncias; e public.establecimientos; contenido jsonb;
begin
 perform cercly_ugc_privado.exigir_sesion();
 if not public.es_administrador() then raise exception using errcode='42501',message='Administrador requerido'; end if;
 select * into d from cercly_ugc_privado.denuncias where id=p_denuncia_id;
 if not found then raise exception using errcode='22023',message='Denuncia inexistente'; end if;
 select * into e from public.establecimientos where id=cercly_ugc_privado.negocio(d.tipo,d.objetivo_id);
 contenido:=jsonb_build_object('establecimiento_id',e.id,'nombre',e.nombre,'descripcion',e.descripcion);
 if d.tipo='fotografia' then contenido:=contenido||coalesce((select jsonb_build_object('ruta',ruta_storage,'bucket','establecimientos-imagenes') from public.fotos_establecimiento where id=d.objetivo_id),'{}');
 elsif d.tipo='promocion' then contenido:=contenido||coalesce((select jsonb_build_object('titulo',titulo,'texto',descripcion,'ruta',imagen_ruta_storage,'bucket','promociones-imagenes') from public.promociones where id=d.objetivo_id),'{}');
 elsif d.tipo='oferta' then contenido:=contenido||coalesce((select jsonb_build_object('titulo',nombre,'texto',descripcion,'oferta_tipo',tipo) from public.ofertas_establecimiento where id=d.objetivo_id),'{}'); end if;
 return contenido||jsonb_build_object('historial',coalesce((select jsonb_agg(jsonb_build_object('anterior',estado_anterior,'nuevo',estado_nuevo,'motivo',motivo,'fecha',creada_en) order by id) from cercly_ugc_privado.revisiones where denuncia_id=d.id),'[]'));
end $$;

-- Lectura pública y de gestión ---------------------------------------------
create policy ofertas_publicas on public.ofertas_establecimiento
  for select to anon, authenticated
  using (publicado and exists (
    select 1 from public.establecimientos e
    where e.id = ofertas_establecimiento.establecimiento_id
      and e.estado = 'aprobado' and e.publicable
      and cercly_ugc_privado.visible_fila('oferta', ofertas_establecimiento.id, e.id, e.propietario_id)));
create policy ofertas_gestion on public.ofertas_establecimiento
  for select to authenticated
  using (public.puede_gestionar_establecimiento(establecimiento_id));

-- Defensa en profundidad: la misma exigencia de normas que el resto del UGC.
create trigger ugc_aceptacion before insert or update on public.ofertas_establecimiento
  for each row execute function cercly_ugc_privado.proteger_publicacion();

-- Escritura mediante RPC ------------------------------------------------------
create schema if not exists cercly_ofertas_privado;
revoke all on schema cercly_ofertas_privado from public, anon, authenticated, service_role;

-- Límites (documentados también en el Bloque 3 del registro de avance).
create function cercly_ofertas_privado.limite(p_clave text) returns integer
language sql immutable set search_path = '' as $$
  select case p_clave
    when 'productos_servicios' then 80   -- por establecimiento
    when 'palabras_clave' then 20        -- por establecimiento
    when 'altas_diarias' then 40         -- altas por establecimiento en 24 h
  end;
$$;

-- Recorta y colapsa espacios; nulo pasa a cadena vacía.
create function cercly_ofertas_privado.limpiar(p_texto text) returns text
language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(coalesce(p_texto, ''), '\s+', ' ', 'g'));
$$;

-- Comprueba sesión, normas, autorización y moderación; devuelve el usuario.
create function cercly_ofertas_privado.autorizar(p_establecimiento_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u uuid := cercly_ugc_privado.exigir_sesion();
  propietario uuid;
begin
  perform public.ugc_exigir_normas();
  select e.propietario_id into propietario from public.establecimientos e where e.id = p_establecimiento_id;
  if not found or not public.puede_gestionar_establecimiento(p_establecimiento_id) then
    raise exception using errcode = '42501', message = 'No administras este establecimiento';
  end if;
  if not public.es_administrador() and exists (
    select 1 from cercly_ugc_privado.retirados r
    where (r.tipo = 'establecimiento' and r.objetivo_id = p_establecimiento_id)
       or (r.tipo = 'propietario' and r.responsable_id = propietario)) then
    raise exception using errcode = '42501', message = 'El establecimiento está retirado por moderación';
  end if;
  return u;
end $$;

create function public.guardar_oferta_establecimiento(
  p_establecimiento_id uuid,
  p_tipo text,
  p_nombre text,
  p_descripcion text default '',
  p_publicado boolean default true,
  p_id uuid default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_nombre text := cercly_ofertas_privado.limpiar(p_nombre);
  v_descripcion text := cercly_ofertas_privado.limpiar(p_descripcion);
  v_norm text;
  v_id uuid;
  v_actual public.ofertas_establecimiento;
begin
  perform cercly_ofertas_privado.autorizar(p_establecimiento_id);

  if p_tipo is null or p_tipo not in ('producto', 'servicio', 'palabra_clave') or p_publicado is null then
    raise exception using errcode = '22023', message = 'Tipo o estado de publicación inválido';
  end if;
  v_norm := cercly_busqueda.normalizar(v_nombre);
  if char_length(v_nombre) not between 2 and 60 or char_length(v_norm) < 2
     or char_length(v_descripcion) > 160 then
    raise exception using errcode = '22001', message = 'El nombre debe tener entre 2 y 60 caracteres y la descripción hasta 160';
  end if;
  -- Antispam: sin enlaces, correos, teléfonos ni caracteres repetidos.
  if (v_nombre || ' ' || v_descripcion) ~* '(https?://|www\.|[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|\.(com|net|org|ec)\M)'
     or (v_nombre || ' ' || v_descripcion) ~ '[0-9]{7,}'
     or (v_nombre || ' ' || v_descripcion) ~* '(.)\1{3,}' then
    raise exception using errcode = '22023', message = 'No incluyas enlaces, correos, teléfonos ni caracteres repetidos';
  end if;
  if p_tipo = 'palabra_clave' and (char_length(v_nombre) > 40 or v_descripcion <> ''
     or cardinality(regexp_split_to_array(v_norm, ' ')) > 3
     or v_nombre ~ '[,;|#]') then
    raise exception using errcode = '22023', message = 'Cada palabra clave es un término corto de hasta 3 palabras, sin listas ni descripción';
  end if;

  -- Serializa las escrituras del establecimiento (límites y duplicados).
  perform pg_advisory_xact_lock(hashtextextended(p_establecimiento_id::text, 20261203));

  if p_id is null then
    if (select count(*) from public.ofertas_establecimiento o
        where o.establecimiento_id = p_establecimiento_id
          and (o.tipo = 'palabra_clave') = (p_tipo = 'palabra_clave'))
       >= cercly_ofertas_privado.limite(case when p_tipo = 'palabra_clave' then 'palabras_clave' else 'productos_servicios' end) then
      raise exception using errcode = '54000', message = 'Alcanzaste el máximo de elementos de este tipo';
    end if;
    if (select count(*) from public.ofertas_establecimiento o
        where o.establecimiento_id = p_establecimiento_id and o.creado_en > now() - interval '1 day')
       >= cercly_ofertas_privado.limite('altas_diarias') then
      raise exception using errcode = '54000', message = 'Alcanzaste el máximo de altas por hoy';
    end if;
  else
    select * into v_actual from public.ofertas_establecimiento o where o.id = p_id for update;
    if not found or v_actual.establecimiento_id <> p_establecimiento_id then
      raise exception using errcode = 'P0002', message = 'Elemento no encontrado';
    end if;
    if not public.es_administrador() and exists (
      select 1 from cercly_ugc_privado.retirados r where r.tipo = 'oferta' and r.objetivo_id = p_id) then
      raise exception using errcode = '42501', message = 'Elemento retirado por moderación: solo puedes eliminarlo';
    end if;
  end if;

  if exists (select 1 from public.ofertas_establecimiento o
             where o.establecimiento_id = p_establecimiento_id and o.nombre_norm = v_norm
               and o.id is distinct from p_id) then
    raise exception using errcode = '23505', message = 'Ya registraste un elemento con ese nombre';
  end if;

  if p_id is null then
    insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre, descripcion, publicado)
    values (p_establecimiento_id, p_tipo, v_nombre, v_descripcion, p_publicado)
    returning id into v_id;
  else
    update public.ofertas_establecimiento
    set tipo = p_tipo, nombre = v_nombre, descripcion = v_descripcion,
        publicado = p_publicado, actualizado_en = now()
    where id = p_id
    returning id into v_id;
  end if;
  return v_id;
end $$;

create function public.eliminar_oferta_establecimiento(p_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_establecimiento uuid;
begin
  perform cercly_ugc_privado.exigir_sesion();
  perform public.ugc_exigir_normas();
  select o.establecimiento_id into v_establecimiento from public.ofertas_establecimiento o where o.id = p_id;
  -- Un id ajeno responde igual que uno inexistente: no revela si existe.
  -- Eliminar contenido propio se permite aunque esté retirado por moderación.
  if not found or not public.puede_gestionar_establecimiento(v_establecimiento) then
    raise exception using errcode = 'P0002', message = 'Elemento no encontrado';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_establecimiento::text, 20261203));
  delete from public.ofertas_establecimiento where id = p_id;
  return found;
end $$;

-- Gestión: incluye ocultos y marca los retirados por moderación.
create function public.ofertas_establecimiento_gestion(p_establecimiento_id uuid)
returns table (
  id uuid, tipo text, nombre text, descripcion text, publicado boolean,
  retirado boolean, actualizado_en timestamptz
)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform cercly_ugc_privado.exigir_sesion();
  if not public.puede_gestionar_establecimiento(p_establecimiento_id) then
    raise exception using errcode = '42501', message = 'No administras este establecimiento';
  end if;
  return query
  select o.id, o.tipo, o.nombre::text, o.descripcion::text, o.publicado,
    exists (select 1 from cercly_ugc_privado.retirados r where r.tipo = 'oferta' and r.objetivo_id = o.id),
    o.actualizado_en
  from public.ofertas_establecimiento o
  where o.establecimiento_id = p_establecimiento_id
  order by o.tipo, o.nombre;
end $$;

revoke all on all functions in schema cercly_ofertas_privado from public, anon, authenticated, service_role;
revoke all on function public.guardar_oferta_establecimiento(uuid, text, text, text, boolean, uuid),
  public.eliminar_oferta_establecimiento(uuid),
  public.ofertas_establecimiento_gestion(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.guardar_oferta_establecimiento(uuid, text, text, text, boolean, uuid),
  public.eliminar_oferta_establecimiento(uuid),
  public.ofertas_establecimiento_gestion(uuid)
  to authenticated;

-- Buscador v2 ---------------------------------------------------------------

-- candidatos fija pg_trgm.word_similarity_threshold. Si la librería de pg_trgm
-- aún no está cargada en esta sesión, PostgreSQL trata el parámetro como
-- desconocido y un rol no superusuario no puede fijarlo. Una llamada cualquiera
-- a pg_trgm la carga (en 20261203120000 lo hacía create extension).
do $$ begin perform extensions.similarity('cercly', 'cercly'); end $$;

-- Generador de candidatos -----------------------------------------------------
--
-- Redefinición de 20261203120000 con una sola novedad: la señal de productos,
-- servicios y palabras clave publicados (CTE «ofertas») y su exclusión de la
-- similitud ortográfica. El resto del cuerpo es idéntico.
--
-- Ponderaciones de relevancia (0..1). Se toma la mejor señal por negocio y se
-- suma +0,03 por cada tipo de señal adicional (máx. +0,09):
--   nombre igual a la consulta ............................ 1,00
--   producto o servicio publicado (Bloque 3) .............. 0,75 + 0,20 × cobertura
--   palabra clave publicada (Bloque 3) .................... 0,70 + 0,20 × cobertura
--   descripción de un producto o servicio ................. 0,30 + 0,30 × cobertura
--   palabras de la consulta en el nombre .................. 0,50 + 0,40 × cobertura
--   título de promoción vigente ........................... 0,40 + 0,35 × cobertura
--   descripción del negocio o de una promoción vigente .... 0,30 + 0,30 × cobertura
--   (cobertura = fracción de palabras útiles de la consulta presentes; con todas
--    presentes: nombre 0,90, producto o servicio 0,95, palabra clave 0,90,
--    promoción 0,75, descripción 0,60). Un producto o servicio supera siempre a
--    la categoría genérica (0,45) y a la subcategoría por sinónimo (0,60).
--   frase completa del diccionario («arreglar celular») ... 0,85
--   subcategoría que por definición lo ofrece ............. 0,60 × grado
--   nombre de categoría ................................... 0,45 × grado
--   similitud ortográfica (trigramas) ..................... 0,50 × similitud
--   categoría solo relacionada ............................ 0,30 × grado
--   coincidencia a través de un término de expansión ...... 0,80 × la señal
-- La puntuación final la multiplica por (1 + 0,15 × cercanía + 0,10 × calidad):
--   cercanía = 1 / (1 + distancia_km), 0 sin ubicación;
--   calidad  = (media bayesiana − 1) / 4, media bayesiana =
--              (5 × 3,5 + promedio × total) / (5 + total); sin valoraciones = 0,625.
-- El factor está acotado a 1,25: una coincidencia más débil solo supera a otra
-- más fuerte si su relevancia es al menos el 80 % de aquella.
create or replace function cercly_busqueda.candidatos(
  p_busqueda text,
  p_latitud double precision,
  p_longitud double precision,
  p_radio_metros integer,
  p_categoria_id uuid,
  p_subcategoria_ids uuid[],
  p_solo_promociones boolean,
  p_limite integer,
  p_desplazamiento integer
)
returns table (
  orden bigint,
  establecimiento_id uuid,
  relevancia real,
  puntuacion real,
  distancia_metros double precision,
  coincidencia_tipo text,
  coincidencia_texto text,
  total_resultados bigint
)
language plpgsql stable security definer
set search_path = ''
set pg_trgm.word_similarity_threshold = '0.5'
-- Cada búsqueda es distinta: se planifica siempre con sus valores (ver el RPC).
set plan_cache_mode = 'force_custom_plan'
as $$
declare
  c cercly_busqueda.consulta := cercly_busqueda.analizar(p_busqueda);
  x cercly_busqueda.consulta;
  punto extensions.geography;
  ahora timestamptz := now();
  tsq_total tsquery;
  difusas text[];
  v_usuario uuid := auth.uid();
  v_admin boolean := public.es_administrador();
begin
  if p_latitud is not null then
    punto := extensions.st_setsrid(extensions.st_makepoint(p_longitud, p_latitud), 4326)::extensions.geography;
  end if;

  -- Sin texto: listado paginado en el servidor, por distancia o por nombre. La
  -- visibilidad UGC usa el mismo antijoin que la búsqueda con texto (ver más
  -- abajo). Sin total; el cliente sabe que hay más si la página está llena.
  if c.texto = '' then
    if punto is not null then
      return query
      select row_number() over (), l.id, null::real, null::real,
        extensions.st_distance(l.ubicacion, punto), null::text, null::text, null::bigint
      from (
        select e.id, e.ubicacion
        from public.establecimientos e
        where e.estado = 'aprobado' and e.publicable
          and (p_categoria_id is null or e.categoria_id = p_categoria_id)
          and (p_subcategoria_ids is null or exists (
            select 1 from public.establecimiento_categorias ec
            where ec.establecimiento_id = e.id and ec.subcategoria_id = any(p_subcategoria_ids)))
          and (not coalesce(p_solo_promociones, false) or exists (
            select 1 from public.promociones p where p.establecimiento_id = e.id
              and p.activa and ahora between p.fecha_inicio and p.fecha_fin))
          and (p_radio_metros is null or extensions.st_dwithin(e.ubicacion, punto, p_radio_metros))
          and (v_admin or e.propietario_id = v_usuario or (
            not exists (select 1 from cercly_ugc_privado.retirados r
                        where r.tipo = 'establecimiento' and r.objetivo_id = e.id)
            and not exists (select 1 from cercly_ugc_privado.retirados r
                        where r.tipo = 'propietario' and r.responsable_id = e.propietario_id)
            and not exists (select 1 from cercly_ugc_privado.bloqueos b
                        where b.usuario_id = v_usuario and b.bloqueado_id = e.propietario_id)))
        order by e.ubicacion operator(extensions.<->) punto, e.id
        limit p_limite offset p_desplazamiento
      ) l;
    else
      return query
      select row_number() over (), l.id, null::real, null::real,
        null::double precision, null::text, null::text, null::bigint
      from (
        select e.id
        from public.establecimientos e
        where e.estado = 'aprobado' and e.publicable
          and (p_categoria_id is null or e.categoria_id = p_categoria_id)
          and (p_subcategoria_ids is null or exists (
            select 1 from public.establecimiento_categorias ec
            where ec.establecimiento_id = e.id and ec.subcategoria_id = any(p_subcategoria_ids)))
          and (not coalesce(p_solo_promociones, false) or exists (
            select 1 from public.promociones p where p.establecimiento_id = e.id
              and p.activa and ahora between p.fecha_inicio and p.fecha_fin))
          and (v_admin or e.propietario_id = v_usuario or (
            not exists (select 1 from cercly_ugc_privado.retirados r
                        where r.tipo = 'establecimiento' and r.objetivo_id = e.id)
            and not exists (select 1 from cercly_ugc_privado.retirados r
                        where r.tipo = 'propietario' and r.responsable_id = e.propietario_id)
            and not exists (select 1 from cercly_ugc_privado.bloqueos b
                        where b.usuario_id = v_usuario and b.bloqueado_id = e.propietario_id)))
        order by e.nombre, e.id
        limit p_limite offset p_desplazamiento
      ) l;
    end if;
    return;
  end if;
  if cardinality(c.palabras) = 0 then return; end if;

  -- Expansión controlada (no recursiva): términos de expansión de las expresiones
  -- que coinciden, más la forma correcta de las que solo coinciden por prefijo o
  -- similitud («hamburgesa» → «hamburguesa»).
  x := cercly_busqueda.analizar((
    select string_agg(distinct u.termino, ' ') from (
      select case when s.relacion = 'expansion' then s.termino end as t,
             case when g < 1 then s.expresion_norm end as corregida
      from cercly_busqueda.sinonimos s
      cross join lateral (select cercly_busqueda.grado_expresion(c, s.expresion_norm, s.patron) as g) gg
      where s.activo and g > 0
      union all
      -- Frase o término directo reconocido por completo: también se buscan las
      -- fichas cuyo texto nombra la subcategoría («cortarme el pelo» →
      -- «peluquerías») aunque estén clasificadas en otra.
      select cercly_busqueda.normalizar(sc.nombre), null
      from cercly_busqueda.sinonimos s
      join public.subcategorias sc on sc.slug = s.subcategoria_slug and sc.activa
      where s.activo and s.relacion = 'directa'
        and cercly_busqueda.grado_expresion(c, s.expresion_norm, s.patron) = 1
      union all
      select null, case when g < 1 then cercly_busqueda.normalizar(sc.nombre) end
      from public.subcategorias sc
      cross join lateral (select cercly_busqueda.grado_expresion(c, cercly_busqueda.normalizar(sc.nombre),
        plainto_tsquery('cercly_busqueda.es'::regconfig, sc.nombre)) as g) gg
      where sc.activa and g > 0
    ) e, unnest(array[e.t, e.corregida]) u(termino)
    where u.termino is not null));
  tsq_total := case when x.tsq is null then c.tsq else c.tsq || x.tsq end;

  -- La similitud ortográfica solo se calcula para palabras sin coincidencia
  -- exacta en ninguna ficha pública (las bien escritas no la necesitan).
  select coalesce(array_agg(u.w), '{}') into difusas
  from unnest(c.palabras, c.partes) u(w, parte)
  where char_length(u.w) >= 5
    and not exists (select 1 from public.establecimientos e
      where e.estado = 'aprobado' and e.publicable
        and cercly_busqueda.documento(e.nombre::text, e.descripcion::text) @@ u.parte)
    and not exists (select 1 from public.ofertas_establecimiento o
      where o.publicado
        and cercly_busqueda.documento(o.nombre::text, o.descripcion::text) @@ u.parte);

  return query
  with
  texto_neg as (   -- índice GIN parcial establecimientos_busqueda_fts_idx
    select e.id,
      to_tsvector('cercly_busqueda.es'::regconfig, e.nombre::text) as vn,
      to_tsvector('cercly_busqueda.es'::regconfig, e.descripcion::text) as vd,
      cercly_busqueda.normalizar(e.nombre::text) = c.texto as exacto
    from public.establecimientos e
    where e.estado = 'aprobado' and e.publicable
      and cercly_busqueda.documento(e.nombre::text, e.descripcion::text) @@ tsq_total
  ),
  senales_texto as (
    select t.id,
      case when not (t.vn @@ c.tsq) then 0
           when t.exacto then 1.0
           else 0.50 + 0.40 * cercly_busqueda.cobertura(t.vn, c.partes) end as p_nombre,
      case when x.tsq is not null and t.vn @@ x.tsq
           then 0.8 * (0.50 + 0.40 * cercly_busqueda.cobertura(t.vn, x.partes)) else 0 end as p_nombre_x,
      case when t.vd @@ c.tsq then 0.30 + 0.30 * cercly_busqueda.cobertura(t.vd, c.partes) else 0 end as p_desc,
      case when x.tsq is not null and t.vd @@ x.tsq
           then 0.8 * (0.30 + 0.30 * cercly_busqueda.cobertura(t.vd, x.partes)) else 0 end as p_desc_x
    from texto_neg t
  ),
  promo as (       -- índice GIN parcial promociones_busqueda_fts_idx
    select p.establecimiento_id as id, p.titulo::text as titulo,
      greatest(
        case when vt @@ c.tsq then 0.40 + 0.35 * cercly_busqueda.cobertura(vt, c.partes) else 0 end,
        case when vd @@ c.tsq then 0.30 + 0.30 * cercly_busqueda.cobertura(vd, c.partes) else 0 end,
        case when x.tsq is not null and vt @@ x.tsq then 0.8 * 0.75 else 0 end,
        case when x.tsq is not null and vd @@ x.tsq then 0.8 * 0.60 else 0 end
      ) as puntaje
    from public.promociones p
    join public.establecimientos e on e.id = p.establecimiento_id
    cross join lateral (select to_tsvector('cercly_busqueda.es'::regconfig, p.titulo::text) as vt,
                               to_tsvector('cercly_busqueda.es'::regconfig, p.descripcion::text) as vd) v
    where p.activa and ahora between p.fecha_inicio and p.fecha_fin
      and e.estado = 'aprobado' and e.publicable
      and cercly_busqueda.documento(p.titulo::text, p.descripcion::text) @@ tsq_total
      and cercly_ugc_privado.visible_fila('promocion', p.id, e.id, e.propietario_id)
  ),
  ofertas as (     -- índice GIN parcial ofertas_busqueda_fts_idx (Bloque 3)
    select o.establecimiento_id as id, o.nombre::text as nombre,
      case when o.tipo = 'palabra_clave' then 'palabra_clave' else 'producto_servicio' end as tipo,
      greatest(
        case when vn @@ c.tsq then base + 0.20 * cercly_busqueda.cobertura(vn, c.partes) else 0 end,
        case when vd @@ c.tsq then 0.30 + 0.30 * cercly_busqueda.cobertura(vd, c.partes) else 0 end,
        case when x.tsq is not null and vn @@ x.tsq
             then 0.8 * (base + 0.20 * cercly_busqueda.cobertura(vn, x.partes)) else 0 end
      ) as puntaje
    from public.ofertas_establecimiento o
    join public.establecimientos e on e.id = o.establecimiento_id
    cross join lateral (select to_tsvector('cercly_busqueda.es'::regconfig, o.nombre::text) as vn,
                               to_tsvector('cercly_busqueda.es'::regconfig, o.descripcion::text) as vd,
                               case when o.tipo = 'palabra_clave' then 0.70 else 0.75 end as base) v
    where o.publicado
      and e.estado = 'aprobado' and e.publicable
      and cercly_busqueda.documento(o.nombre::text, o.descripcion::text) @@ tsq_total
      -- Elemento retirado por moderación (el retiro de la ficha o del
      -- responsable lo aplica el antijoin de «final»).
      and (v_admin or e.propietario_id = v_usuario or not exists (
        select 1 from cercly_ugc_privado.retirados r
        where r.tipo = 'oferta' and r.objetivo_id = o.id))
  ),
  subcats as (     -- nombres de la taxonomía + diccionario
    select s.id, s.nombre::text as nombre, 'directa'::text as relacion,
      0.60 * cercly_busqueda.grado_expresion(c, cercly_busqueda.normalizar(s.nombre),
        plainto_tsquery('cercly_busqueda.es'::regconfig, s.nombre)) as puntaje
    from public.subcategorias s where s.activa
    union all
    select s.id, s.nombre::text, d.relacion,
      case when d.relacion = 'relacionada' then 0.30
           -- Frase completa de varias palabras: expresa la necesidad concreta
           -- («arreglar mi celular», «cortarme el pelo»).
           when position(' ' in d.expresion_norm) > 0 and g.v = 1 then 0.85
           else 0.60 end * g.v
    from cercly_busqueda.sinonimos d
    join public.subcategorias s on s.slug = d.subcategoria_slug and s.activa
    cross join lateral (select cercly_busqueda.grado_expresion(c, d.expresion_norm, d.patron) as v) g
    where d.activo and d.relacion in ('directa', 'relacionada') and g.v > 0
  ),
  subcats_mejor as (
    select distinct on (id) id, nombre, relacion, puntaje from subcats where puntaje > 0
    order by id, puntaje desc
  ),
  cats as (
    select k.id, k.nombre::text as nombre,
      0.45 * cercly_busqueda.grado_expresion(c, cercly_busqueda.normalizar(k.nombre),
        plainto_tsquery('cercly_busqueda.es'::regconfig, k.nombre)) as puntaje
    from public.categorias k where k.activa
  ),
  aproximada as (  -- índice GIN parcial establecimientos_busqueda_trgm_idx
    select e.id, max(0.50 * extensions.word_similarity(w, cercly_busqueda.texto(e.nombre::text, e.descripcion::text))) as puntaje
    from unnest(difusas) w
    join public.establecimientos e
      on e.estado = 'aprobado' and e.publicable
     and w operator(extensions.<%) cercly_busqueda.texto(e.nombre::text, e.descripcion::text)
    group by e.id
  ),
  senales(id, puntaje, tipo, texto) as (
    select id, greatest(p_nombre, p_nombre_x), 'nombre', null::text from senales_texto where greatest(p_nombre, p_nombre_x) > 0
    union all select id, greatest(p_desc, p_desc_x), 'descripcion', null from senales_texto where greatest(p_desc, p_desc_x) > 0
    union all select id, puntaje, 'promocion', titulo from promo where puntaje > 0
    union all select id, puntaje, tipo, nombre from ofertas where puntaje > 0
    union all select ec.establecimiento_id, sm.puntaje,
      case when sm.relacion = 'relacionada' then 'categoria_relacionada' else 'subcategoria' end, sm.nombre
      from subcats_mejor sm join public.establecimiento_categorias ec on ec.subcategoria_id = sm.id
    union all select e.id, k.puntaje, 'categoria', k.nombre
      from cats k join public.establecimientos e on e.categoria_id = k.id
      where k.puntaje > 0
    union all select id, puntaje, 'aproximada', null from aproximada
  ),
  agregado as (
    select s.id,
      (max(s.puntaje) + least(0.09, 0.03 * (count(distinct s.tipo) - 1)))::real as rel,
      (array_agg(s.tipo order by s.puntaje desc, s.tipo))[1] as tipo,
      (array_agg(s.texto order by s.puntaje desc, s.tipo))[1] as texto
    from senales s group by s.id
  ),
  final as (
    select a.id, a.rel, a.tipo, a.texto, e.descripcion::text as descripcion,
      case when punto is null then null
           else extensions.st_distance(e.ubicacion, punto) end as dist,
      ((5 * 3.5 + coalesce(r.promedio, 0) * coalesce(r.total, 0)) / (5 + coalesce(r.total, 0)) - 1) / 4 as calidad
    from agregado a
    join public.establecimientos e on e.id = a.id
    left join public.resumen_calificaciones r on r.establecimiento_id = e.id
    where e.estado = 'aprobado' and e.publicable
      and (p_categoria_id is null or e.categoria_id = p_categoria_id)
      and (p_subcategoria_ids is null or exists (
        select 1 from public.establecimiento_categorias ec
        where ec.establecimiento_id = e.id and ec.subcategoria_id = any(p_subcategoria_ids)))
      and (not coalesce(p_solo_promociones, false) or exists (
        select 1 from public.promociones p
        where p.establecimiento_id = e.id and p.activa and ahora between p.fecha_inicio and p.fecha_fin))
      and (p_radio_metros is null or punto is null
           or extensions.st_dwithin(e.ubicacion, punto, p_radio_metros))
      -- Misma regla que cercly_ugc_privado.visible_fila('establecimiento', ...),
      -- evaluada como antijoin (la función cuesta ~80 µs por fila y aquí puede
      -- haber miles de candidatos). Solo afecta al total y a la paginación: el
      -- RPC público vuelve a aplicar la RLS real sobre cada fila devuelta, y la
      -- suite comprueba que ambas reglas coinciden.
      and (v_admin or e.propietario_id = v_usuario or (
        not exists (select 1 from cercly_ugc_privado.retirados r
                    where r.tipo = 'establecimiento' and r.objetivo_id = e.id)
        and not exists (select 1 from cercly_ugc_privado.retirados r
                    where r.tipo = 'propietario' and r.responsable_id = e.propietario_id)
        and not exists (select 1 from cercly_ugc_privado.bloqueos b
                    where b.usuario_id = v_usuario and b.bloqueado_id = e.propietario_id)))
  ),
  ranking as (
    select f.*, (f.rel * (1 + 0.15 * coalesce(1 / (1 + f.dist / 1000), 0) + 0.10 * f.calidad))::real as punt,
      count(*) over () as total
    from final f
  ),
  pagina as (
    select r.*, row_number() over (order by r.punt desc, r.dist asc nulls last, r.id) as n
    from ranking r
    order by r.punt desc, r.dist asc nulls last, r.id
    limit p_limite offset p_desplazamiento
  )
  -- El fragmento de la descripción solo se calcula para la página devuelta.
  select pg.n, pg.id, pg.rel, pg.punt, pg.dist, pg.tipo,
    case when pg.tipo = 'descripcion' then
      ts_headline('cercly_busqueda.es'::regconfig, pg.descripcion, tsq_total,
        'MaxWords=8, MinWords=3, MaxFragments=1, StartSel="", StopSel="", FragmentDelimiter=" … "')
    else pg.texto end,
    pg.total
  from pagina pg
  order by pg.n;
end $$;

-- Permisos: create or replace conserva los de 20261203120000; se reafirman.
revoke all on function cercly_busqueda.candidatos(text, double precision, double precision,
  integer, uuid, uuid[], boolean, integer, integer) from public, service_role;
grant execute on function cercly_busqueda.candidatos(text, double precision, double precision,
  integer, uuid, uuid[], boolean, integer, integer) to anon, authenticated;

comment on function public.buscar_establecimientos_v2 is
  'Búsqueda v2 por relevancia (texto, productos y servicios, promociones vigentes, '
  'taxonomía, sinónimos y similitud). Distancia y calificación bayesiana solo '
  'complementan. Ver docs/BUSQUEDA_V2.md.';

commit;
