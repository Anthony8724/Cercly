import { Buffer } from 'node:buffer';
import { crearPlayGoogle } from '../_shared/play_billing/google.mjs';
import { crearAccesoGoogle, crearVerificadorPubSub } from '../_shared/play_billing/identidad_google.mjs';
import { crearServicioComprasPlay } from '../_shared/play_billing/servicio.mjs';
import { crearPersistenciaPlay } from '../_shared/play_billing/persistencia.mjs';
import { crearManejadorPlay } from '../_shared/play_billing/http.mjs';

// Requiere una revisión y autorización posterior, además de secretos válidos.
const conexionOficialAprobada: boolean = false;
const deshabilitado = crearManejadorPlay({ modo: 'apagado', servicio: null, verificarSesion: null, secretoTrabajador: null });
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function configurar() {
  const env = (nombre: string) => Deno.env.get(nombre) ?? '';
  if (env('CERCLY_PLAY_MODO') !== 'licencia') return deshabilitado;
  const api = new URL(env('CERCLY_PLAY_AUTH_URL'));
  const clavePublica = env('CERCLY_PLAY_AUTH_PUBLICABLE');
  const testers = new Set(env('CERCLY_PLAY_TESTERS_SUPABASE').split(',').map(x => x.trim()));
  const secretoTrabajador = env('CERCLY_PLAY_WORKER_SECRET');
  const suscripcion = env('CERCLY_PLAY_PUBSUB_SUBSCRIPTION');
  const dbUrl = new URL(env('CERCLY_PLAY_WORKER_DB_URL'));
  const clave = Buffer.from(env('CERCLY_PLAY_CUSTODIA_BASE64'), 'base64');
  if (api.protocol !== 'https:' || api.pathname !== '/' || api.search || api.hash || api.username || api.password ||
      ['aimubazregckmjchnszf.supabase.co','dlajxviqhkdcqnmczhvr.supabase.co'].includes(api.hostname) ||
      !clavePublica.startsWith('sb_publishable_') || ![...testers].every(x => uuid.test(x)) || testers.size > 25 ||
      secretoTrabajador.length < 32 || secretoTrabajador.length > 256 ||
      !/^projects\/[a-z0-9-]+\/subscriptions\/[a-zA-Z0-9._~-]+$/.test(suscripcion) ||
      !['postgres:', 'postgresql:'].includes(dbUrl.protocol) || dbUrl.search || dbUrl.hash ||
      decodeURIComponent(dbUrl.username) !== 'cercly_play_license_login' || !dbUrl.password || clave.length !== 32) {
    return deshabilitado;
  }
  const verificarSesion = async (token: string) => {
    try {
      const respuesta = await fetch(new URL('auth/v1/user', api), {
        redirect: 'error', signal: AbortSignal.timeout(5000),
        headers: { apikey: clavePublica, authorization: 'Bearer ' + token },
      });
      if (!respuesta.ok) return null;
      const usuario = (await respuesta.json()).id;
      if (!testers.has(usuario)) return null;
      const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
      return claims.sub === usuario && uuid.test(claims.session_id ?? '')
        ? { usuario, sesion: claims.session_id } : null;
    } catch {
      return null;
    }
  };
  const play = crearPlayGoogle({
    autorizado: conexionOficialAprobada,
    obtenerAcceso: crearAccesoGoogle({
      correo: env('CERCLY_PLAY_GOOGLE_SA'),
      pem: env('CERCLY_PLAY_GOOGLE_PEM'),
    }),
  });
  const verificarPubSub = crearVerificadorPubSub({
    audiencia: env('CERCLY_PLAY_PUBSUB_AUDIENCE'),
    correo: env('CERCLY_PLAY_PUBSUB_SA'),
    sujeto: env('CERCLY_PLAY_PUBSUB_SUB'),
  });
  const { default: postgres } = await import('npm:postgres@3.4.8');
  const sql = postgres(dbUrl.toString(), { ssl: 'verify-full', max: 2, connect_timeout: 5, prepare: false });
  const db = crearPersistenciaPlay(async (operacion: string, args: unknown[]) => {
    const filas = await sql`select cercly_comercial_privado.play_puerta_invocar(
      ${operacion}::text,${JSON.stringify(args)}::text::jsonb) as resultado`;
    return filas[0].resultado;
  });
  const servicio = crearServicioComprasPlay({
    play, db, claveCustodia: clave, verificarSesion, verificarPubSub, suscripcion,
  });
  return crearManejadorPlay({ modo: 'licencia', servicio, verificarSesion, secretoTrabajador });
}

let handler: ReturnType<typeof configurar> | undefined;
Deno.serve(async (req) => {
  if (!conexionOficialAprobada) return await deshabilitado(req);
  try {
    return await (await (handler ??= configurar()))(req);
  } catch {
    return new Response(null, { status: 503 });
  }
});
