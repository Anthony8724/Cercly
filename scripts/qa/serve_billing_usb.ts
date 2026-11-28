// Laboratorio local. Este punto de entrada no se publica como Edge Function.
import { Buffer } from 'node:buffer';
import postgres from 'npm:postgres@3.4.8';
import { crearPersistenciaPlay } from '../../supabase/functions/_shared/play_billing/persistencia.mjs';
import { crearServicioComprasPlay } from '../../supabase/functions/_shared/play_billing/servicio.mjs';
import { crearManejadorPlay, modoBillingUsb } from '../../supabase/functions/_shared/play_billing/http.mjs';
import { uuidPlay } from '../../supabase/functions/_shared/play_billing/entorno_licencia.mjs';

const env = (nombre: string) => Deno.env.get(nombre) ?? '';
const apagado = () => Response.json({ estado: 'deshabilitado' }, { status: 503 });
const tester = env('CERCLY_USB_TESTER');
const password = env('CERCLY_USB_DB_PASSWORD');
const secretoTrabajador = env('CERCLY_USB_WORKER_SECRET');
const custodia = env('CERCLY_USB_CUSTODIA');
const claveCustodia = Buffer.from(custodia, 'base64');
const auth = 'http://127.0.0.1:9999/user';
const login = 'cercly_play_usb_login';

function configurar() {
  if (env('CERCLY_PLAY_MODO') !== modoBillingUsb || !uuidPlay.test(tester) ||
      !/^[a-f0-9]{64}$/.test(password) || !/^[a-f0-9]{64}$/.test(secretoTrabajador) ||
      claveCustodia.length !== 32 || claveCustodia.toString('base64') !== custodia ||
      ['DENO_DEPLOYMENT_ID', 'SB_REGION', 'SB_EXECUTION_ID', 'SUPABASE_URL', 'SUPABASE_DB_URL',
       'SUPABASE_SERVICE_ROLE_KEY', 'GOOGLE_APPLICATION_CREDENTIALS'].some(nombre => env(nombre))) return apagado;

  const sql = postgres({ host: '127.0.0.1', port: 5432, database: 'postgres',
    username: login, password, max: 4, connect_timeout: 3, prepare: false });
  const db = crearPersistenciaPlay(async (operacion: string, args: unknown[]) => {
    const [fila] = await sql`select cercly_comercial_privado.play_usb_puerta(
      ${operacion}::text, ${JSON.stringify(args)}::text::jsonb) as resultado`;
    return fila.resultado;
  });
  const verificarSesion = async (jwt: string) => {
    try {
      const respuesta = await fetch(auth, { redirect: 'error', signal: AbortSignal.timeout(3000),
        headers: { authorization: `Bearer ${jwt}` } });
      if (!respuesta.ok) return null;
      const { id, is_anonymous } = await respuesta.json();
      const claims = JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url').toString('utf8'));
      if (id !== tester || is_anonymous === true || claims.sub !== tester || !uuidPlay.test(claims.session_id ?? '')) {
        return null;
      }
      return { usuario: tester, sesion: claims.session_id };
    } catch {
      return null;
    }
  };

  // El único proveedor disponible lee escenarios sintéticos montados de solo lectura.
  const fixture = async () => JSON.parse(await Deno.readTextFile('/lab/play.json'));
  const consumidas = new Set<string>();
  const play = {
    async obtener({ token }: {token: string}) {
      if (!/^usb-qa-[a-f0-9-]{36}$/.test(token)) return { tipo: 'no_encontrada' };
      const compras = (await fixture()).compras;
      const compra = Object.hasOwn(compras, token) ? compras[token] : null;
      if (!compra) return { tipo: 'no_encontrada' };
      if (consumidas.has(token)) {
        compra.productLineItem[0].productOfferDetails.consumptionState = 'CONSUMPTION_STATE_CONSUMED';
      }
      return { tipo: 'encontrada', compra };
    },
    async consumir({ token }: {token: string}) { consumidas.add(token); },
    async listarAnuladas() { return { voidedPurchases: (await fixture()).anuladas }; },
  };
  const servicio = crearServicioComprasPlay({ play, db, claveCustodia, verificarSesion,
    pilotoUsb: tester, verificarPubSub: undefined, suscripcion: undefined });
  return crearManejadorPlay({
    modo: modoBillingUsb, servicio, verificarSesion, secretoTrabajador,
    comprobarPreparacion: async () => {
      const [fila] = await sql`select current_user = ${login} as login,
        pg_has_role(current_user, 'cercly_play_usb_worker', 'USAGE') as trabajador,
        cercly_comercial_privado.play_usb_puerta('verificar', ${JSON.stringify([tester])}::text::jsonb) as piloto`;
      return fila.login && fila.trabajador && fila.piloto === true;
    },
  });
}

Deno.serve(configurar());
