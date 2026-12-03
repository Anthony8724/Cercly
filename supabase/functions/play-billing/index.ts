import { Buffer } from 'node:buffer';
import { crearPlayGoogle } from '../_shared/play_billing/google.mjs';
import { crearAccesoGoogle, crearVerificadorPubSub } from '../_shared/play_billing/identidad_google.mjs';
import { crearServicioComprasPlay } from '../_shared/play_billing/servicio.mjs';
import { crearPersistenciaPlay } from '../_shared/play_billing/persistencia.mjs';
import { crearManejadorPlay } from '../_shared/play_billing/http.mjs';
import { leerConfiguracionPlayLicencia, uuidPlay } from '../_shared/play_billing/entorno_licencia.mjs';
import { comprobarPuertaPlay } from '../_shared/play_billing/preparacion.mjs';

// Requiere una revisión y autorización posterior, además de secretos válidos.
const conexionOficialAprobada: boolean = false;
const deshabilitado = crearManejadorPlay({ modo: 'apagado', servicio: null, verificarSesion: null, secretoTrabajador: null });

async function configurar() {
  const configuracion = leerConfiguracionPlayLicencia((nombre: string) => Deno.env.get(nombre) ?? '');
  if (!configuracion) return deshabilitado;
  const { api, dbUrl, clavePublica, tester, secretoTrabajador, claveCustodia,
    suscripcion, identidadPublisher, identidadPubSub } = configuracion;
  const verificarSesion = async (token: string) => {
    try {
      const respuesta = await fetch(new URL('auth/v1/user', api), {
        redirect: 'error', signal: AbortSignal.timeout(5000),
        headers: { apikey: clavePublica, authorization: 'Bearer ' + token },
      });
      if (!respuesta.ok) return null;
      const { id: usuario, is_anonymous: anonimo } = await respuesta.json();
      if (usuario !== tester || anonimo === true) return null;
      const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
      return claims.sub === usuario && uuidPlay.test(claims.session_id ?? '')
        ? { usuario, sesion: claims.session_id } : null;
    } catch {
      return null;
    }
  };
  const obtenerAcceso = crearAccesoGoogle(identidadPublisher);
  const play = crearPlayGoogle({
    autorizado: conexionOficialAprobada,
    obtenerAcceso,
  });
  const verificarPubSub = crearVerificadorPubSub(identidadPubSub);
  const { default: postgres } = await import('npm:postgres@3.4.8');
  const sql = postgres(dbUrl.toString(), { ssl: 'verify-full', max: 2, connect_timeout: 5, prepare: false });
  const db = crearPersistenciaPlay(async (operacion: string, args: unknown[]) => {
    const filas = await sql`select cercly_comercial_privado.play_puerta_invocar(
      ${operacion}::text,${JSON.stringify(args)}::text::jsonb) as resultado`;
    return filas[0].resultado;
  });
  const servicio = crearServicioComprasPlay({
    play, db, claveCustodia, verificarSesion, verificarPubSub, suscripcion,
  });
  return crearManejadorPlay({
    modo: 'licencia', servicio, verificarSesion, secretoTrabajador,
    comprobarPreparacion: async () => await comprobarPuertaPlay(sql) &&
      Boolean(await obtenerAcceso(AbortSignal.timeout(4000))),
  });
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
