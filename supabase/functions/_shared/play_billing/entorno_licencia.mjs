import { Buffer } from 'node:buffer';

const proyectosProtegidos = new Set(['aimubazregckmjchnszf', 'dlajxviqhkdcqnmczhvr']);
export const uuidPlay = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Auth, el despliegue y PostgreSQL deben pertenecer al mismo proyecto de licencia.
export function esEntornoPlayAislado({ api, desplegado, ref, dbUrl }) {
  return /^[a-z0-9]{20}$/.test(ref) &&
    !proyectosProtegidos.has(ref) &&
    api.href === `https://${ref}.supabase.co/` &&
    (desplegado === api.origin || desplegado === api.href) &&
    ['postgres:', 'postgresql:'].includes(dbUrl.protocol) &&
    dbUrl.host === `db.${ref}.supabase.co:5432` &&
    dbUrl.pathname === '/postgres' &&
    dbUrl.username === 'cercly_play_license_login' &&
    !!dbUrl.password && !dbUrl.search && !dbUrl.hash;
}

export function leerConfiguracionPlayLicencia(env) {
  if (env('CERCLY_PLAY_MODO') !== 'licencia') return null;
  try {
    const ref = env('CERCLY_PLAY_LICENSE_PROJECT_REF');
    const api = new URL(env('CERCLY_PLAY_AUTH_URL'));
    const dbUrl = new URL(env('CERCLY_PLAY_WORKER_DB_URL'));
    const publicables = JSON.parse(env('SUPABASE_PUBLISHABLE_KEYS'));
    const clavePublica = env('CERCLY_PLAY_AUTH_PUBLICABLE');
    const tester = env('CERCLY_PLAY_TESTERS_SUPABASE').trim().toLowerCase();
    const secretoTrabajador = env('CERCLY_PLAY_WORKER_SECRET');
    const custodia = env('CERCLY_PLAY_CUSTODIA_BASE64');
    const proyectoGoogle = env('CERCLY_PLAY_GOOGLE_PROJECT_ID');
    const suscripcion = env('CERCLY_PLAY_PUBSUB_SUBSCRIPTION');
    const audiencia = env('CERCLY_PLAY_PUBSUB_AUDIENCE');
    const publisher = env('CERCLY_PLAY_GOOGLE_SA');
    const push = env('CERCLY_PLAY_PUBSUB_SA');
    const sujeto = env('CERCLY_PLAY_PUBSUB_SUB');
    const pem = env('CERCLY_PLAY_GOOGLE_PEM');

    const identidadDelProyecto = correo => {
      const [nombre, dominio, sobra] = correo.split('@');
      return sobra === undefined && dominio === proyectoGoogle + '.iam.gserviceaccount.com' &&
        /^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(nombre);
    };
    if (!esEntornoPlayAislado({ api, desplegado: env('SUPABASE_URL'), ref, dbUrl }) ||
        !publicables || typeof publicables !== 'object' || Array.isArray(publicables) ||
        !/^sb_publishable_[A-Za-z0-9_-]+$/.test(clavePublica) ||
        !Object.values(publicables).includes(clavePublica) ||
        !uuidPlay.test(tester) || !/^[A-Za-z0-9_-]{43,128}$/.test(secretoTrabajador) ||
        !/^[A-Za-z0-9+/]{43}=$/.test(custodia) ||
        !/^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(proyectoGoogle) ||
        !identidadDelProyecto(publisher) || !identidadDelProyecto(push) || publisher === push ||
        !/^\d{10,40}$/.test(sujeto) ||
        !pem || !suscripcion.startsWith(`projects/${proyectoGoogle}/subscriptions/`) ||
        !/^[A-Za-z][A-Za-z0-9._~-]{2,254}$/.test(suscripcion.split('/').at(-1)) ||
        suscripcion.split('/').length !== 4 ||
        audiencia !== api.origin + '/functions/v1/play-billing/rtdn') return null;

    const claveCustodia = Buffer.from(custodia, 'base64');
    if (claveCustodia.length !== 32 || claveCustodia.toString('base64') !== custodia) return null;
    return { api, dbUrl, clavePublica, tester, secretoTrabajador, claveCustodia, suscripcion,
      identidadPublisher: { correo: publisher, pem },
      identidadPubSub: { audiencia, correo: push, sujeto } };
  } catch {
    return null;
  }
}
