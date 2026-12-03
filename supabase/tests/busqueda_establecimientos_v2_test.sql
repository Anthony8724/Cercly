-- Motor de búsqueda v2 (Bloque 4). Solo base local desechable con datos
-- SINTÉTICOS (dominio cercly.test): los nombres de negocios son inventados y no
-- corresponden a establecimientos reales. Nunca ejecutar en un proyecto alojado.
begin;
set local search_path = public, extensions;
select no_plan();

-- Aísla la suite de otras fichas públicas (p. ej. el fixture OSM de Tulcán que
-- carga el harness): se ocultan dentro de esta transacción, que se revierte.
set local session_replication_role = replica;
update public.establecimientos set publicable = false where publicable;
set local session_replication_role = origin;

-- Semilla sintética -------------------------------------------------------
insert into auth.users(id, email, raw_user_meta_data) values
 ('bb100000-0000-0000-0000-000000000001', 'bus-owner@cercly.test', '{}'),
 ('bb100000-0000-0000-0000-000000000002', 'bus-user@cercly.test', '{}'),
 ('bb100000-0000-0000-0000-000000000003', 'bus-bloqueado@cercly.test', '{}');
insert into auth.sessions(id, user_id, created_at) select id, id, now() from auth.users where email like 'bus-%@cercly.test';
insert into public.usuarios(id, nombre) select id, 'Persona búsqueda' from auth.users
 where email like 'bus-%@cercly.test' on conflict (id) do nothing;
insert into cercly_ugc_privado.bloqueos(usuario_id, bloqueado_id, referencia)
values ('bb100000-0000-0000-0000-000000000002', 'bb100000-0000-0000-0000-000000000003', 'prueba');

create function pg_temp.bid(n int) returns uuid language sql immutable as
$$ select ('bb200000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;

create function pg_temp.negocio(n int, p_nombre text, p_desc text, p_sub text,
  p_lat double precision default 0.8120, p_lon double precision default -77.7170,
  p_estado text default 'aprobado', p_owner int default 1) returns void language plpgsql as $$
declare sub record;
begin
  select s.id, s.categoria_id into sub from public.subcategorias s where s.slug = p_sub;
  insert into public.establecimientos(id, propietario_id, categoria_id, nombre, descripcion, direccion,
    latitud, longitud, estado, publicable, ciudad, pais_codigo)
  values (pg_temp.bid(n), ('bb100000-0000-0000-0000-' || lpad(p_owner::text, 12, '0'))::uuid,
    sub.categoria_id, p_nombre, p_desc, 'Dirección sintética', p_lat, p_lon,
    p_estado::public.estado_establecimiento, p_estado = 'aprobado',
    case when p_lat < 0 then 'Quito' else 'Tulcán' end, 'EC');
  insert into public.establecimiento_categorias(establecimiento_id, subcategoria_id, es_principal)
  values (pg_temp.bid(n), sub.id, true);
end $$;

select pg_temp.negocio(1,  'El Rincón del Sabor', 'Almuerzos, hamburguesas artesanales y jugos naturales', 'restaurantes', 0.8125, -77.7175);
select pg_temp.negocio(2,  'Burger House Norte', 'Hamburguesas a la parrilla y salchipapas', 'comida-rapida', 0.8300, -77.7300);
select pg_temp.negocio(3,  'Hamburguesería Don Pepe', '', 'comida-rapida', 0.8200, -77.7200);
select pg_temp.negocio(4,  'Restaurante La Casona', 'Platos típicos y encebollado los domingos', 'restaurantes');
select pg_temp.negocio(5,  'Farmacia San José', 'Atención las 24 horas', 'farmacias', 0.8121, -77.7171);
select pg_temp.negocio(6,  'Botica Popular', 'Medicamentos genéricos y de marca', 'farmacias');
select pg_temp.negocio(7,  'Barbería El Estilo', 'Cortes clásicos y modernos', 'barberias');
select pg_temp.negocio(8,  'Peluquería Glamour', 'Tintes y peinados', 'peluquerias');
select pg_temp.negocio(9,  'TecnoCell', 'Servicio técnico de celulares y tablets', 'reparacion-electronica');
select pg_temp.negocio(10, 'Celulares Andinos', 'Venta de celulares y accesorios', 'telefonia-movil');
select pg_temp.negocio(11, 'Game Zone', 'Tienda gamer: videojuegos, consolas y accesorios', 'electronica');
select pg_temp.negocio(12, 'Pizzería Napoli', 'Pizza al horno de leña', 'restaurantes');
select pg_temp.negocio(13, 'Chifa Dragón Dorado', 'Chaulafán, tallarín y wantán', 'restaurantes');
select pg_temp.negocio(14, 'Comidas Rápidas El Paso', 'Papas y alitas', 'comida-rapida', 0.8119, -77.7169);
select pg_temp.negocio(15, 'Minimarket La Esquina', 'Víveres y bebidas', 'minimarkets');
select pg_temp.negocio(16, 'Restaurante Lejano', 'Hamburguesas y pollo', 'restaurantes', -0.1800, -78.4700);
select pg_temp.negocio(17, 'Hamburguesas Pendientes', 'Hamburguesas', 'comida-rapida', 0.8120, -77.7170, 'pendiente');
select pg_temp.negocio(18, 'Hamburguesas Retiradas', 'Hamburguesas', 'comida-rapida');
select pg_temp.negocio(19, 'Hamburguesas Bloqueadas', 'Hamburguesas', 'comida-rapida', 0.8120, -77.7170, 'aprobado', 3);
select pg_temp.negocio(20, 'Café Central', 'Café de altura', 'cafeterias');
select pg_temp.negocio(21, 'Farmacia Excelente', 'Medicinas', 'farmacias', 0.8120, -77.7170);
insert into cercly_ugc_privado.retirados(tipo, objetivo_id) values ('establecimiento', pg_temp.bid(18));

insert into public.promociones(id, establecimiento_id, titulo, descripcion, fecha_inicio, fecha_fin, activa) values
 ('bb300000-0000-0000-0000-000000000001', pg_temp.bid(14), '2x1 en hamburguesas los martes', 'Solo en local', now() - interval '1 day', now() + interval '7 days', true),
 ('bb300000-0000-0000-0000-000000000002', pg_temp.bid(20), 'Hamburguesa gratis', 'Promoción terminada', now() - interval '10 days', now() - interval '1 day', true),
 ('bb300000-0000-0000-0000-000000000003', pg_temp.bid(4),  'Hamburguesa inactiva', 'Desactivada', now() - interval '1 day', now() + interval '7 days', false);

-- Valoraciones sintéticas: Farmacia Excelente con muchas 5 estrellas (no debe
-- aparecer por «hamburguesas»); Burger House una sola de 5; Rincón muchas de 4-5.
insert into auth.users(id, email) select ('bb400000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
  'bus-rater-' || i || '@cercly.test' from generate_series(1, 30) i;
insert into cercly_calificaciones_privado.calificaciones(establecimiento_id, usuario_id, estrellas)
select pg_temp.bid(21), ('bb400000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 5 from generate_series(1, 30) i;
insert into cercly_calificaciones_privado.calificaciones(establecimiento_id, usuario_id, estrellas)
values (pg_temp.bid(2), 'bb400000-0000-0000-0000-000000000001', 5);
insert into cercly_calificaciones_privado.calificaciones(establecimiento_id, usuario_id, estrellas)
select pg_temp.bid(1), ('bb400000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, 4 + (i % 2) from generate_series(1, 20) i;

create function pg_temp.como(p_usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_usuario, 'session_id', p_usuario, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_usuario::text, true);
end $$;
grant execute on function pg_temp.como(uuid), pg_temp.bid(int) to anon, authenticated;

-- Ayudas: ids en orden y tipos de coincidencia (usuario sintético 2 por defecto).
create function pg_temp.ids(p_q text, p_lat double precision default 0.8120,
  p_lon double precision default -77.7170) returns uuid[] language sql as $$
  select coalesce(array_agg(r.id order by r.puntuacion desc nulls last, r.distancia_metros, r.id), '{}')
  from public.buscar_establecimientos_v2(p_q, p_lat, p_lon, null, null, null, false, 50, 0) r $$;
create function pg_temp.fila(p_q text, p_id uuid) returns record language sql as $$
  select (r.coincidencia_tipo, r.coincidencia_texto, r.puntuacion)
  from public.buscar_establecimientos_v2(p_q, null, null, null, null, null, false, 50, 0) r where r.id = p_id $$;
grant execute on function pg_temp.ids(text, double precision, double precision), pg_temp.fila(text, uuid) to anon, authenticated;

-- Catálogo y permisos ---------------------------------------------------------
select is((select extnamespace::regnamespace::text from pg_extension where extname = 'pg_trgm'), 'extensions', 'pg_trgm en el esquema extensions');
select is((select extnamespace::regnamespace::text from pg_extension where extname = 'unaccent'), 'extensions', 'unaccent en el esquema extensions');
select ok(not (select prosecdef from pg_proc where oid = 'public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)'::regprocedure),
  'buscar_establecimientos_v2 es SECURITY INVOKER (hereda RLS UGC)');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where (n.nspname = 'cercly_busqueda' or p.proname = 'sugerencias_busqueda') and p.prosecdef
    and not exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')), 0,
  'toda función SECURITY DEFINER del buscador fija search_path vacío');
select ok((select bool_and(p.proconfig @> array['plan_cache_mode=force_custom_plan']) from pg_proc p
  where p.oid in ('cercly_busqueda.candidatos(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)'::regprocedure,
                  'public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)'::regprocedure)),
  'el buscador nunca reutiliza un plan genérico');
select ok(not has_table_privilege('anon', 'cercly_busqueda.sinonimos', 'select'), 'anon no lee el diccionario directamente');
select ok(not has_table_privilege('authenticated', 'cercly_busqueda.sinonimos', 'insert'), 'clientes no escriben el diccionario');
select ok(not has_function_privilege('anon', 'cercly_busqueda.analizar(text)', 'execute'), 'analizador interno no invocable por anon');
select ok(has_function_privilege('authenticated', 'cercly_busqueda.documento(text,text)', 'execute')
  and has_function_privilege('service_role', 'cercly_busqueda.texto(text,text)', 'execute'),
  'quien escribe fichas y promociones puede evaluar las expresiones de los índices');
select ok(has_function_privilege('anon', 'public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)', 'execute')
  and not has_function_privilege('service_role', 'public.buscar_establecimientos_v2(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)', 'execute'),
  'v2 para anon y authenticated, no para service_role');
select ok(pg_get_functiondef('cercly_busqueda.candidatos(text,double precision,double precision,integer,uuid,uuid[],boolean,integer,integer)'::regprocedure) !~* 'destacad|patrocin',
  'la puntuación orgánica no consulta patrocinios');
select ok(exists (select 1 from pg_proc where oid = 'public.buscar_establecimientos_cercanos(double precision,double precision,integer,uuid,uuid[],boolean,text,integer,integer)'::regprocedure and not prosecdef),
  'el RPC antiguo se conserva para las versiones distribuidas');
select ok(pg_get_functiondef('public.buscar_establecimientos_cercanos(double precision,double precision,integer,uuid,uuid[],boolean,text,integer,integer)'::regprocedure) !~ 'cercly_busqueda',
  'el RPC antiguo no depende del motor nuevo');
select is((select count(*)::int from pg_indexes where indexname in
  ('establecimientos_busqueda_fts_idx', 'establecimientos_busqueda_trgm_idx', 'promociones_busqueda_fts_idx',
   'establecimientos_publicos_nombre_idx')), 4, 'índices parciales del buscador creados');

-- Relevancia (usuario sintético autenticado) ------------------------------------
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');

select is((pg_temp.ids(q))[1], pg_temp.bid(3), 'nombre primero para «' || q || '»')
from unnest(array['hamburguesas', 'Hamburguesa', 'HAMBURGUESAS', 'Hamburgesa', 'Amburguesa',
  'Hamburguesería', 'Hamburgueseria', '  hamburguesas  ']) q;
select ok(pg_temp.ids(q) @> array[pg_temp.bid(1), pg_temp.bid(2), pg_temp.bid(14)],
  'productos en descripción y promoción vigente para «' || q || '»')
from unnest(array['hamburguesas', 'Hamburguesa', 'HAMBURGUESAS', 'Hamburgesa', 'Amburguesa']) q;
select ok(not (pg_temp.ids('hamburguesas') && array[pg_temp.bid(5), pg_temp.bid(21)]),
  'una farmacia cercana y mejor valorada no aparece por «hamburguesas»');
select ok(not (pg_temp.ids('hamburguesas') && array[pg_temp.bid(17), pg_temp.bid(18), pg_temp.bid(19)]),
  'sin fichas pendientes, retiradas ni de responsables bloqueados');
select is((pg_temp.ids(q))[1], pg_temp.bid(12), 'pizzería primero para «' || q || '»')
from unnest(array['pizza', 'Pizzería', 'pizzeria', 'pizeria', 'pizza barata']) q;
select is((pg_temp.ids('comida rápida'))[1], pg_temp.bid(14), 'nombre «Comidas Rápidas» primero');
select ok(pg_temp.ids('comida rápida') @> array[pg_temp.bid(2), pg_temp.bid(3)], 'subcategoría Comida rápida incluida');
select is((select array_agg(x order by x) from unnest((pg_temp.ids('cortarme el pelo'))[1:2]) x),
  (select array_agg(x order by x) from unnest(array[pg_temp.bid(7), pg_temp.bid(8)]) x), '«cortarme el pelo» → barbería y peluquería');
select is((pg_temp.ids(q))[1], pg_temp.bid(7), 'barbería primero para «' || q || '»') from unnest(array['barbería', 'barberia', 'barbero']) q;
select is((pg_temp.ids(q))[1], pg_temp.bid(9), 'servicio técnico primero para «' || q || '»')
from unnest(array['reparación de celulares', 'arreglar mi celular', 'servicio técnico']) q;
select is((pg_temp.ids(q))[1], pg_temp.bid(11), 'tienda de videojuegos primero para «' || q || '»') from unnest(array['videojuegos', 'tienda gamer', 'consolas']) q;
select is((select array_agg(x order by x) from unnest(pg_temp.ids(q)) x),
  (select array_agg(x order by x) from unnest(array[pg_temp.bid(5), pg_temp.bid(6), pg_temp.bid(21)]) x),
  'solo farmacias para «' || q || '»') from unnest(array['farmacia', 'medicinas', 'medicamentos']) q;
select is((pg_temp.ids('encebollado'))[1], pg_temp.bid(4), 'encebollado en la descripción primero');
select is((pg_temp.ids('chifa'))[1], pg_temp.bid(13), 'chifa primero');
select is((pg_temp.ids('celulares'))[1], pg_temp.bid(10), 'plural irregular del stemmer: «celulares»');
select ok(pg_temp.ids('celular') @> array[pg_temp.bid(9), pg_temp.bid(10)], 'singular «celular» encuentra ambos negocios');

-- Coincidencias directas e indirectas ------------------------------------------
select is((select t.tipo from pg_temp.fila('hamburguesas', pg_temp.bid(14)) as t(tipo text, texto text, p real)), 'promocion', 'coincidencia por promoción vigente identificada');
select is((select t.texto from pg_temp.fila('hamburguesas', pg_temp.bid(14)) as t(tipo text, texto text, p real)), '2x1 en hamburguesas los martes', 'texto de la promoción coincidente');
select ok((select t.texto from pg_temp.fila('hamburguesas', pg_temp.bid(1)) as t(tipo text, texto text, p real)) ilike '%hamburguesas artesanales%', 'fragmento de la descripción coincidente');
select is((select t.tipo from pg_temp.fila('pizza', pg_temp.bid(3)) as t(tipo text, texto text, p real)), 'categoria_relacionada',
  'una categoría amplia se marca como relacionada, no como producto');
select ok((select t.p from pg_temp.fila('pizza', pg_temp.bid(3)) as t(tipo text, texto text, p real))
  < 0.5 * (select t.p from pg_temp.fila('pizza', pg_temp.bid(12)) as t(tipo text, texto text, p real)),
  'la coincidencia por categoría amplia pesa menos de la mitad que la directa');
select ok(not (pg_temp.ids('gratis') @> array[pg_temp.bid(20)]), 'promoción vencida no se ofrece como vigente');
select ok(not (pg_temp.ids('inactiva') @> array[pg_temp.bid(4)]), 'promoción inactiva no aparece');
select is((select count(*)::int from (select r.id from public.buscar_establecimientos_v2(q, 0.812, -77.717) r group by r.id having count(*) > 1) d), 0,
  'sin duplicados para «' || q || '»') from unnest(array['hamburguesas', 'pizza', 'comida', 'celular']) q;

-- Calificación bayesiana y patrocinios ------------------------------------------
select ok((select r.puntuacion / r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(1))
  > (select r.puntuacion / r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(2)),
  'media bayesiana: 20 valoraciones de 4,5 pesan más que una sola de 5');
select ok((select r.puntuacion / r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(2))
  > (select r.puntuacion / r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(3)),
  'sin valoraciones se usa la media previa: ni premio ni castigo extremo');
select is((select r.calificacion_total from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(1)), 20, 'total de valoraciones embebido');
select is((select r.calificacion_total from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(3)), null::int, 'sin valoraciones: nulo, no cero');
create temp table antes_patrocinio as
  select r.id, r.puntuacion from public.buscar_establecimientos_v2('hamburguesas') r;
reset role;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
insert into public.promociones(id, establecimiento_id, titulo, descripcion, fecha_inicio, fecha_fin, activa)
values ('bb300000-0000-0000-0000-000000000009', pg_temp.bid(2), 'Combo de la casa', 'Bebida incluida', now() - interval '1 day', now() + interval '7 days', true);
insert into public.promociones_destacadas(promocion_id, fecha_inicio, fecha_fin, estado, pago_confirmado_en)
values ('bb300000-0000-0000-0000-000000000009', now() - interval '1 day', now() + interval '7 days', 'aprobada', now());
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select is((select count(*)::int from public.buscar_establecimientos_v2('hamburguesas') r
  join antes_patrocinio a on a.id = r.id where a.puntuacion <> r.puntuacion), 0, 'una campaña patrocinada no altera la puntuación orgánica');

-- Ubicación ---------------------------------------------------------------------
select ok((select bool_and(r.distancia_metros is null) from public.buscar_establecimientos_v2('hamburguesas') r), 'sin ubicación no se inventan distancias');
select ok(pg_temp.ids('hamburguesas', null, null) @> array[pg_temp.bid(16)], 'sin ubicación aparecen negocios de otras ciudades');
select ok((select r.distancia_metros > 100000 from public.buscar_establecimientos_v2('hamburguesas', 0.812, -77.717) r where r.id = pg_temp.bid(16)), 'distancia real a otra ciudad');
select ok(not exists (select 1 from public.buscar_establecimientos_v2('hamburguesas', 0.812, -77.717, 5000) r where r.id = pg_temp.bid(16)), 'el radio excluye la otra ciudad');
select ok(exists (select 1 from public.buscar_establecimientos_v2('hamburguesas', -0.18, -78.47, 5000) r where r.id = pg_temp.bid(16)), 'al cambiar de ubicación aparece el negocio cercano');
select throws_ok($$select * from public.buscar_establecimientos_v2('pizza', 0.8, null)$$, '22023', null, 'latitud sin longitud rechazada');
select throws_ok($$select * from public.buscar_establecimientos_v2('pizza', null, null, 1000)$$, '22023', null, 'radio sin ubicación rechazado');
select throws_ok($$select * from public.buscar_establecimientos_v2('pizza', 95, 0)$$, '22023', null, 'latitud fuera de rango rechazada');
select throws_ok($$select * from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 0)$$, '22023', null, 'límite 0 rechazado');
select throws_ok($$select * from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 51)$$, '22023', null, 'límite 51 rechazado');

-- Consultas vacías, largas, especiales e inyección --------------------------------
select is((select count(*)::int from public.buscar_establecimientos_v2(q)), 18, 'consulta vacía lista las 18 fichas visibles: «' || q || '»')
from unnest(array['', '   ', null]) q;
select ok((select bool_and(r.relevancia is null and r.total_resultados is null) from public.buscar_establecimientos_v2('') r),
  'el listado sin texto no inventa relevancia ni total');
select is((select array_agg(r.id order by r.distancia_metros) from public.buscar_establecimientos_v2('', 0.812, -77.717, null, null, null, false, 5) r),
  (select array_agg(r.id) from public.buscar_establecimientos_v2('', 0.812, -77.717, null, null, null, false, 5) r),
  'el listado con ubicación sale ordenado por distancia');
select is((select array_agg(r.nombre::text) from public.buscar_establecimientos_v2('', null, null, null, null, null, false, 50) r),
  (select array_agg(n order by n) from (select r.nombre::text n from public.buscar_establecimientos_v2('', null, null, null, null, null, false, 50) r) z),
  'el listado sin ubicación sale ordenado por nombre');
select is((select count(*)::int from public.buscar_establecimientos_v2('xyzzyqq')), 0, 'sin resultados para un término inexistente');
select lives_ok($$select * from public.buscar_establecimientos_v2(repeat('hamburguesa ', 2000))$$, 'consulta muy larga no falla');
select is((pg_temp.ids(repeat('hamburguesa ', 2000)))[1], pg_temp.bid(3), 'consulta larga se recorta y sigue siendo relevante');
select lives_ok($$select * from public.buscar_establecimientos_v2(E'%_\\''"();:*&|!<>')$$, 'caracteres especiales no rompen tsquery');
select lives_ok($$select * from public.buscar_establecimientos_v2('''; drop table public.establecimientos; --')$$, 'intento de inyección SQL tratado como texto');
reset role;
select ok(to_regclass('public.establecimientos') is not null, 'la tabla sigue intacta tras el intento de inyección');
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');

-- Paginación --------------------------------------------------------------------
select is((select count(distinct x)::int from (
  select r.id x from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 3, 0) r
  union all select r.id from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 3, 3) r
  union all select r.id from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 3, 6) r) p),
  (select count(*)::int from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 50, 0)),
  'las páginas de 3 cubren todos los resultados sin repetir');
select is((select distinct r.total_resultados::int from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 3, 3) r),
  (select count(*)::int from public.buscar_establecimientos_v2('pizza', null, null, null, null, null, false, 50, 0)), 'total_resultados estable entre páginas');
select is((select count(distinct x)::int from (
  select r.id x from public.buscar_establecimientos_v2('', null, null, null, null, null, false, 10, 0) r
  union all select r.id from public.buscar_establecimientos_v2('', null, null, null, null, null, false, 10, 10) r) p), 18,
  'el listado sin ubicación pagina en el servidor (corrige el filtrado de 20 filas en Flutter)');

-- Filtros -----------------------------------------------------------------------
select ok((select bool_and(r.categoria_id = (select categoria_id from public.subcategorias where slug = 'farmacias'))
  from public.buscar_establecimientos_v2('', null, null, null, (select categoria_id from public.subcategorias where slug = 'farmacias')) r), 'filtro por categoría');
-- 14 tiene «2x1 en hamburguesas» y 2 recibió arriba una promoción vigente.
select is((select array_agg(r.id order by r.id) from public.buscar_establecimientos_v2('hamburguesas', null, null, null, null, null, true) r),
  array[pg_temp.bid(2), pg_temp.bid(14)], 'solo con promociones vigentes');
select is((select count(*)::int from public.buscar_establecimientos_v2('hamburguesas', null, null, null, null,
  array[(select id from public.subcategorias where slug = 'restaurantes')]) r), 2, 'filtro por subcategoría');

-- Privacidad, bloqueos y anónimos ------------------------------------------------
select ok(not (pg_temp.ids('hamburguesas bloqueadas') @> array[pg_temp.bid(19)]), 'el bloqueo personal oculta la ficha a quien bloqueó');
select pg_temp.como('bb100000-0000-0000-0000-000000000001');
select ok(not (pg_temp.ids('hamburguesas pendientes') @> array[pg_temp.bid(17)]), 'ni su propietario ve en la búsqueda una ficha pendiente');
reset role;
set local role anon;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
select ok(pg_temp.ids('hamburguesas bloqueadas') @> array[pg_temp.bid(19)], 'anon no hereda bloqueos ajenos');
select ok(not (pg_temp.ids('hamburguesas retiradas') @> array[pg_temp.bid(18)]), 'anon no ve fichas retiradas por moderación');
select ok((pg_temp.ids('pizza'))[1] = pg_temp.bid(12), 'anon busca sin iniciar sesión');
reset role;
-- Retiro de un responsable completo (todas sus fichas).
insert into cercly_ugc_privado.retirados(tipo, objetivo_id, responsable_id)
values ('propietario', 'bb100000-0000-0000-0000-000000000003', 'bb100000-0000-0000-0000-000000000003');
set local role anon;
select ok(not (pg_temp.ids('hamburguesas bloqueadas') @> array[pg_temp.bid(19)]), 'el retiro de un responsable oculta sus fichas');
reset role;
-- El antijoin del generador replica visible_fila: mismas fichas para cada perfil.
create function pg_temp.estado(p_id uuid) returns table(estado text, publicable boolean, nombre text)
language sql security definer as $$
  select e.estado::text, e.publicable, e.nombre::text from public.establecimientos e where e.id = p_id $$;
grant execute on function pg_temp.estado(uuid) to anon, authenticated;
-- visible_fila es privada: se consulta con privilegios del dueño de la suite,
-- pero auth.uid() sigue saliendo de los claims de la sesión simulada.
create function pg_temp.visible(p_id uuid) returns boolean language sql security definer as $$
  select cercly_ugc_privado.visible_fila('establecimiento', e.id, e.id, e.propietario_id)
  from public.establecimientos e where e.id = p_id $$;
create function pg_temp.diferencias() returns int language sql as $$
  select count(*)::int from (select generate_series(1, 21) n) g
  cross join lateral (select pg_temp.bid(g.n) as id) e
  where (select x.estado = 'aprobado' and x.publicable from pg_temp.estado(e.id) x)
    and pg_temp.visible(e.id)
     <> exists (select 1 from public.buscar_establecimientos_v2((select x.nombre from pg_temp.estado(e.id) x), null, null, null, null, null, false, 50) r where r.id = e.id) $$;
grant execute on function pg_temp.diferencias(), pg_temp.visible(uuid) to anon, authenticated;
set local role anon;
select is(pg_temp.diferencias(), 0, 'generador y visible_fila coinciden para anon');
reset role;
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select is(pg_temp.diferencias(), 0, 'generador y visible_fila coinciden para quien bloquea');
select pg_temp.como('bb100000-0000-0000-0000-000000000003');
select is(pg_temp.diferencias(), 0, 'generador y visible_fila coinciden para el responsable retirado');
reset role;
set local role anon;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);

-- Sugerencias -------------------------------------------------------------------
select ok(exists (select 1 from public.sugerencias_busqueda('farm') where sugerencia = 'Farmacias'), 'sugiere subcategorías por prefijo');
select ok(exists (select 1 from public.sugerencias_busqueda('hambur') where sugerencia = 'hamburguesa'), 'sugiere términos del diccionario');
select ok(exists (select 1 from public.sugerencias_busqueda('barveria') where sugerencia = 'Barberías'), 'sugerencia tolera errores');
select is((select count(*)::int from public.sugerencias_busqueda('Burger House')), 0, 'nunca sugiere nombres de negocios');
select is((select count(*)::int from public.sugerencias_busqueda('')), 0, 'sin sugerencias para texto vacío');
select ok((select count(*) from public.sugerencias_busqueda('a', 50)) <= 20, 'límite máximo de sugerencias');
reset role;

-- Actualización del índice ------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
update public.establecimientos set descripcion = 'Café y hamburguesas caseras' where id = pg_temp.bid(20);
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select ok(pg_temp.ids('hamburguesas') @> array[pg_temp.bid(20)], 'un cambio de descripción se refleja en la búsqueda');
reset role;

-- Productos y servicios (Bloque 3) ---------------------------------------------------
-- 22: restaurante cuyo nombre y descripción no mencionan hamburguesas.
-- 23: comida rápida que solo coincide por la categoría relacionada.
reset role;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
select pg_temp.negocio(22, 'Sabores del Valle', 'Comida casera', 'restaurantes');
select pg_temp.negocio(23, 'Antojitos del Parque', 'Comida al paso', 'comida-rapida');
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select ok(not (pg_temp.ids('hamburguesas') @> array[pg_temp.bid(22)]), 'sin productos, el restaurante no aparece por «hamburguesas»');
reset role;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre) values
 (pg_temp.bid(22), 'producto', 'Hamburguesas'),
 (pg_temp.bid(23), 'producto', 'Pizza oculta');
update public.ofertas_establecimiento set publicado = false where nombre = 'Pizza oculta';
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select ok(pg_temp.ids('hamburguesas') @> array[pg_temp.bid(22)], 'un producto publicado hace aparecer al restaurante');
select is((select t.tipo || '|' || t.texto from pg_temp.fila('hamburguesas', pg_temp.bid(22)) as t(tipo text, texto text, p real)),
  'producto_servicio|Hamburguesas', 'coincidencia identificada como producto o servicio');
select ok((select r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(22))
  > (select r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(23)),
  'el producto pesa más que la categoría relacionada por sinónimo');
select ok((select r.relevancia from public.buscar_establecimientos_v2('hamburguesas') r where r.id = pg_temp.bid(22)) > 0.60,
  'el producto pesa más que cualquier subcategoría por sinónimo (0,60) y que la categoría genérica (0,45)');
select ok(pg_temp.ids('Hamburgesa') @> array[pg_temp.bid(22)], 'también con errores ortográficos');
select is((select t.tipo from pg_temp.fila('pizza oculta', pg_temp.bid(23)) as t(tipo text, texto text, p real)),
  'categoria_relacionada', 'un producto oculto no cuenta (solo coincide por categoría relacionada)');
reset role;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
insert into cercly_ugc_privado.retirados(tipo, objetivo_id)
select 'oferta', id from public.ofertas_establecimiento where establecimiento_id = pg_temp.bid(22);
set local role authenticated;
select pg_temp.como('bb100000-0000-0000-0000-000000000002');
select ok(not (pg_temp.ids('hamburguesas') @> array[pg_temp.bid(22)]), 'un producto retirado por moderación deja de contar');
select pg_temp.como('bb100000-0000-0000-0000-000000000001');
select ok(pg_temp.ids('hamburguesas') @> array[pg_temp.bid(22)], 'su propietario lo sigue viendo, como el resto del UGC');
reset role;

select * from finish();
rollback;
