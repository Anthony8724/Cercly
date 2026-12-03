begin;
select plan(7);

select ok(not has_function_privilege('anon',
    'public.admin_usuarios_activos_detalle(integer,integer,integer)', 'execute')
  and not has_function_privilege('service_role',
    'public.admin_usuarios_activos_detalle(integer,integer,integer)', 'execute'),
  'El RPC de detalle no admite anon ni service_role');

insert into auth.users(id, email, raw_user_meta_data, last_sign_in_at)
values
  ('b9200000-0000-0000-0000-000000000001', 'alpha-uno@cercly.test',
    '{"nombre":"Estadísticas QA","rol":"administrador"}', now()),
  ('b9200000-0000-0000-0000-000000000002', 'alpha-dos@cercly.test',
    '{"nombre":"Estadísticas QA"}', now()),
  ('b9200000-0000-0000-0000-000000000003', 'alpha-antiguo@cercly.test',
    '{"nombre":"Estadísticas QA"}', now() - interval '60 days');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'b9200000-0000-0000-0000-000000000001', true);
select throws_ok($$select * from public.admin_usuarios_activos_detalle(30, 1, 0)$$,
  '42501', 'No autorizado', 'Los metadatos de Auth no otorgan acceso administrativo');
select set_config('request.jwt.claim.sub', 'b4900000-0000-0000-0000-000000000002', true);
select throws_ok($$select * from public.admin_usuarios_activos_detalle(30, 1, 0)$$,
  '42501', 'No autorizado', 'El propietario carece de acceso al detalle administrativo');
select set_config('request.jwt.claim.sub', 'b4900000-0000-0000-0000-000000000001', true);
select is((select id from public.admin_usuarios_activos_detalle(30, 1, 0)),
  'b9200000-0000-0000-0000-000000000001'::uuid, 'Primera página estable ante un empate');
select is((select id from public.admin_usuarios_activos_detalle(30, 1, 1)),
  'b9200000-0000-0000-0000-000000000002'::uuid, 'Segunda página sin repetir el primer usuario');
select is((select count(*) from public.admin_usuarios_activos_detalle(30, 200, 0)
  where id = 'b9200000-0000-0000-0000-000000000003'), 0::bigint,
  'Un inicio de sesión antiguo queda fuera del detalle');
select throws_ok($$select * from public.admin_usuarios_activos_detalle(30, 201, 0)$$,
  '22023', 'p_limite fuera de rango (1-200)', 'Se mantiene el límite de página en servidor');

reset role;
select * from finish();
rollback;
