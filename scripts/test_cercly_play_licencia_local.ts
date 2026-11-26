// Supabase real en loopback. Google Publisher, Pub/Sub y su token OAuth son dobles.
import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { randomBytes, randomUUID } from 'node:crypto';
import postgres from 'npm:postgres@3.4.8';
import { crearPlayGoogle } from '../supabase/functions/_shared/play_billing/google.mjs';
import { crearManejadorPlay } from '../supabase/functions/_shared/play_billing/http.mjs';
import { crearPersistenciaPlay } from '../supabase/functions/_shared/play_billing/persistencia.mjs';
import { crearServicioComprasPlay } from '../supabase/functions/_shared/play_billing/servicio.mjs';
import { comprobarPuertaPlay } from '../supabase/functions/_shared/play_billing/preparacion.mjs';

const [ruta, archivo] = Deno.args;
assert(ruta && archivo, 'Indica el estado de Supabase local y una ficha sintética nueva');
const texto = (await Deno.readTextFile(ruta)).trim();
const local = JSON.parse(texto.startsWith('{') ? texto :
  texto.split('\n').find(x => x.startsWith('{"DB_URL"')) ?? '{}');
assert.equal(local.API_URL, 'http://127.0.0.1:54321');
assert.equal(local.DB_URL, 'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const ficha = JSON.parse(await Deno.readTextFile(archivo));
for (const credencial of [ficha.titular, ficha.lector]) {
  assert(credencial.email.endsWith('@bloque6.cercly.test'));
}
const sql = postgres(local.DB_URL, { max: 3, connect_timeout: 5, prepare: false });
const claveWorker = Deno.env.get('CERCLY_TEST_PLAY_WORKER_PASSWORD') ?? '';
assert(/^[a-f0-9]{64}$/.test(claveWorker), 'Configura una clave sintética de trabajador de 32 bytes hex');
const urlWorker = new URL(local.DB_URL);
urlWorker.username = 'cercly_play_license_login';
urlWorker.password = claveWorker;
const sqlWorker = postgres(urlWorker.toString(), { max: 2, connect_timeout: 5, prepare: false });
const paquete = 'com.cercly.cercly';
const producto = 'cercly_impulso_8d';
const recibo = 'licencia-qa-' + randomUUID();
const suscripcion = 'projects/cercly-qa/subscriptions/play-rtdn';
const trabajador = randomUUID()+randomUUID();

async function post(ruta: string, datos: object, token = local.ANON_KEY, status = 200) {
  const response = await fetch(local.API_URL + ruta, {
    method:'POST', redirect:'error', signal:AbortSignal.timeout(8000),
    headers:{ apikey:local.ANON_KEY, authorization:'Bearer '+token, 'content-type':'application/json' },
    body:JSON.stringify(datos),
  });
  assert.equal(response.status, status, ruta+' devolvió '+response.status);
  return response.status === 204 ? null : await response.json();
}

try {
  const [cola] = await sql`select exists(select 1 from cercly_comercial_privado.play_trabajos
    where estado='en_cola') as ocupada`;
  assert.equal(cola.ocupada, false, 'La prueba requiere una cola sintética vacía y una clave de custodia nueva');
  assert.equal(await comprobarPuertaPlay(sql), false);
  assert.equal(await comprobarPuertaPlay(sqlWorker), true);
  console.log('PASS · PostgreSQL confirma el LOGIN de mínimo privilegio y rechaza el LOGIN genérico');
  const titular = await post('/auth/v1/token?grant_type=password', ficha.titular);
  const lector = await post('/auth/v1/token?grant_type=password', ficha.lector);
  const rpc = (nombre: string, args = {}, cuenta = titular, status = 200) =>
    post('/rest/v1/rpc/'+nombre,args,cuenta.access_token,status);
  const query = await rpc('monetizacion_play_productos');
  assert.deepEqual(query.map((x: {producto:string}) => x.producto),
    [producto,'cercly_estandar_30d','cercly_premium_30d']);
  const intencion = await rpc('monetizacion_play_preparar', {
    p_establecimiento:ficha.negocio, p_plan:'impulso', p_solicitud:randomUUID(),
  });
  const contexto = { p_cuenta:intencion.cuenta_opaca, p_contexto:intencion.contexto_opaco };
  assert.equal((await rpc('monetizacion_play_recuperar_contexto',contexto)).intencion_id,intencion.intencion_id);
  assert.equal(await rpc('monetizacion_play_recuperar_contexto',contexto,lector),null);
  const resumen = () => rpc('monetizacion_panel_resumen',{p_establecimiento:ficha.negocio});

  const verificarSesion = async (token: string) => {
    const respuesta = await fetch(local.API_URL+'/auth/v1/user', {
      headers:{ apikey:local.ANON_KEY, authorization:'Bearer '+token },
      signal:AbortSignal.timeout(5000), redirect:'error',
    });
    if (!respuesta.ok) return null;
    const usuario = (await respuesta.json()).id;
    return { usuario, sesion:JSON.parse(Buffer.from(token.split('.')[1],'base64url').toString()).session_id };
  };

  let estado = 'PENDING', consumos = 0, anuladas = false;
  const play = crearPlayGoogle({
    autorizado:true, obtenerAcceso:async () => 'oauth-de-prueba',
    solicitar:async (ruta, req) => {
      const url = new URL(String(ruta));
      assert.equal(url.origin,'https://androidpublisher.googleapis.com');
      if (url.pathname.endsWith('voidedpurchases')) {
        return Response.json({ voidedPurchases:anuladas ? [{purchaseToken:recibo}] : [] });
      }
      assert(url.pathname.includes('/tokens/'+recibo));
      if (url.pathname.endsWith(':consume')) {
        assert.equal(req?.method,'POST');
        consumos++;
        return new Response(null,{status:204});
      }
      return Response.json({
        testPurchaseContext:{fopType:'TEST'}, purchaseStateContext:{purchaseState:estado},
        obfuscatedExternalAccountId:intencion.cuenta_opaca, obfuscatedExternalProfileId:intencion.contexto_opaco,
        productLineItem:[{productId:producto, productOfferDetails:{purchaseOptionId:'cercly-licencia',quantity:1,consumptionState:consumos
          ? 'CONSUMPTION_STATE_CONSUMED' : 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED'}}],
      });
    },
  });
  const db = crearPersistenciaPlay(async (op: string, args: unknown[]) => {
    try {
      const [fila] = await sqlWorker.unsafe(
        'select cercly_comercial_privado.play_puerta_invocar($1::text,$2::text::jsonb) as resultado',
        [op, JSON.stringify(args)],
      );
      return fila.resultado;
    } catch (error) {
      const fallo = error as { code?: string; name?: string };
      console.error('Operación local fallida', op, fallo.code ?? fallo.name ?? 'desconocido');
      throw error;
    }
  });
  const servicio = crearServicioComprasPlay({ play, db, claveCustodia:randomBytes(32),
    verificarSesion, verificarPubSub:async (credencial:string) => credencial === 'oidc-sintetico', suscripcion });
  const handler = crearManejadorPlay({ modo:'sintetico', servicio, verificarSesion, secretoTrabajador:trabajador });
  const llamar = (ruta:string, datos:object, jwt:string, secreto = '') => handler(new Request(
    local.API_URL+'/functions/v1/play-billing/'+ruta,{method:'POST',body:JSON.stringify(datos),
      headers:{authorization:'Bearer '+jwt,'x-cercly-worker':secreto,'content-type':'application/json'}}));
  const procesar = async () => (await (await llamar('procesar',{},'interno',trabajador)).json()).estado;
  const envio = {intencion:intencion.intencion_id,token:recibo};
  assert.equal((await llamar('recibir',envio,lector.access_token)).status,403);
  const respuestas = await Promise.all([
    llamar('recibir',envio,titular.access_token), llamar('recibir',envio,titular.access_token),
  ]);
  assert(respuestas.every(r => r.status === 202));
  const [a,b] = await Promise.all(respuestas.map(r => r.json()));
  assert.equal(a.solicitud_id,b.solicitud_id);
  assert.equal(await procesar(),'pendiente');
  assert.equal((await resumen()).derecho_activo,null);
  console.log('PASS · Auth real, recuperación por contexto, acceso ajeno rechazado y PENDING sin derecho');

  estado='PURCHASED';
  const evento = { subscription:suscripcion, message:{ messageId:randomUUID(),
    data:Buffer.from(JSON.stringify({version:'1.0',packageName:paquete,
      oneTimeProductNotification:{version:'1.0',notificationType:1,purchaseToken:recibo}})).toString('base64'),
  }};
  assert.equal((await llamar('rtdn',evento,titular.access_token)).status,403);
  const acuses = await Promise.all([llamar('rtdn',evento,'oidc-sintetico'), llamar('rtdn',evento,'oidc-sintetico')]);
  assert(acuses.every(r => r.status === 204));
  assert((await Promise.all([procesar(),procesar()])).includes('aplicada'));
  if (consumos === 0) assert.equal(await procesar(),'consumida');
  assert.equal(consumos,1);
  assert.equal((await resumen()).derecho_activo.plan,'impulso');
  const [derechos] = await sql`select count(*)::integer n from cercly_comercial_privado.derechos
    where establecimiento_id=${ficha.negocio}::uuid`;
  assert.equal(derechos.n,1);
  console.log('PASS · RTDN duplicada, respuesta oficial simulada y un único derecho/consumo');

  anuladas=true;
  const resultado = await llamar('conciliar',{},'interno',trabajador);
  assert.equal((await resultado.json()).estado,'completada');
  assert.equal((await resumen()).derecho_activo,null);
  const [oferta] = await sql`select activa from public.promociones where id=${ficha.oferta}::uuid`;
  assert.equal(oferta.activa,true);
  console.log('PASS · Voided simulado revoca solo el derecho y conserva la promoción orgánica');
} finally {
  await Promise.all([sql.end({timeout:2}), sqlWorker.end({timeout:2})]);
}
