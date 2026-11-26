import assert from 'node:assert/strict';
import test from 'node:test';
import { crearFcm, crearSimulador } from './transporte.mjs';
import { procesarDifusion } from './procesador.mjs';

const id = 'b7100000-0000-4000-8000-000000000123';
const fid = 'qa_dispositivo_sintetico';
const entrega = { id, fid, vence_en: '2026-11-26T13:00:00Z' };
const opciones = {
  habilitado: true,
  proyecto: 'cercly-qa',
  obtenerAcceso: async () => 'oauth-sintetico',
  ahora: () => Date.parse('2026-11-26T12:00:00Z'),
};

test('transporte FCM requiere habilitación explícita', () => {
  assert.throws(() => crearFcm({ ...opciones, habilitado: false }), /deshabilitado/);
});
test('FCM HTTP v1 usa FID, recibo de datos y TTL cero', async () => {
  const fcm = crearFcm({ ...opciones, solicitar: async (url, req) => {
    assert.equal(url, 'https://fcm.googleapis.com/v1/projects/cercly-qa/messages:send');
    assert.equal(req.headers.authorization, 'Bearer oauth-sintetico');
    assert.equal(req.redirect, 'error');
    assert.deepEqual(JSON.parse(req.body), { message: {
      fid, data: { tipo: 'difusion_patrocinada', recibo: id },
      android: { priority: 'NORMAL', ttl: '0s' },
    } });
    return Response.json({ name: 'projects/cercly-qa/messages/sintetico' });
  } });
  assert.deepEqual(await fcm.enviar(entrega), { estado: 'aceptada' });
});
test('FCM acepta Retry-After por segundos o cabecera de fecha', async () => {
  for (const [valor, demora] of [['90', 90], ['Thu, 26 Nov 2026 12:02:00 GMT', 120]]) {
    const fcm = crearFcm({ ...opciones, solicitar: async () =>
      Response.json({}, { status: 429, headers: { 'Retry-After': valor } }) });
    assert.deepEqual(await fcm.enviar(entrega), { estado: 'transitoria', demora });
  }
});
test('FCM distingue UNREGISTERED de errores indefinidos', async () => {
  const fcm = (solicitar) => crearFcm({ ...opciones, solicitar });
  const resp = (status, errorCode) => Response.json({ error: { details: [{
    '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode,
  }] } }, { status });
  assert.deepEqual(await fcm(async () => resp(404, 'UNREGISTERED')).enviar(entrega), { estado: 'no_registrada' });
  assert.deepEqual(await fcm(async () => resp(404, 'NOT_FOUND')).enviar(entrega), { estado: 'fallida' });
  assert.deepEqual(await fcm(async () => resp(503, 'UNAVAILABLE')).enviar(entrega), { estado: 'transitoria', demora: 0 });
  assert.deepEqual(await fcm(async () => resp(500, 'INTERNAL')).enviar(entrega), { estado: 'incierta' });
  assert.deepEqual(await fcm(async () => { throw Error(); }).enviar(entrega), { estado: 'incierta' });
});
test('un error OAuth, una campaña vencida o un FID no sintético no provoca envío', async () => {
  let solicitudes = 0;
  const fcm = crearFcm({ ...opciones, obtenerAcceso: async () => { throw Error(); },
    solicitar: async () => solicitudes++ });
  assert.equal((await fcm.enviar(entrega)).estado, 'transitoria');
  assert.equal((await fcm.enviar({ ...entrega, vence_en: '2025-01-01' })).estado, 'fallida');
  assert.equal(solicitudes, 0);
  assert.deepEqual(await crearSimulador().enviar({ ...entrega, fid: 'dispositivo_no_sintetico' }), { estado: 'fallida' });
});
test('procesador finaliza una excepción del adaptador como incierta sin exponer datos', async () => {
  let reclamada = false;
  let final;
  const estado = await procesarDifusion({
    transporte: crearSimulador(async () => { throw Error('detalle privado'); }),
    async rpc(nombre, args) {
      if (nombre === 'difusion_tomar' && !reclamada) {
        reclamada = true;
        return { id, arriendo: 'lease' };
      }
      if (nombre === 'difusion_preenvio') return entrega;
      if (nombre === 'difusion_resultado') final = args;
      return null;
    },
  });
  assert.equal(estado.intentadas, 1);
  assert.deepEqual(final, { p_entrega: id, p_arriendo: 'lease', p_resultado: 'incierta', p_reintento_seg: 0 });
});
