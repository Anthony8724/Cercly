// Auth, el despliegue y PostgreSQL deben pertenecer al mismo proyecto de licencia.
export function esEntornoPlayAislado({ api, desplegado, ref, dbUrl }) {
  return /^[a-z0-9]{20}$/.test(ref) &&
    !['aimubazregckmjchnszf', 'dlajxviqhkdcqnmczhvr'].includes(ref) &&
    api.href === `https://${ref}.supabase.co/` &&
    (desplegado === api.origin || desplegado === api.href) &&
    ['postgres:', 'postgresql:'].includes(dbUrl.protocol) &&
    dbUrl.host === `db.${ref}.supabase.co:5432` &&
    dbUrl.pathname === '/postgres' &&
    dbUrl.username === 'cercly_play_license_login' &&
    !!dbUrl.password && !dbUrl.search && !dbUrl.hash;
}
