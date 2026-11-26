// Comprobar por la misma conexión que se usará para adjudicar compras.
export async function comprobarPuertaPlay(sql) {
  const [fila] = await sql`
    select (
      current_user = 'cercly_play_license_login' and session_user = current_user
      and current_database() = 'postgres'
      and r.rolcanlogin and not (r.rolsuper or r.rolbypassrls or r.rolcreaterole
        or r.rolcreatedb or r.rolreplication)
      and pg_catalog.pg_has_role(current_user, 'cercly_play_worker', 'USAGE')
      and pg_catalog.has_schema_privilege('cercly_comercial_privado', 'USAGE')
      and pg_catalog.has_function_privilege(
        'cercly_comercial_privado.play_puerta_invocar(text,jsonb)', 'EXECUTE')
      and not pg_catalog.has_table_privilege(
        'cercly_comercial_privado.play_recibos', 'SELECT,INSERT,UPDATE,DELETE')
      and not pg_catalog.has_table_privilege(
        'cercly_comercial_privado.derechos', 'SELECT,INSERT,UPDATE,DELETE')
    ) as preparada
    from pg_catalog.pg_roles r where r.rolname = current_user
  `;
  return fila?.preparada === true;
}
