-- Bloque 4. Motor de búsqueda v2: texto completo en español, tolerancia a tildes
-- y errores pequeños, diccionario de sinónimos y relevancia documentada.
--
-- Aditiva: no modifica public.buscar_establecimientos_cercanos (lo usan las
-- versiones distribuidas) ni tablas existentes; solo añade índices parciales.
--
-- Arquitectura (ver docs/BUSQUEDA_V2.md):
--   * public.buscar_establecimientos_v2 es SECURITY INVOKER: la fila final sale de
--     public.establecimientos con su RLS (publicación, retiros y bloqueos UGC).
--   * cercly_busqueda.candidatos es SECURITY DEFINER. Con RLS, PostgreSQL no usa
--     como condición de índice los operadores no leakproof (@@, <%): para anon el
--     plan era un seq scan con visible_fila() por fila. El generador usa los
--     índices GIN solo sobre filas públicas (aprobadas, publicables, promociones
--     vigentes), excluye retiros y bloqueos con la misma regla que visible_fila()
--     (como antijoin), ordena, pagina y devuelve ids y señales de una sola
--     página; la consulta INVOKER vuelve a filtrar esas filas por RLS.
--   * Sin texto, lista en el servidor por distancia (KNN) o por nombre, de modo
--     que la búsqueda sin ubicación ya no depende de las 20 filas que descargaba
--     EstablecimientoPublicoService.listar.
--   * Ningún dato privado se indexa: nombre, descripción, taxonomía y promociones
--     vigentes ya son públicos por RLS.
--   * Los patrocinios no intervienen en la puntuación.

begin;
set local lock_timeout = '5s';

create extension if not exists pg_trgm with schema extensions;
create extension if not exists unaccent with schema extensions;

create schema cercly_busqueda;
comment on schema cercly_busqueda is
  'Motor de búsqueda. No expuesto por la Data API; acceso solo mediante RPC públicos.';
revoke all on schema cercly_busqueda from public;
-- service_role también escribe establecimientos y promociones: las expresiones de
-- los índices se evalúan con los privilegios de quien escribe.
grant usage on schema cercly_busqueda to anon, authenticated, service_role;

-- Normalización ---------------------------------------------------------------

-- Minúsculas, sin tildes ni diéresis (ñ→n), solo [a-z0-9] y espacios simples.
-- unaccent() es STABLE porque el diccionario podría cambiar; con el diccionario
-- fijado explícitamente el resultado es determinista y se marca IMMUTABLE para
-- poder indexarlo (patrón habitual documentado por PostgreSQL).
create function cercly_busqueda.normalizar(p_texto text)
returns text language sql immutable parallel safe set search_path = '' as $$
  select btrim(regexp_replace(
    lower(extensions.unaccent('extensions.unaccent'::regdictionary, coalesce(p_texto, ''))),
    '[^a-z0-9]+', ' ', 'g'));
$$;

-- Configuración de texto completo: español con eliminación de tildes antes del
-- stemmer (hamburguesas/HAMBURGUESAS/hamburguesa -> 'hamburgues').
create text search configuration cercly_busqueda.es (copy = pg_catalog.spanish);
alter text search configuration cercly_busqueda.es
  alter mapping for hword, hword_part, word with extensions.unaccent, spanish_stem;

-- Documento de texto: nombre o título con peso A, descripción con peso C.
create function cercly_busqueda.documento(p_titulo text, p_descripcion text)
returns tsvector language sql immutable parallel safe set search_path = '' as $$
  select setweight(to_tsvector('cercly_busqueda.es'::regconfig, coalesce(p_titulo, '')), 'A')
      || setweight(to_tsvector('cercly_busqueda.es'::regconfig, coalesce(p_descripcion, '')), 'C');
$$;

-- Texto plano normalizado para similitud por trigramas (errores ortográficos).
create function cercly_busqueda.texto(p_titulo text, p_descripcion text)
returns text language sql immutable parallel safe set search_path = '' as $$
  select cercly_busqueda.normalizar(coalesce(p_titulo, '') || ' ' || coalesce(p_descripcion, ''));
$$;

-- Fracción de partes de la consulta presentes en un vector (0..1).
create function cercly_busqueda.cobertura(p_vector tsvector, p_partes tsquery[])
returns real language sql immutable parallel safe set search_path = '' as $$
  select coalesce(avg((p_vector @@ t)::int), 0)::real from unnest(p_partes) t;
$$;

-- Índices parciales: solo lo que la búsqueda pública puede devolver.
create index establecimientos_busqueda_fts_idx on public.establecimientos
  using gin (cercly_busqueda.documento(nombre::text, descripcion::text))
  where estado = 'aprobado' and publicable;
create index establecimientos_busqueda_trgm_idx on public.establecimientos
  using gin (cercly_busqueda.texto(nombre::text, descripcion::text) extensions.gin_trgm_ops)
  where estado = 'aprobado' and publicable;
-- Listado sin texto ni ubicación: orden por nombre leído del índice.
create index establecimientos_publicos_nombre_idx on public.establecimientos (nombre, id)
  where estado = 'aprobado' and publicable;
create index promociones_busqueda_fts_idx on public.promociones
  using gin (cercly_busqueda.documento(titulo::text, descripcion::text))
  where activa;

-- Diccionario de sinónimos -----------------------------------------------------

-- Una expresión de búsqueda puede apuntar a:
--   * una subcategoría que por definición la ofrece ('directa', p. ej. medicinas →
--     Farmacias), o que solo podría ofrecerla ('relacionada', p. ej. hamburguesa →
--     Comida rápida: no afirma que el negocio la venda);
--   * un término de expansión ('expansion') que se busca también en el texto.
create table cercly_busqueda.sinonimos (
  id bigint generated always as identity primary key,
  expresion text not null check (char_length(btrim(expresion)) between 2 and 60),
  expresion_norm text generated always as (cercly_busqueda.normalizar(expresion)) stored,
  patron tsquery generated always as
    (plainto_tsquery('cercly_busqueda.es'::regconfig, expresion)) stored,
  relacion text not null check (relacion in ('directa', 'relacionada', 'expansion')),
  subcategoria_slug varchar(100)
    references public.subcategorias(slug) on update cascade on delete cascade,
  termino text check (termino is null or char_length(btrim(termino)) between 2 and 60),
  activo boolean not null default true,
  check ((relacion = 'expansion') = (termino is not null)),
  check ((relacion = 'expansion') = (subcategoria_slug is null))
);
create unique index sinonimos_unicos_idx on cercly_busqueda.sinonimos
  (expresion_norm, relacion, coalesce(subcategoria_slug, ''), coalesce(cercly_busqueda.normalizar(termino), ''));
comment on table cercly_busqueda.sinonimos is
  'Sinónimos y términos regionales mantenidos por migración. Solo datos públicos.';

-- Palabras que no aportan relevancia («pizza barata» no afirma precios).
create table cercly_busqueda.terminos_ignorados (
  termino text primary key check (termino = cercly_busqueda.normalizar(termino))
);
insert into cercly_busqueda.terminos_ignorados(termino) values
  ('barato'), ('barata'), ('baratos'), ('baratas'), ('economico'), ('economica'),
  ('cerca'), ('cercano'), ('cercana'), ('aqui'), ('donde'), ('bueno'), ('buena'),
  ('buenos'), ('buenas'), ('mejor'), ('mejores'), ('rico'), ('rica'), ('quiero'),
  ('necesito'), ('busco'), ('buscar'), ('comprar'), ('venden'), ('vende'), ('lugar'),
  ('sitio'), ('local'), ('tienda'), ('negocio');

alter table cercly_busqueda.sinonimos enable row level security;
alter table cercly_busqueda.terminos_ignorados enable row level security;
revoke all on all tables in schema cercly_busqueda from public, anon, authenticated, service_role;

-- Semilla: los nombres de las 57 subcategorías y 14 categorías se usan
-- dinámicamente desde la taxonomía; aquí solo términos adicionales.
insert into cercly_busqueda.sinonimos(expresion, relacion, subcategoria_slug, termino)
select s.expresion, s.relacion,
       case when s.relacion = 'expansion' then null else s.destino end,
       case when s.relacion = 'expansion' then s.destino end
from (values
  -- Comida y bebidas
  ('hamburguesa', 'relacionada', 'comida-rapida'),
  ('hamburguesa', 'expansion', 'hamburguesería'),
  ('hamburguesería', 'directa', 'comida-rapida'),
  ('hamburguesería', 'expansion', 'hamburguesa'),
  ('burger', 'expansion', 'hamburguesa'),
  ('pizza', 'relacionada', 'comida-rapida'),
  ('pizza', 'relacionada', 'restaurantes'),
  ('pizza', 'expansion', 'pizzería'),
  ('pizzería', 'relacionada', 'restaurantes'),
  ('pizzería', 'relacionada', 'comida-rapida'),
  ('pizzería', 'expansion', 'pizza'),
  ('salchipapa', 'relacionada', 'comida-rapida'),
  ('papas fritas', 'relacionada', 'comida-rapida'),
  ('alitas', 'relacionada', 'comida-rapida'),
  ('hot dog', 'relacionada', 'comida-rapida'),
  ('pollo', 'relacionada', 'restaurantes'),
  ('pollo asado', 'relacionada', 'restaurantes'),
  ('broaster', 'relacionada', 'comida-rapida'),
  ('encebollado', 'relacionada', 'restaurantes'),
  ('hornado', 'relacionada', 'restaurantes'),
  ('fritada', 'relacionada', 'restaurantes'),
  ('ceviche', 'relacionada', 'restaurantes'),
  ('chifa', 'relacionada', 'restaurantes'),
  ('chifa', 'expansion', 'chaulafán'),
  ('comida china', 'relacionada', 'restaurantes'),
  ('comida china', 'expansion', 'chifa'),
  ('almuerzo', 'directa', 'restaurantes'),
  ('merienda', 'directa', 'restaurantes'),
  ('desayuno', 'relacionada', 'cafeterias'),
  ('desayuno', 'relacionada', 'restaurantes'),
  ('comida', 'relacionada', 'restaurantes'),
  ('comer', 'relacionada', 'restaurantes'),
  ('café', 'directa', 'cafeterias'),
  ('pan', 'directa', 'panaderias'),
  ('pasteles', 'directa', 'panaderias'),
  ('torta', 'relacionada', 'panaderias'),
  ('helado', 'directa', 'heladerias-postres'),
  ('postre', 'directa', 'heladerias-postres'),
  ('cerveza', 'directa', 'bares-bebidas'),
  ('trago', 'directa', 'bares-bebidas'),
  ('bar', 'directa', 'bares-bebidas'),
  ('discoteca', 'relacionada', 'bares-bebidas'),
  ('bebidas', 'relacionada', 'bares-bebidas'),
  -- Tiendas
  ('víveres', 'directa', 'tiendas-barrio'),
  ('abarrotes', 'directa', 'tiendas-barrio'),
  ('víveres', 'directa', 'minimarkets'),
  ('minimarket', 'directa', 'minimarkets'),
  ('micromercado', 'directa', 'minimarkets'),
  ('flores', 'directa', 'floristerias'),
  ('mall', 'directa', 'centros-comerciales-grandes-almacenes'),
  -- Moda
  ('zapatos', 'directa', 'calzado'),
  ('zapatillas', 'directa', 'calzado'),
  ('camisa', 'relacionada', 'ropa'),
  ('pantalón', 'relacionada', 'ropa'),
  ('jean', 'relacionada', 'ropa'),
  ('joyas', 'directa', 'joyeria-accesorios'),
  ('reloj', 'relacionada', 'joyeria-accesorios'),
  -- Belleza
  ('cortarme el pelo', 'directa', 'peluquerias'),
  ('cortarme el pelo', 'directa', 'barberias'),
  ('corte de pelo', 'directa', 'peluquerias'),
  ('corte de pelo', 'directa', 'barberias'),
  ('corte de cabello', 'directa', 'peluquerias'),
  ('corte de cabello', 'directa', 'barberias'),
  ('peluquero', 'directa', 'peluquerias'),
  ('barbero', 'directa', 'barberias'),
  ('barba', 'directa', 'barberias'),
  ('afeitado', 'directa', 'barberias'),
  ('degradado', 'directa', 'barberias'),
  ('manicure', 'directa', 'salones-belleza'),
  ('uñas', 'directa', 'salones-belleza'),
  ('maquillaje', 'relacionada', 'salones-belleza'),
  ('maquillaje', 'relacionada', 'cosmeticos'),
  ('spa', 'relacionada', 'salones-belleza'),
  ('lavar ropa', 'directa', 'lavanderias'),
  -- Tecnología
  ('celular', 'directa', 'telefonia-movil'),
  ('teléfono', 'directa', 'telefonia-movil'),
  ('smartphone', 'directa', 'telefonia-movil'),
  ('recargas', 'relacionada', 'telefonia-movil'),
  ('arreglar celular', 'directa', 'reparacion-electronica'),
  ('arreglar celular', 'relacionada', 'telefonia-movil'),
  ('reparación de celulares', 'directa', 'reparacion-electronica'),
  ('reparación de celulares', 'relacionada', 'telefonia-movil'),
  ('servicio técnico', 'directa', 'reparacion-electronica'),
  ('servicio técnico', 'relacionada', 'computacion'),
  ('reparar', 'relacionada', 'reparacion-electronica'),
  ('computadora', 'directa', 'computacion'),
  ('laptop', 'directa', 'computacion'),
  ('impresora', 'relacionada', 'computacion'),
  ('cabinas de internet', 'relacionada', 'computacion'),
  ('cabinas de internet', 'expansion', 'cabinas'),
  ('cibercafé', 'relacionada', 'computacion'),
  ('cibercafé', 'expansion', 'cabinas'),
  ('videojuegos', 'relacionada', 'electronica'),
  ('videojuegos', 'relacionada', 'entretenimiento'),
  ('videojuegos', 'expansion', 'gamer'),
  ('videojuegos', 'expansion', 'consolas'),
  ('tienda gamer', 'relacionada', 'electronica'),
  ('tienda gamer', 'expansion', 'videojuegos'),
  ('gamer', 'expansion', 'videojuegos'),
  ('consola', 'relacionada', 'electronica'),
  ('consola', 'expansion', 'videojuegos'),
  ('televisor', 'relacionada', 'electronica'),
  -- Automotriz
  ('mecánico', 'directa', 'talleres-automotrices'),
  ('taller', 'relacionada', 'talleres-automotrices'),
  ('llantas', 'relacionada', 'talleres-automotrices'),
  ('vulcanizadora', 'directa', 'talleres-automotrices'),
  ('lavar carro', 'directa', 'lavado-vehiculos'),
  ('lavado de autos', 'directa', 'lavado-vehiculos'),
  ('lubricadora', 'relacionada', 'talleres-automotrices'),
  ('taxi', 'directa', 'transporte-movilidad'),
  -- Hogar
  ('herramientas', 'directa', 'ferreterias'),
  ('pintura', 'relacionada', 'ferreterias'),
  ('cemento', 'directa', 'materiales-construccion'),
  ('plomero', 'directa', 'servicios-hogar'),
  ('electricista', 'directa', 'servicios-hogar'),
  ('muebles', 'directa', 'muebles-decoracion'),
  -- Salud
  ('medicinas', 'directa', 'farmacias'),
  ('medicamentos', 'directa', 'farmacias'),
  ('remedios', 'directa', 'farmacias'),
  ('pastillas', 'directa', 'farmacias'),
  ('botica', 'directa', 'farmacias'),
  ('médico', 'directa', 'clinicas-consultorios'),
  ('doctor', 'directa', 'clinicas-consultorios'),
  ('dentista', 'directa', 'clinicas-consultorios'),
  ('odontólogo', 'directa', 'clinicas-consultorios'),
  ('examen de sangre', 'directa', 'laboratorios'),
  ('lentes', 'directa', 'opticas'),
  ('gafas', 'directa', 'opticas'),
  ('masajes', 'directa', 'bienestar-terapias'),
  -- Educación
  ('copias', 'directa', 'papelerias'),
  ('impresiones', 'directa', 'papelerias'),
  ('cuadernos', 'directa', 'papelerias'),
  ('útiles escolares', 'directa', 'papelerias'),
  ('libros', 'directa', 'librerias'),
  ('juguetes', 'directa', 'jugueterias'),
  -- Mascotas y agro
  ('veterinario', 'directa', 'veterinarias'),
  ('perro', 'relacionada', 'veterinarias'),
  ('perro', 'relacionada', 'tiendas-mascotas'),
  ('gato', 'relacionada', 'veterinarias'),
  ('gato', 'relacionada', 'tiendas-mascotas'),
  ('balanceado', 'directa', 'tiendas-mascotas'),
  ('balanceado', 'relacionada', 'insumos-agropecuarios'),
  ('semillas', 'directa', 'insumos-agropecuarios'),
  -- Entretenimiento y turismo
  ('hotel', 'directa', 'alojamiento'),
  ('hostal', 'directa', 'alojamiento'),
  ('hospedaje', 'directa', 'alojamiento'),
  ('agencia de viajes', 'directa', 'turismo-viajes'),
  ('gimnasio', 'directa', 'deportes'),
  ('gym', 'directa', 'deportes'),
  -- Servicios
  ('banco', 'directa', 'servicios-financieros'),
  ('cooperativa', 'directa', 'servicios-financieros'),
  ('cajero', 'relacionada', 'servicios-financieros'),
  ('costurera', 'directa', 'costura-confeccion'),
  ('sastre', 'directa', 'costura-confeccion'),
  ('cerrajero', 'directa', 'cerrajeria'),
  ('copia de llaves', 'directa', 'cerrajeria'),
  ('fotógrafo', 'directa', 'fotografia'),
  ('fotos', 'relacionada', 'fotografia')
) as s(expresion, relacion, destino);

-- Análisis de la consulta ---------------------------------------------------

create type cercly_busqueda.consulta as (
  texto text,             -- normalizada, máx. 100 caracteres
  palabras text[],        -- útiles (sin vacías ni ignoradas), máx. 8
  partes tsquery[],       -- una por palabra útil (con plural→singular y prefijo)
  tsq tsquery,            -- OR de las partes
  vector tsvector         -- la consulta como documento, para casar frases del diccionario
);

create function cercly_busqueda.analizar(p_texto text)
returns cercly_busqueda.consulta
language plpgsql stable set search_path = '' as $$
declare
  r cercly_busqueda.consulta;
  w text;
  v text;
  variantes text[];
  parte tsquery;
  todas text[] := '{}';
begin
  r.texto := left(cercly_busqueda.normalizar(p_texto), 100);
  r.palabras := '{}';
  r.partes := '{}';
  if r.texto = '' then return r; end if;
  foreach w in array regexp_split_to_array(r.texto, ' ') loop
    exit when cardinality(r.palabras) >= 8;
    continue when w = '' or w = any(r.palabras)
      or exists (select 1 from cercly_busqueda.terminos_ignorados i where i.termino = w);
    -- Plural español regular: también la forma singular («celulares» → «celular»).
    variantes := array[w];
    if char_length(w) >= 5 and w like '%es' then variantes := variantes || left(w, -2); end if;
    if char_length(w) >= 4 and w like '%s' then variantes := variantes || left(w, -1); end if;
    parte := null;
    foreach v in array variantes loop
      -- Las palabras vacías (stopwords) no aportan partes.
      continue when to_tsvector('cercly_busqueda.es'::regconfig, v) = ''::tsvector;
      -- v solo contiene [a-z0-9]: no puede alterar la sintaxis de tsquery.
      -- Prefijo (búsqueda mientras se escribe) solo desde 5 letras: con raíces
      -- cortas casaba palabras ajenas («pelo» → 'pel:*' → «peluquería»).
      parte := coalesce(parte || to_tsquery('cercly_busqueda.es'::regconfig,
                 v || case when char_length(v) >= 5 then ':*' else '' end),
               to_tsquery('cercly_busqueda.es'::regconfig,
                 v || case when char_length(v) >= 5 then ':*' else '' end));
      todas := todas || v;
    end loop;
    continue when parte is null;
    r.palabras := r.palabras || w;
    r.partes := r.partes || parte;
    r.tsq := case when r.tsq is null then parte else r.tsq || parte end;
  end loop;
  r.vector := to_tsvector('cercly_busqueda.es'::regconfig, array_to_string(todas, ' '));
  return r;
end $$;

-- Grado (0..1) en que la consulta contiene una expresión del diccionario o un
-- nombre de la taxonomía: todos sus lexemas (frases, plurales), prefijo al
-- escribir (≥4 letras) o similitud por trigramas para errores pequeños.
create function cercly_busqueda.grado_expresion(
  p_consulta cercly_busqueda.consulta, p_expresion_norm text, p_patron tsquery)
returns real language sql stable set search_path = '' as $$
  select case
    when numnode(p_patron) > 0 and p_consulta.vector @@ p_patron then 1.0::real
    when position(' ' in p_expresion_norm) = 0 then coalesce((
      select max(case
        when char_length(w) >= 4 and p_expresion_norm like w || '%' then 0.9
        when char_length(w) >= 4
             and extensions.similarity(w, p_expresion_norm) >= 0.55
          then extensions.similarity(w, p_expresion_norm)
        else 0 end)::real
      from unnest(p_consulta.palabras) w), 0)
    else 0::real
  end;
$$;

-- Generador de candidatos -----------------------------------------------------
--
-- Ponderaciones de relevancia (0..1). Se toma la mejor señal por negocio y se
-- suma +0,03 por cada tipo de señal adicional (máx. +0,09):
--   nombre igual a la consulta ............................ 1,00
--   palabras de la consulta en el nombre .................. 0,50 + 0,40 × cobertura
--   título de promoción vigente ........................... 0,40 + 0,35 × cobertura
--   descripción del negocio o de una promoción vigente .... 0,30 + 0,30 × cobertura
--   (cobertura = fracción de palabras útiles de la consulta presentes; con todas
--    presentes: nombre 0,90, promoción 0,75, descripción 0,60)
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
create function cercly_busqueda.candidatos(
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
        and cercly_busqueda.documento(e.nombre::text, e.descripcion::text) @@ u.parte);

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

-- RPC públicos -----------------------------------------------------------------

create function public.buscar_establecimientos_v2(
  p_busqueda text default null,
  p_latitud double precision default null,
  p_longitud double precision default null,
  p_radio_metros integer default null,
  p_categoria_id uuid default null,
  p_subcategoria_ids uuid[] default null,
  p_solo_promociones boolean default false,
  p_limite integer default 20,
  p_desplazamiento integer default 0
)
returns table (
  id uuid,
  nombre varchar,
  descripcion varchar,
  direccion varchar,
  latitud double precision,
  longitud double precision,
  telefono_publico varchar,
  zona_horaria varchar,
  categoria_id uuid,
  ciudad varchar,
  provincia varchar,
  pais_codigo char(2),
  distancia_metros double precision,
  tiene_promociones boolean,
  calificacion_total integer,
  calificacion_promedio numeric,
  relevancia real,
  puntuacion real,
  coincidencia_tipo text,
  coincidencia_texto text,
  total_resultados bigint
)
language plpgsql stable security invoker
set search_path = ''
-- Tras 5 llamadas, PL/pgSQL puede reutilizar un plan genérico. Medido en local
-- (20 000 fichas): «hamburguesas» pasó de 35 a 560 ms en la sexta llamada de la
-- sesión. Planificar con los valores reales cuesta menos de 1 ms.
set plan_cache_mode = 'force_custom_plan'
as $$
declare
  ahora timestamptz := now();
begin
  if (p_latitud is null) <> (p_longitud is null) then
    raise exception 'Latitud y longitud deben indicarse juntas' using errcode = '22023';
  end if;
  if p_latitud is not null and (p_latitud not between -90 and 90 or p_longitud not between -180 and 180) then
    raise exception 'Coordenadas fuera de rango' using errcode = '22023';
  end if;
  if p_radio_metros is not null and (p_latitud is null or p_radio_metros not between 1 and 50000) then
    raise exception 'El radio requiere ubicación y debe estar entre 1 y 50000 metros' using errcode = '22023';
  end if;
  if p_limite is null or p_limite not between 1 and 50 then
    raise exception 'El límite debe estar entre 1 y 50' using errcode = '22023';
  end if;
  if p_desplazamiento is null or p_desplazamiento not between 0 and 1000 then
    raise exception 'El desplazamiento debe estar entre 0 y 1000' using errcode = '22023';
  end if;

  return query
  select e.id, e.nombre, e.descripcion, e.direccion, e.latitud, e.longitud,
    e.telefono_publico, e.zona_horaria, e.categoria_id, e.ciudad, e.provincia, e.pais_codigo,
    c.distancia_metros,
    exists (select 1 from public.promociones p where p.establecimiento_id = e.id
            and p.activa and ahora between p.fecha_inicio and p.fecha_fin),
    r.total, r.promedio, c.relevancia, c.puntuacion, c.coincidencia_tipo, c.coincidencia_texto,
    c.total_resultados
  from cercly_busqueda.candidatos(left(p_busqueda, 400), p_latitud, p_longitud, p_radio_metros,
         p_categoria_id, p_subcategoria_ids, p_solo_promociones, p_limite, p_desplazamiento) c
  -- RLS de establecimientos (publicación, retiros, bloqueos) sobre cada fila.
  join public.establecimientos e on e.id = c.establecimiento_id
  left join public.resumen_calificaciones r on r.establecimiento_id = e.id
  where e.estado = 'aprobado' and e.publicable
  order by c.orden;
end $$;

comment on function public.buscar_establecimientos_v2 is
  'Búsqueda v2 por relevancia (texto, promociones vigentes, taxonomía, sinónimos y '
  'similitud). Distancia y calificación bayesiana solo complementan. Ver docs/BUSQUEDA_V2.md.';

-- Sugerencias: solo términos del diccionario y nombres de la taxonomía, nunca
-- nombres de negocios (evita exponer fichas retiradas o bloqueadas).
create function public.sugerencias_busqueda(p_prefijo text, p_limite integer default 8)
returns table (sugerencia text, tipo text)
language sql stable security definer set search_path = '' as $$
  with q as (select left(cercly_busqueda.normalizar(left(p_prefijo, 200)), 60) as t),
  opciones as (
    select s.nombre::text as sugerencia, 'subcategoria'::text as tipo,
           cercly_busqueda.normalizar(s.nombre) as norm
    from public.subcategorias s where s.activa
    union
    select k.nombre::text, 'categoria', cercly_busqueda.normalizar(k.nombre)
    from public.categorias k where k.activa
    union
    select d.expresion, 'termino', d.expresion_norm
    from cercly_busqueda.sinonimos d where d.activo and d.relacion <> 'expansion'
  )
  select distinct on (o.norm) o.sugerencia, o.tipo
  from opciones o, q
  where char_length(q.t) >= 2
    and (o.norm like q.t || '%' or o.norm like '% ' || q.t || '%'
         or extensions.similarity(o.norm, q.t) >= 0.3)
  order by o.norm,
    (o.norm like q.t || '%') desc, extensions.similarity(o.norm, q.t) desc
  limit greatest(1, least(coalesce(p_limite, 8), 20));
$$;

-- Permisos -------------------------------------------------------------------
revoke all on all functions in schema cercly_busqueda from public, anon, authenticated, service_role;
-- Funciones puras de los índices: quien inserta o edita una ficha o una
-- promoción las evalúa con sus propios privilegios. Sin este permiso, toda
-- escritura de clientes sobre esas tablas fallaría.
grant execute on function cercly_busqueda.normalizar(text),
  cercly_busqueda.documento(text, text), cercly_busqueda.texto(text, text)
  to anon, authenticated, service_role;
-- Invocada por el RPC INVOKER con el rol del cliente.
grant execute on function cercly_busqueda.candidatos(text, double precision, double precision,
  integer, uuid, uuid[], boolean, integer, integer) to anon, authenticated;
revoke all on function public.buscar_establecimientos_v2(text, double precision, double precision,
  integer, uuid, uuid[], boolean, integer, integer) from public, anon, authenticated, service_role;
grant execute on function public.buscar_establecimientos_v2(text, double precision, double precision,
  integer, uuid, uuid[], boolean, integer, integer) to anon, authenticated;
revoke all on function public.sugerencias_busqueda(text, integer) from public, anon, authenticated, service_role;
grant execute on function public.sugerencias_busqueda(text, integer) to anon, authenticated;

commit;
