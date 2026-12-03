-- Medición local del buscador v2 con volumen SINTÉTICO. Solo en un contenedor
-- desechable (suites_supabase_pg17.sh con MANTENER=1); todo se revierte al final.
-- Uso: podman exec -i <contenedor> psql -X -h 127.0.0.1 -U supabase_admin \
--        -d postgres -v n=50000 < scripts/sql_local_pg/rendimiento_busqueda_local.sql
\set ON_ERROR_STOP 1
-- Parámetros (psql -v):
--   n        fichas sintéticas (50000)
--   vocab    términos usados del vocabulario: 32 (extremo) o 150 (realista)
--   k        términos por descripción: 3 (extremo) o 2 (realista)
--   lat0, lon0, paso  rejilla de 541 × 501 puntos: por defecto todo Ecuador
--            continental (-4.5, -80.5, 0.01); realista: Tulcán (0.78, -77.75, 0.0001)
-- Cada término aparece en ≈ k / vocab de las fichas: 9,4 % (3/32) o 1,3 % (2/150).
-- scripts/sql_local_pg/rendimiento_busqueda_local.sh fija ambos perfiles.
\if :{?n}
\else
  \set n 50000
\endif
\if :{?vocab}
\else
  \set vocab 32
\endif
\if :{?k}
\else
  \set k 3
\endif
\if :{?lat0}
\else
  \set lat0 -4.5
\endif
\if :{?lon0}
\else
  \set lon0 -80.5
\endif
\if :{?paso}
\else
  \set paso 0.01
\endif
begin;
set local session_replication_role = replica;  -- carga masiva sin triggers de negocio

insert into auth.users(id, email) values ('cf000000-0000-0000-0000-000000000001', 'rend-owner@cercly.test');
insert into public.usuarios(id, nombre) values ('cf000000-0000-0000-0000-000000000001', 'Rendimiento sintético')
  on conflict (id) do nothing;

-- Fichas sintéticas en una rejilla, con vocabulario controlado.
create temp table vocab(i int, palabra text);
insert into vocab select row_number() over (), w from unnest(array[
  'hamburguesas','pizza','salchipapas','encebollado','hornado','chifa','almuerzos','cafe',
  'pan','helados','celulares','computadoras','reparacion','ropa','zapatos','farmacia',
  'medicinas','barberia','peluqueria','ferreteria','pintura','veterinaria','hotel','taxi',
  'papeleria','copias','juguetes','gimnasio','licores','frutas','verduras','carnes',
  'arroz','pollo','mariscos','ceviche','empanadas','tortillas','jugos','batidos',
  'postres','pasteles','cerveza','vinos','abarrotes','viveres','lacteos','quesos',
  'embutidos','huevos','bebidas','golosinas','gas','hielo','camisetas','pantalones',
  'vestidos','uniformes','calzado','bolsos','joyeria','relojes','gafas','optica',
  'cosmeticos','perfumes','maquillaje','manicure','spa','masajes','tatuajes',
  'fotografia','imprenta','libros','cuadernos','mochilas','muebles','colchones',
  'electrodomesticos','televisores','refrigeradoras','lavadoras','iluminacion',
  'electricidad','plomeria','cerrajeria','vidrios','aluminio','madera','cemento',
  'herramientas','tornillos','llantas','lubricantes','repuestos','mecanica','motos',
  'bicicletas','gasolina','parqueadero','alquiler','mudanzas','encomiendas','envios',
  'internet','impresoras','tintas','software','accesorios','cargadores','audifonos',
  'parlantes','camaras','alarmas','limpieza','lavanderia','costura','sastreria',
  'zapateria','floreria','plantas','semillas','abonos','balanceado','mascotas',
  'acuario','odontologia','laboratorio','consultorio','pediatria','fisioterapia',
  'psicologia','abogados','notaria','contabilidad','seguros','cooperativa','turismo',
  'hostal','artesanias','cortinas','alfombras','colchas','lanas','telas','botones',
  'regalos','piñatas','disfraces','instrumentos','musica']) w;
insert into public.establecimientos(id, propietario_id, categoria_id, nombre, descripcion, direccion,
  latitud, longitud, estado, publicable)
select md5('cercly-rend-' || g)::uuid, 'cf000000-0000-0000-0000-000000000001', s.categoria_id,
  'Negocio sintético ' || g,
  (select string_agg(v.palabra, ' ') from vocab v
    where v.i in (select 1 + (g * m) % :vocab from unnest((array[1, 7, 13])[1:(:k)]) m))
    || ' atención de calidad en el barrio',
  'Dirección sintética', :lat0 + (g % 541) * :paso, :lon0 + ((g * 31) % 501) * :paso, 'aprobado', true
from generate_series(1, :n) g
join lateral (select id, categoria_id from public.subcategorias where activa
  order by id offset (g % 57) limit 1) s on true;
insert into public.establecimiento_categorias(establecimiento_id, subcategoria_id, es_principal)
select e.id, (select s.id from public.subcategorias s where s.categoria_id = e.categoria_id and s.activa limit 1), true
from public.establecimientos e where e.propietario_id = 'cf000000-0000-0000-0000-000000000001';
insert into public.promociones(establecimiento_id, titulo, descripcion, fecha_inicio, fecha_fin, activa)
select e.id, '2x1 en ' || split_part(e.descripcion, ' ', 1), 'Promoción sintética',
  now() - interval '1 day', now() + interval '7 days', true
from public.establecimientos e where e.propietario_id = 'cf000000-0000-0000-0000-000000000001'
  and abs(hashtext(e.id::text)) % 10 = 0;
set local session_replication_role = origin;
analyze public.establecimientos; analyze public.promociones; analyze public.establecimiento_categorias;
-- La carga masiva deja las entradas nuevas en la lista de pendientes de los GIN
-- (fastupdate) hasta el próximo vacuum, y cada búsqueda la recorre entera. Se
-- vuelca para medir el estado estable de una tabla mantenida por autovacuum.
select gin_clean_pending_list(i::regclass) from unnest(array['public.establecimientos_busqueda_fts_idx',
  'public.establecimientos_busqueda_trgm_idx', 'public.promociones_busqueda_fts_idx']) i;

select format('Volumen: %s fichas publicables (%s OSM de Tulcán), %s promociones vigentes; vocabulario %s, %s términos por ficha',
  (select count(*) from public.establecimientos where estado = 'aprobado' and publicable),
  (select count(*) from public.establecimientos where estado = 'aprobado' and publicable and fuente = 'osm'),
  (select count(*) from public.promociones where activa and now() between fecha_inicio and fecha_fin),
  :vocab, :k) as condiciones;
-- Fracción de fichas publicables cuyo texto coincide con cada término medido.
select t as termino, round(100.0 * count(e.id) / (select count(*) from public.establecimientos
    where estado = 'aprobado' and publicable), 2) as porcentaje_fichas
from unnest(array['hamburguesas', 'pizza', 'peluqueria', 'barberia', 'celulares']) t
left join public.establecimientos e on e.estado = 'aprobado' and e.publicable
  and cercly_busqueda.documento(e.nombre::text, e.descripcion::text) @@ to_tsquery('cercly_busqueda.es', t || ':*')
group by t order by t;

create function pg_temp.medir(p_sql text, p_veces int default 7) returns table(mediana_ms numeric, filas bigint)
language plpgsql as $$
declare t0 timestamptz; ms numeric[] := '{}'; n bigint;
begin
  for i in 1..p_veces loop
    t0 := clock_timestamp();
    execute 'select count(*) from (' || p_sql || ') x' into n;
    ms := ms || round(extract(epoch from clock_timestamp() - t0)::numeric * 1000, 1);
  end loop;
  return query select (select percentile_cont(0.5) within group (order by m) from unnest(ms) m)::numeric(10,1), n;
end $$;
grant execute on function pg_temp.medir(text, int) to anon;

set local role anon;
select c.etiqueta, m.mediana_ms, m.filas from (values
  ('v2 «hamburguesas» con ubicación (Tulcán)',   $q$select * from public.buscar_establecimientos_v2('hamburguesas', 0.812, -77.717)$q$),
  ('v2 «hamburguesas» sin ubicación',            $q$select * from public.buscar_establecimientos_v2('hamburguesas')$q$),
  ('v2 «Hamburgesa» (error ortográfico)',        $q$select * from public.buscar_establecimientos_v2('Hamburgesa', 0.812, -77.717)$q$),
  ('v2 «cortarme el pelo»',                      $q$select * from public.buscar_establecimientos_v2('cortarme el pelo', 0.812, -77.717)$q$),
  ('v2 «pizza barata» (categorías amplias)',     $q$select * from public.buscar_establecimientos_v2('pizza barata', 0.812, -77.717)$q$),
  ('v2 «xyzzyqq» sin resultados',                $q$select * from public.buscar_establecimientos_v2('xyzzyqq')$q$),
  ('v2 «hamburguesas» página 5',                 $q$select * from public.buscar_establecimientos_v2('hamburguesas', 0.812, -77.717, null, null, null, false, 20, 80)$q$),
  ('v2 listado sin texto con ubicación, 5 km',  $q$select * from public.buscar_establecimientos_v2('', 0.812, -77.717, 5000)$q$),
  ('v2 listado sin texto ni ubicación',          $q$select * from public.buscar_establecimientos_v2('')$q$),
  ('antiguo cercanos «hamburguesa» 5 km',        $q$select * from public.buscar_establecimientos_cercanos(0.812, -77.717, 5000, null, null, false, 'hamburguesa', 20, 0)$q$),
  ('sugerencias «hamb»',                         $q$select * from public.sugerencias_busqueda('hamb')$q$)
) c(etiqueta, consulta), lateral pg_temp.medir(c.consulta) m;

-- Planes de las consultas internas del generador (dentro de la función solo se
-- ve un Function Scan): deben usar los índices GIN parciales.
reset role;
explain (analyze, costs off, timing off, summary off)
select e.id from public.establecimientos e
where e.estado = 'aprobado' and e.publicable
  and cercly_busqueda.documento(e.nombre::text, e.descripcion::text) @@ to_tsquery('cercly_busqueda.es', 'hamburguesas:*');
set pg_trgm.word_similarity_threshold = 0.5;
explain (analyze, costs off, timing off, summary off)
select e.id from public.establecimientos e
where e.estado = 'aprobado' and e.publicable
  and 'hamburgesa' operator(extensions.<%) cercly_busqueda.texto(e.nombre::text, e.descripcion::text);
explain (analyze, costs off, timing off, summary off)
select p.id from public.promociones p
where p.activa and cercly_busqueda.documento(p.titulo::text, p.descripcion::text) @@ to_tsquery('cercly_busqueda.es', 'hamburguesas:*');
rollback;
