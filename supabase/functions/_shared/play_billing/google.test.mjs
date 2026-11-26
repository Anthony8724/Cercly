import assert from 'node:assert/strict';
import test from 'node:test';
import { generateKeyPairSync, sign, verify } from 'node:crypto';
import { crearPlayGoogle } from './google.mjs';
import { crearAccesoGoogle, crearVerificadorPubSub } from './identidad_google.mjs';
import { crearManejadorPlay } from './http.mjs';
import { crearServicioComprasPlay } from './servicio.mjs';
import { esEntornoPlayAislado, leerConfiguracionPlayLicencia } from './entorno_licencia.mjs';

const paquete = 'com.cercly.cercly';
const producto = 'cercly_impulso_8d';
const token = 'sintetico/compra?a=1';
const tiempo = 1_790_000_000;
const ids = n => 'b9100000-0000-4000-8000-' + String(n).padStart(12,'0');
const fakeCompra = (purchaseState = 'PURCHASED') => ({
  testPurchaseContext: { fopType: 'TEST' },
  purchaseStateContext: { purchaseState },
  obfuscatedExternalAccountId: ids(2),
  obfuscatedExternalProfileId: ids(3),
  productLineItem: [{ productId: producto,
    productOfferDetails: { purchaseOptionId: 'cercly-licencia', quantity: 1, consumptionState: 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED' } }],
});

test('Google está cerrado por defecto y restringe paquete, producto y segmentos', async () => {
  assert.throws(() => crearPlayGoogle({ obtenerAcceso: async () => 'local' }), /deshabilitada/);
  let solicitudes = 0;
  const play = crearPlayGoogle({ autorizado: true, obtenerAcceso: async () => 'local',
    solicitar: async () => { solicitudes++; } });
  await assert.rejects(play.obtener({ paquete: 'com.cercly.cercly.localqa', token }), /paquete/i);
  await assert.rejects(play.obtener({ paquete, token: '..' }), /inválido/);
  await assert.rejects(play.consumir({ paquete, producto: 'producto_ajeno', token }), /producto/i);
  assert.equal(solicitudes, 0);
});

test('Consulta v2 propaga PENDING y excluye respuestas sin licencia', async () => {
  let compra = fakeCompra('PENDING');
  const play = crearPlayGoogle({
    autorizado: true, obtenerAcceso: async () => 'oauth-sintetico',
    solicitar: async (url, req) => {
      assert.equal(url, 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/' +
        paquete + '/purchases/productsv2/tokens/sintetico%2Fcompra%3Fa%3D1');
      assert.equal(req.headers.authorization, 'Bearer oauth-sintetico');
      assert.equal(req.redirect, 'error');
      return Response.json(compra);
    },
  });
  assert.deepEqual(await play.obtener({ paquete, token }), { tipo: 'encontrada', compra });
  compra.productLineItem[0].productOfferDetails.purchaseOptionId = 'otra-opcion';
  assert.deepEqual(await play.obtener({ paquete, token }), { tipo: 'fuera_de_licencia' });
  compra = { ...fakeCompra(), testPurchaseContext: undefined };
  assert.deepEqual(await play.obtener({ paquete, token }), { tipo: 'fuera_de_licencia' });
});

test('Consumo y Voided usan los métodos oficiales y protegen errores', async () => {
  const llamadas = [];
  let status = 204;
  const play = crearPlayGoogle({
    autorizado: true, obtenerAcceso: async () => 'oauth-sintetico',
    solicitar: async (url, req) => {
      llamadas.push([new URL(url), req.method]);
      if (url.includes('voidedpurchases')) return Response.json({ tokenPagination: { nextPageToken: 'pagina' } });
      return new Response(status === 204 ? null : 'token que el proveedor incluyó', { status });
    },
  });
  await play.consumir({ paquete, token, producto });
  assert.match(llamadas[0][0].pathname, /products\/cercly_impulso_8d\/tokens\/sintetico%2Fcompra%3Fa%3D1:consume$/);
  assert.equal(llamadas[0][1], 'POST');
  assert.deepEqual(await play.listarAnuladas({ paquete, pagina: 'primera+pagina' }),
    { tokenPagination: { nextPageToken: 'pagina' } });
  assert.equal(llamadas[1][0].searchParams.get('token'), 'primera+pagina');
  assert.equal(llamadas[1][0].searchParams.get('type'), '0');
  assert.equal(llamadas[1][0].searchParams.get('includeQuantityBasedPartialRefund'), 'true');
  status = 503;
  await assert.rejects(play.consumir({ paquete, token, producto }), { message: 'Consumo pendiente de confirmar' });
  status = 404;
  assert.deepEqual(await play.obtener({ paquete, token }), { tipo: 'no_encontrada' });
});

const llave = generateKeyPairSync('rsa', { modulusLength: 2048 });
const correo = 'cercly-worker@example-qa.iam.gserviceaccount.com';
const audiencia = 'https://qa.cercly.test/functions/v1/play-billing/rtdn';
const sujeto = '12345678901234567';
const base64 = x => Buffer.from(JSON.stringify(x)).toString('base64url');
const claims = { iss:'https://accounts.google.com', aud:audiencia, sub:sujeto, email:correo,
  email_verified:true, iat:tiempo-60, exp:tiempo+1200 };
function jwt(datos = claims, cabecera = { alg:'RS256', kid:'sintetica' }) {
  const previo = base64(cabecera)+'.'+base64(datos);
  return previo+'.'+sign('RSA-SHA256', Buffer.from(previo), llave.privateKey).toString('base64url');
}

test('OAuth solicita un JWT de servicio acotado a Android Publisher y cachea el token', async () => {
  let consultas = 0;
  const acceder = crearAccesoGoogle({ correo, pem: llave.privateKey.export({ format:'pem',type:'pkcs8' }),
    ahora: () => tiempo*1000,
    solicitar: async (url, req) => {
      consultas++;
      assert.equal(url, 'https://oauth2.googleapis.com/token');
      const [a,b,c] = req.body.get('assertion').split('.');
      assert(verify('RSA-SHA256', Buffer.from(a+'.'+b), llave.publicKey, Buffer.from(c,'base64url')));
      const contenido = JSON.parse(Buffer.from(b,'base64url'));
      assert.equal(contenido.scope,'https://www.googleapis.com/auth/androidpublisher');
      assert.equal(contenido.iss,correo);
      assert.equal(contenido.exp-tiempo,3600);
      return Response.json({ token_type:'Bearer', access_token:'sintetico', expires_in:3600 });
    },
  });
  assert.equal(await acceder(),'sintetico');
  assert.equal(await acceder(),'sintetico');
  assert.equal(consultas,1);
});

test('RTDN exige firma Google, emisor, audiencia, identidad y caducidad', async () => {
  let consultas = 0;
  const comprobar = crearVerificadorPubSub({ audiencia, correo, sujeto, ahora: () => tiempo*1000,
    solicitar: async url => {
      consultas++;
      assert.equal(url,'https://www.googleapis.com/oauth2/v3/certs');
      return Response.json({ keys:[{ ...llave.publicKey.export({format:'jwk'}), kid:'sintetica' }] });
    } });
  const valido = jwt();
  for (const v of [
    jwt({ ...claims, aud:'https://otro.test' }), jwt({ ...claims, sub:'000000000009' }),
    jwt({ ...claims, iss:'https://otro.test' }), jwt({ ...claims, email_verified:false }),
    jwt({ ...claims, exp:tiempo }), jwt(claims,{ alg:'none', kid:'sintetica' }),
  ]) assert.equal(await comprobar(v),false);
  assert.equal(await comprobar(valido),true);
  const [a,b,c] = valido.split('.');
  assert.equal(await comprobar(a+'.'+b+'.'+(c[0] === 'a' ? 'b' : 'a')+c.slice(1)),false);
  assert.equal(consultas,1);
});

test('Handler cerrado, autorización separada y acuse RTDN solo tras persistir', async () => {
  const prefijo = 'http://127.0.0.1/functions/v1/play-billing/';
  const solicitud = (ruta, credencial, cuerpo = {}) => new Request(prefijo+ruta, {
    method:'POST', headers:{ authorization:'Bearer '+credencial, 'content-type':'application/json' },
    body:JSON.stringify(cuerpo),
  });
  const apagado = crearManejadorPlay({ modo:'apagado' });
  assert.equal((await apagado(solicitud('recibir','sesion'))).status,503);
  let eventos = 0;
  const manejador = crearManejadorPlay({ modo:'sintetico',
    verificarSesion: async jwt => jwt === 'sesion',
    servicio: {
      recibirCompra: async jwt => ({estado:jwt === 'sesion' ? 'en_cola' : 'sin_autorizacion', solicitud_id:ids(1)}),
      recibirRTDN: async jwt => {
        if (jwt !== 'google') return 'sin_autorizacion';
        return ++eventos === 1 ? 'encolada' : 'duplicada';
      },
    },
  });
  assert.equal((await manejador(solicitud('estado','sesion'))).status,200);
  assert.equal((await manejador(solicitud('procesar','sesion'))).status,403);
  assert.equal((await manejador(solicitud('recibir','no-autorizada'))).status,403);
  assert.equal((await manejador(solicitud('recibir','sesion',{token:'x'.repeat(4096)}))).status,400);
  assert.equal((await manejador(solicitud('recibir','sesion'))).status,202);
  assert.equal((await manejador(solicitud('rtdn','sesion'))).status,403);
  assert.equal((await manejador(solicitud('rtdn','google'))).status,204);
  assert.equal((await manejador(solicitud('rtdn','google'))).status,204);
});

test('Una compra real ajena al contexto de licencia nunca alcanza adjudicación ni consumo', async () => {
  let trabajo;
  const play = crearPlayGoogle({ autorizado:true, obtenerAcceso:async () => 'oauth',
    solicitar:async () => Response.json({ ...fakeCompra(), testPurchaseContext:undefined }) });
  const servicio = crearServicioComprasPlay({ play, claveCustodia:Buffer.alloc(32,3),
    verificarSesion:async () => ({usuario:ids(20),sesion:ids(21)}),
    db:{
      recibirCliente:async (_id,_u,_s,huella,sobre) => { trabajo={id:ids(22),lease:ids(23),huella,sobre}; },
      reclamar:async () => trabajo,
      cerrar:async (_id,_lease,razon,estado) => [razon,estado],
      aplicar:async () => assert.fail('La observación requería licencia'),
    } });
  await servicio.recibirCompra('sintetico',{intencion:ids(1),token});
  assert.deepEqual(await servicio.procesarUno(),['respuesta_no_admitida','revision']);
});
test('La función de licencia exige despliegue, Auth y base de datos del mismo proyecto aislado', () => {
  const ref = 'abcdefghijklmnopqrst';
  const api = new URL(`https://${ref}.supabase.co`);
  const dbUrl = new URL(`postgres://cercly_play_license_login:ficticia@db.${ref}.supabase.co:5432/postgres`);
  const entorno = { api, desplegado: api.origin, ref, dbUrl };
  assert.equal(esEntornoPlayAislado(entorno), true);
  for (const protegido of ['aimubazregckmjchnszf', 'dlajxviqhkdcqnmczhvr']) {
    const externo = new URL(`https://${protegido}.supabase.co`);
    assert.equal(esEntornoPlayAislado({ ...entorno, desplegado: externo.origin }), false);
    assert.equal(esEntornoPlayAislado({
      api: externo, desplegado: externo.origin, ref: protegido,
      dbUrl: new URL(`postgres://cercly_play_license_login:ficticia@db.${protegido}.supabase.co:5432/postgres`),
    }), false);
  }
  for (const url of [
    dbUrl.href.replace(ref, 'aimubazregckmjchnszf'),
    dbUrl.href.replace(':5432', ':6543'),
    dbUrl.href.replace('cercly_play_license_login', 'postgres'),
    dbUrl.href + '?sslmode=disable',
  ]) {
    assert.equal(esEntornoPlayAislado({ ...entorno, dbUrl: new URL(url) }), false);
  }
});

test('Configuración de licencia exige una clave del Edge, un tester y recursos Cloud del proyecto autorizado', () => {
  const ref = 'abcdefghijklmnopqrst';
  const google = 'cercly-licencia-sintetica';
  const api = `https://${ref}.supabase.co`;
  const configuracion = {
    CERCLY_PLAY_MODO: 'licencia',
    CERCLY_PLAY_LICENSE_PROJECT_REF: ref,
    CERCLY_PLAY_AUTH_URL: api,
    SUPABASE_URL: api,
    SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_sintetica"}',
    CERCLY_PLAY_AUTH_PUBLICABLE: 'sb_publishable_sintetica',
    CERCLY_PLAY_WORKER_DB_URL: `postgres://cercly_play_license_login:ficticia@db.${ref}.supabase.co:5432/postgres`,
    CERCLY_PLAY_TESTERS_SUPABASE: ids(42),
    CERCLY_PLAY_WORKER_SECRET: 'x'.repeat(43),
    CERCLY_PLAY_CUSTODIA_BASE64: Buffer.alloc(32, 7).toString('base64'),
    CERCLY_PLAY_GOOGLE_PROJECT_ID: google,
    CERCLY_PLAY_GOOGLE_SA: `publisher-qa@${google}.iam.gserviceaccount.com`,
    CERCLY_PLAY_GOOGLE_PEM: llave.privateKey.export({ format: 'pem', type: 'pkcs8' }),
    CERCLY_PLAY_PUBSUB_SUBSCRIPTION: `projects/${google}/subscriptions/play-rtdn`,
    CERCLY_PLAY_PUBSUB_AUDIENCE: api + '/functions/v1/play-billing/rtdn',
    CERCLY_PLAY_PUBSUB_SA: `rtdn-qa@${google}.iam.gserviceaccount.com`,
    CERCLY_PLAY_PUBSUB_SUB: '100000000001',
  };
  const leer = (cambios = {}) => {
    const valores = { ...configuracion, ...cambios };
    return leerConfiguracionPlayLicencia(nombre => valores[nombre] ?? '');
  };
  assert.equal(leer()?.tester, ids(42));
  for (const variable of Object.keys(configuracion)) {
    assert.equal(leer({ [variable]: '' }), null, variable);
  }
  for (const cambio of [
    { CERCLY_PLAY_AUTH_PUBLICABLE: 'sb_publishable_otro_proyecto' },
    { SUPABASE_PUBLISHABLE_KEYS: '[' },
    { CERCLY_PLAY_TESTERS_SUPABASE: ids(42) + ',' + ids(43) },
    { CERCLY_PLAY_GOOGLE_SA: 'publisher-qa@ajeno-proyecto.iam.gserviceaccount.com' },
    { CERCLY_PLAY_PUBSUB_SA: configuracion.CERCLY_PLAY_GOOGLE_SA },
    { CERCLY_PLAY_PUBSUB_SUBSCRIPTION: 'projects/ajeno-proyecto/subscriptions/play-rtdn' },
    { CERCLY_PLAY_PUBSUB_AUDIENCE: api + '.ejemplo.test/functions/v1/play-billing/rtdn' },
    { CERCLY_PLAY_CUSTODIA_BASE64: configuracion.CERCLY_PLAY_CUSTODIA_BASE64 + '=' },
    { CERCLY_PLAY_MODO: 'sintetico' },
  ]) assert.equal(leer(cambio), null, Object.keys(cambio)[0]);
});

test('Estado oficial consulta PostgreSQL solo tras Auth y rechaza un trabajador indisponible', async () => {
  let intentos = 0;
  const handler = crearManejadorPlay({
    modo: 'licencia',
    verificarSesion: async jwt => jwt === 'titular',
    comprobarPreparacion: async () => {
      intentos++;
      if (intentos === 1) throw new Error('detalle privado de PostgreSQL');
      return intentos === 3;
    },
  });
  const estado = token => handler(new Request('https://qa.example.test/play-billing/estado', {
    method: 'POST', headers: { authorization: 'Bearer ' + token },
  }));
  assert.equal((await estado('otro')).status, 403);
  assert.equal(intentos, 0);
  for (const i of [1, 2]) {
    const respuesta = await estado('titular');
    assert.equal(respuesta.status, 503);
    assert.deepEqual(await respuesta.json(), { estado: 'no_disponible' });
    assert.equal(intentos, i);
  }
  assert.deepEqual(await (await estado('titular')).json(), { estado: 'licencia' });
});
