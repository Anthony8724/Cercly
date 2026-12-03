-- Productos, servicios y palabras clave (Bloque 3). Solo base local desechable
-- con datos SINTÉTICOS (dominio cercly.test): negocios y productos inventados.
-- Nunca ejecutar en un proyecto alojado.
begin;
set local search_path = public, extensions;
select no_plan();

-- Aísla la suite de otras fichas públicas (fixture OSM del harness).
set local session_replication_role = replica;
update public.establecimientos set publicable = false where publicable;
set local session_replication_role = origin;

-- 1 propietario, 2 editor, 3 propietario ajeno, 4 visitante que bloquea a 3,
-- 5 administrador, 6 editor sin normas aceptadas.
insert into auth.users(id, email, raw_user_meta_data) values
 ('0f100000-0000-0000-0000-000000000001', 'ofe-owner@cercly.test', '{}'),
 ('0f100000-0000-0000-0000-000000000002', 'ofe-editor@cercly.test', '{}'),
 ('0f100000-0000-0000-0000-000000000003', 'ofe-ajeno@cercly.test', '{}'),
 ('0f100000-0000-0000-0000-000000000004', 'ofe-visitante@cercly.test', '{}'),
 ('0f100000-0000-0000-0000-000000000005', 'ofe-admin@cercly.test', '{}'),
 ('0f100000-0000-0000-0000-000000000006', 'ofe-sin-normas@cercly.test', '{}');
insert into auth.sessions(id, user_id, created_at) select id, id, now() from auth.users where email like 'ofe-%@cercly.test';
insert into public.usuarios(id, nombre) select id, 'Persona ' || right(id::text, 1) from auth.users
 where email like 'ofe-%@cercly.test' on conflict (id) do nothing;
update public.usuarios set rol = 'administrador' where id = '0f100000-0000-0000-0000-000000000005';
insert into cercly_ugc_privado.aceptaciones(usuario_id, version, huella)
select u.id, n.version, n.huella from auth.users u, cercly_ugc_privado.normas n
where n.vigente and u.email like 'ofe-%@cercly.test' and u.email <> 'ofe-sin-normas@cercly.test';
insert into cercly_ugc_privado.bloqueos(usuario_id, bloqueado_id, referencia)
values ('0f100000-0000-0000-0000-000000000004', '0f100000-0000-0000-0000-000000000003', 'prueba');

create function pg_temp.u(n int) returns uuid language sql immutable as
$$ select ('0f100000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.e(n int) returns uuid language sql immutable as
$$ select ('0f200000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;

-- E1 propio aprobado (restaurante cuyo nombre no menciona hamburguesas),
-- E2 ajeno aprobado, E3 propio retirado, E4 propio pendiente, E5 y E6 cuotas.
insert into public.establecimientos(id, propietario_id, categoria_id, nombre, descripcion, direccion,
  latitud, longitud, estado, publicable, ciudad, pais_codigo)
select pg_temp.e(i), pg_temp.u(case when i = 2 then 3 else 1 end),
  (select categoria_id from public.subcategorias where slug = 'restaurantes'),
  case i when 1 then 'Sabores del Valle' when 2 then 'Fonda Ajena' else 'Negocio sintético ' || i end,
  'Comida casera', 'Dirección sintética', 0.8120, -77.7170,
  case when i = 4 then 'pendiente' else 'aprobado' end::public.estado_establecimiento, i <> 4, 'Tulcán', 'EC'
from generate_series(1, 6) i;
insert into public.establecimiento_categorias(establecimiento_id, subcategoria_id, es_principal)
select pg_temp.e(i), (select id from public.subcategorias where slug = 'restaurantes'), true from generate_series(1, 6) i;
insert into public.miembros_establecimiento(establecimiento_id, usuario_id, rol, activo) values
 (pg_temp.e(1), pg_temp.u(2), 'editor', true),
 (pg_temp.e(1), pg_temp.u(6), 'editor', true);
insert into cercly_ugc_privado.retirados(tipo, objetivo_id) values ('establecimiento', pg_temp.e(3));

create function pg_temp.como(p_usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_usuario, 'session_id', p_usuario, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_usuario::text, true);
end $$;
create function pg_temp.guardar(p_e int, p_tipo text, p_nombre text, p_desc text default '',
  p_pub boolean default true, p_id uuid default null) returns uuid language sql as $$
  select public.guardar_oferta_establecimiento(pg_temp.e(p_e), p_tipo, p_nombre, p_desc, p_pub, p_id) $$;
create function pg_temp.id_de(p_nombre text) returns uuid language sql security definer as $$
  select id from public.ofertas_establecimiento where nombre = p_nombre $$;
create function pg_temp.publicos() returns text[] language sql as $$
  select coalesce(array_agg(nombre::text order by nombre), '{}') from public.ofertas_establecimiento $$;
create function pg_temp.busca(p_q text, p_e int) returns record language sql as $$
  select (r.coincidencia_tipo, r.coincidencia_texto, r.relevancia)
  from public.buscar_establecimientos_v2(p_q, null, null, null, null, null, false, 50, 0) r
  where r.id = pg_temp.e(p_e) $$;
grant execute on function pg_temp.como(uuid), pg_temp.u(int), pg_temp.e(int),
  pg_temp.guardar(int, text, text, text, boolean, uuid), pg_temp.id_de(text),
  pg_temp.publicos(), pg_temp.busca(text, int) to anon, authenticated;

-- Catálogo y permisos -----------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.ofertas_establecimiento'::regclass), 'RLS activa');
select ok(not has_table_privilege('authenticated', 'public.ofertas_establecimiento', 'insert')
  and not has_table_privilege('authenticated', 'public.ofertas_establecimiento', 'update')
  and not has_table_privilege('authenticated', 'public.ofertas_establecimiento', 'delete'),
  'clientes no escriben la tabla directamente');
select ok(not has_table_privilege('service_role', 'public.ofertas_establecimiento', 'insert'), 'service_role tampoco escribe por API');
select ok(has_column_privilege('anon', 'public.ofertas_establecimiento', 'nombre', 'select'), 'nombre legible públicamente');
select ok(not has_column_privilege('anon', 'public.ofertas_establecimiento', 'creado_en', 'select'), 'fecha de alta fuera de la API pública');
select ok(not has_function_privilege('anon', 'public.guardar_oferta_establecimiento(uuid,text,text,text,boolean,uuid)', 'execute'), 'anon no gestiona');
select ok(not has_function_privilege('authenticated', 'cercly_ofertas_privado.autorizar(uuid)', 'execute'), 'helper privado no invocable');
select ok(not has_schema_privilege('authenticated', 'cercly_ofertas_privado', 'usage'), 'esquema privado sin uso');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where (n.nspname = 'cercly_ofertas_privado' or p.proname like '%oferta%establecimiento%') and p.prosecdef
    and not exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')), 0,
  'toda función SECURITY DEFINER fija search_path vacío');
select is((select count(*)::int from pg_constraint where conrelid = 'public.ofertas_establecimiento'::regclass
  and contype = 'f' and confrelid = 'auth.users'::regclass), 0, 'sin FK hacia auth.users (sin datos de identidad)');
select ok(not cercly_account_private.tiene_dependencias('00000000-0000-0000-0000-000000000000'),
  'la eliminación de cuentas no gana dependencias sin revisar');
select ok(exists (select 1 from pg_trigger where tgrelid = 'public.ofertas_establecimiento'::regclass
  and tgname = 'ugc_aceptacion'), 'disparador UGC de normas instalado');
select is((select count(*)::int from public.ofertas_establecimiento), 0, 'la migración no inventa productos');

-- Creación ----------------------------------------------------------------------
set local role anon;
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Pan')$$, '42501', null, 'anon no puede crear');
reset role;
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select isnt(pg_temp.guardar(1, 'producto', '  Hamburguesas   dobles ', 'Con queso   y tocino'), null, 'el propietario crea un producto');
select is((select nombre::text || '|' || descripcion from public.ofertas_establecimiento where id = pg_temp.id_de('Hamburguesas dobles')),
  'Hamburguesas dobles|Con queso y tocino', 'normaliza espacios del nombre y la descripción');
select isnt(pg_temp.guardar(1, 'palabra_clave', 'Almuerzos ejecutivos'), null, 'crea una palabra clave');
select isnt(pg_temp.guardar(1, 'producto', 'Pastel oculto', '', false), null, 'crea un producto oculto');
select pg_temp.como(pg_temp.u(2));
select isnt(pg_temp.guardar(1, 'servicio', 'Servicio a domicilio'), null, 'un editor activo también gestiona');

-- Permisos y moderación de escritura ------------------------------------------------
select pg_temp.como(pg_temp.u(3));
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Intruso')$$, '42501', null, 'un propietario ajeno no escribe en otro establecimiento');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Cambio ajeno', '', true, pg_temp.id_de('Hamburguesas dobles'))$$,
  '42501', null, 'tampoco edita elementos ajenos');
select throws_ok($$select public.eliminar_oferta_establecimiento(pg_temp.id_de('Hamburguesas dobles'))$$,
  'P0002', null, 'ni los elimina (sin revelar que existen)');
select throws_ok($$select pg_temp.guardar(2, 'producto', 'Mover', '', true, pg_temp.id_de('Hamburguesas dobles'))$$,
  'P0002', null, 'no mueve un elemento ajeno a su establecimiento');
select throws_ok($$select * from public.ofertas_establecimiento_gestion(pg_temp.e(1))$$, '42501', null, 'no ve la gestión ajena');
select pg_temp.como(pg_temp.u(6));
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Sin normas')$$, '42501',
  'Debes aceptar las normas de publicación vigentes antes de aportar contenido.', 'exige las normas UGC vigentes');
select pg_temp.como(pg_temp.u(1));
select throws_ok($$select pg_temp.guardar(3, 'producto', 'En retirado')$$, '42501', null, 'no escribe en un establecimiento retirado');
select throws_ok($$select pg_temp.guardar(99, 'producto', 'Inexistente')$$, '42501', null, 'establecimiento inexistente');
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(1), 'session_id', gen_random_uuid(), 'role', 'authenticated')::text, true);
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Sesión falsa')$$, '28000', null, 'exige una sesión vigente');
select pg_temp.como(pg_temp.u(1));

-- Validación, normalización y antispam -------------------------------------------------
select throws_ok($$select pg_temp.guardar(1, 'producto', 'HAMBURGUESAS DOBLES!')$$, '23505', null, 'duplicado sin distinguir mayúsculas ni signos');
select throws_ok($$select pg_temp.guardar(1, 'servicio', 'hamburguesas  dóbles')$$, '23505', null, 'duplicado entre tipos y con tildes');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'x')$$, '22001', null, 'nombre demasiado corto');
select throws_ok($$select pg_temp.guardar(1, 'producto', '!!')$$, '22001', null, 'nombre sin letras ni números');
select throws_ok($$select pg_temp.guardar(1, 'producto', repeat('a', 30) || ' ' || repeat('b', 30))$$, '22001', null, 'nombre de más de 60 caracteres');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Sopa', repeat('caldo ', 27))$$, '22001', null, 'descripción de más de 160 caracteres');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Pedidos en www.ejemplo.com')$$, '22023', null, 'sin enlaces');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Pizza', 'Llama al 0991234567')$$, '22023', null, 'sin teléfonos');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Holaaaaa')$$, '22023', null, 'sin caracteres repetidos');
select throws_ok($$select pg_temp.guardar(1, 'palabra_clave', 'barato bueno bonito rapido')$$, '22023', null, 'palabra clave de más de 3 palabras');
select throws_ok($$select pg_temp.guardar(1, 'palabra_clave', 'pizza, pollo')$$, '22023', null, 'palabra clave sin listas');
select throws_ok($$select pg_temp.guardar(1, 'palabra_clave', 'Pollo', 'descripción')$$, '22023', null, 'palabra clave sin descripción');
select throws_ok($$select pg_temp.guardar(1, 'oferta', 'Pollo')$$, '22023', null, 'tipo inválido');

-- Edición y estados de publicación --------------------------------------------------------
select is(pg_temp.guardar(1, 'producto', 'Hamburguesas dobles', 'Con queso', true, pg_temp.id_de('Hamburguesas dobles')),
  pg_temp.id_de('Hamburguesas dobles'), 'editar conservando el nombre no es un duplicado');
select isnt(pg_temp.guardar(1, 'servicio', 'Entrega a domicilio', '', true, pg_temp.id_de('Servicio a domicilio')),
  null, 'el propietario edita lo que creó un editor');
select ok(pg_temp.id_de('Servicio a domicilio') is null and pg_temp.id_de('Entrega a domicilio') is not null,
  'la edición cambia el nombre sin duplicar el elemento');
select is((select count(*)::int from public.ofertas_establecimiento_gestion(pg_temp.e(1))), 4, 'la gestión lista también lo oculto');
select ok(pg_temp.publicos() @> array['Pastel oculto'], 'quien gestiona ve sus elementos ocultos');
reset role;
set local role anon;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
select is(pg_temp.publicos(), array['Almuerzos ejecutivos', 'Entrega a domicilio', 'Hamburguesas dobles'], 'anon ve solo lo publicado');

-- Visibilidad: pendientes, retiros y bloqueos --------------------------------------------
reset role;
insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre) values
 (pg_temp.e(2), 'producto', 'Locro ajeno'), (pg_temp.e(4), 'producto', 'Locro pendiente'), (pg_temp.e(3), 'producto', 'Locro retirado');
set local role anon;
select ok(pg_temp.publicos() @> array['Locro ajeno'], 'anon ve productos de otra ficha pública');
select ok(not (pg_temp.publicos() && array['Locro pendiente', 'Locro retirado']), 'ni de fichas pendientes ni retiradas');
reset role;
set local role authenticated;
select pg_temp.como(pg_temp.u(4));
select ok(not (pg_temp.publicos() @> array['Locro ajeno']), 'el bloqueo personal oculta los productos del bloqueado');

-- Moderación: denuncia y retiro de un elemento ----------------------------------------------
select isnt(public.ugc_denunciar('oferta', pg_temp.id_de('Hamburguesas dobles'), 'enganoso', 'Prueba sintética'), null,
  'un visitante denuncia un producto');
select throws_ok($$select public.ugc_denunciar('oferta', pg_temp.id_de('Pastel oculto'), 'spam', '')$$, '42501', null,
  'no se denuncia un elemento oculto');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(5), 'session_id', pg_temp.u(5), 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', pg_temp.u(5)::text, true);
select is((select public.ugc_contexto_denuncia(d.id)->>'titulo' from cercly_ugc_privado.denuncias d where d.tipo = 'oferta' limit 1),
  'Hamburguesas dobles', 'la administración ve el producto denunciado');
insert into cercly_ugc_privado.retirados(tipo, objetivo_id, responsable_id)
values ('oferta', pg_temp.id_de('Hamburguesas dobles'), pg_temp.u(1));
set local role anon;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
select ok(not (pg_temp.publicos() @> array['Hamburguesas dobles']), 'un producto retirado deja de ser público');
reset role;
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select ok((select retirado from public.ofertas_establecimiento_gestion(pg_temp.e(1)) where nombre = 'Hamburguesas dobles'),
  'el propietario ve la marca de retirado');
select throws_ok($$select pg_temp.guardar(1, 'producto', 'Hamburguesas triples', '', true, pg_temp.id_de('Hamburguesas dobles'))$$,
  '42501', null, 'no puede republicar un elemento retirado');
select ok(public.eliminar_oferta_establecimiento(pg_temp.id_de('Hamburguesas dobles')), 'pero sí eliminarlo');
select throws_ok($$select public.eliminar_oferta_establecimiento(gen_random_uuid())$$, 'P0002', null, 'eliminar inexistente');

-- Límites de cantidad y cuota diaria -------------------------------------------------------
reset role;
insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre)
select pg_temp.e(5), 'palabra_clave', 'clave ' || i from generate_series(1, 20) i;
insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre, creado_en)
select pg_temp.e(6), 'producto', 'Producto ' || i, now() - interval '3 days' from generate_series(1, 80) i;
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select throws_ok($$select pg_temp.guardar(5, 'palabra_clave', 'otra clave')$$, '54000', null, 'máximo 20 palabras clave');
select throws_ok($$select pg_temp.guardar(6, 'servicio', 'Servicio 81')$$, '54000', null, 'máximo 80 productos y servicios');
select isnt(pg_temp.guardar(6, 'palabra_clave', 'sin limite propio'), null, 'las palabras clave tienen su propio cupo');
select isnt(pg_temp.guardar(5, 'producto', 'Producto nuevo'), null, 'cupo de productos independiente de las palabras clave');
reset role;
insert into public.ofertas_establecimiento(establecimiento_id, tipo, nombre)
select pg_temp.e(5), 'producto', 'Alta ' || i from generate_series(1, 19) i;
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select throws_ok($$select pg_temp.guardar(5, 'producto', 'Alta 41')$$, '54000', null, 'máximo 40 altas diarias por establecimiento');

-- Buscador -------------------------------------------------------------------------------
select pg_temp.como(pg_temp.u(4));
select is((select t.tipo from pg_temp.busca('almuerzos ejecutivos', 1) as t(tipo text, texto text, r real)), 'palabra_clave',
  'una palabra clave publicada alimenta el buscador');
select pg_temp.como(pg_temp.u(1));
select isnt(pg_temp.guardar(1, 'producto', 'Hamburguesas'), null, 'nuevo producto');
select pg_temp.como(pg_temp.u(4));
select is((select t.texto from pg_temp.busca('hamburguesas', 1) as t(tipo text, texto text, r real)), 'Hamburguesas',
  'el alta se refleja de inmediato en la búsqueda');
select pg_temp.como(pg_temp.u(1));
select pg_temp.guardar(1, 'producto', 'Hamburguesas', '', false, pg_temp.id_de('Hamburguesas'));
select pg_temp.como(pg_temp.u(4));
select is((select t.texto from pg_temp.busca('hamburguesas', 1) as t(tipo text, texto text, r real)), null,
  'ocultarlo lo saca de la búsqueda');
-- Visitante 2 de la suite (el propietario 1 no bloquea a nadie).
select pg_temp.como(pg_temp.u(2));
select is((select t.tipo from pg_temp.busca('fonda ajena', 2) as t(tipo text, texto text, r real)), 'nombre',
  'compatibilidad: una ficha sin productos se sigue encontrando por su nombre');
select pg_temp.como(pg_temp.u(4));
select ok((select t.r from pg_temp.busca('comida casera', 3) as t(tipo text, texto text, r real)) is null,
  'una ficha retirada no aparece aunque tenga productos');

-- Moderación de punta a punta: denuncia → revisión administrativa → retiro ---------
reset role;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
create function pg_temp.denuncia_de(p_nombre text) returns uuid language sql security definer as $$
  select d.id from cercly_ugc_privado.denuncias d
  join public.ofertas_establecimiento o on o.id = d.objetivo_id
  where d.tipo = 'oferta' and o.nombre = p_nombre $$;
create function pg_temp.retiro_de(p_nombre text) returns text language sql security definer as $$
  select r.tipo || '|' || r.responsable_id from cercly_ugc_privado.retirados r
  join public.ofertas_establecimiento o on o.id = r.objetivo_id
  where o.nombre = p_nombre $$;
create function pg_temp.estado_denuncia(p_nombre text) returns text language sql security definer as $$
  select d.estado from cercly_ugc_privado.denuncias d where d.id = pg_temp.denuncia_de(p_nombre) $$;
grant execute on function pg_temp.denuncia_de(text), pg_temp.retiro_de(text), pg_temp.estado_denuncia(text)
  to anon, authenticated;
-- Sesión del administrador recién iniciada (sesion_reciente exige < 5 minutos).
update auth.sessions set created_at = now() where user_id = pg_temp.u(5);
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select isnt(pg_temp.guardar(1, 'producto', 'Empanadas de viento'), null, 'el propietario publica un producto');
select pg_temp.como(pg_temp.u(4));
select is((select t.tipo from pg_temp.busca('empanadas', 1) as t(tipo text, texto text, r real)), 'producto_servicio',
  'antes de moderar, el producto cuenta en el buscador');
select isnt(public.ugc_denunciar('oferta', pg_temp.id_de('Empanadas de viento'), 'enganoso', 'Prueba sintética'), null,
  'un visitante denuncia el producto');
select throws_ok(format('select public.ugc_revisar_denuncia(%L, %L, %L)', pg_temp.denuncia_de('Empanadas de viento'),
  'retirada', 'El visitante no modera'), '42501', null, 'un visitante no puede resolver denuncias');
select pg_temp.como(pg_temp.u(5));
select lives_ok(format('select public.ugc_revisar_denuncia(%L, %L, %L)', pg_temp.denuncia_de('Empanadas de viento'),
  'retirada', 'Contenido engañoso confirmado en la revisión'), 'el administrador con sesión reciente retira el producto');
select is(pg_temp.estado_denuncia('Empanadas de viento'), 'retirada', 'la denuncia queda resuelta como retirada');
select is(pg_temp.retiro_de('Empanadas de viento'), 'oferta|' || pg_temp.u(1),
  'retirados guarda el tipo oferta y como responsable al propietario del negocio');
reset role;
set local role anon;
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.sub', '', true);
select ok(not (pg_temp.publicos() @> array['Empanadas de viento']), 'tras el retiro deja de ser público');
select is((select t.tipo from pg_temp.busca('empanadas', 1) as t(tipo text, texto text, r real)), null,
  'y deja de contar en el buscador');
reset role;
set local role authenticated;
select pg_temp.como(pg_temp.u(1));
select ok((select retirado from public.ofertas_establecimiento_gestion(pg_temp.e(1)) where nombre = 'Empanadas de viento'),
  'el propietario lo ve marcado como retirado en su gestión');

reset role;
select * from finish();
rollback;
