// Auth y PostgREST reales en la instancia aislada. No usa Firebase ni Android.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';

const [archivo, rutaFicha] = process.argv.slice(2);
assert(archivo && rutaFicha, 'Indica la salida local de Supabase y la ficha sintética del Bloque 6.1');
const api = 'http://127.0.0.1:54321';
const texto = readFileSync(archivo, 'utf8').trim();
const config = texto.startsWith('{') ? JSON.parse(texto)
  : texto.split('\n').filter(x => x.startsWith('{"DB_URL"')).map(JSON.parse).at(-1);
assert(config?.API_URL === api && config.DB_URL === 'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const ficha = JSON.parse(readFileSync(rutaFicha, 'utf8'));
assert([ficha.lector.email, ficha.titular.email].every(x => x.endsWith('@bloque6.cercly.test')));

function sql(sentencia) {
  const r = spawnSync('podman', ['--remote=false', 'exec', '-i', 'supabase_db_cercly_b6_aislado',
    'psql', '-XqAt', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
  { input: sentencia, encoding: 'utf8', timeout: 10000 });
  assert.equal(r.status, 0, 'Consulta local fallida');
  return r.stdout.trim();
}
async function post(ruta, args, auth) {
  const respuesta = await fetch(api+ruta, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(7000),
    headers: { apikey: config.ANON_KEY, authorization: 'Bearer '+(auth?.access_token ?? config.ANON_KEY),
      'content-type': 'application/json' },
    body: JSON.stringify(args),
  });
  if (!respuesta.ok) {
    const error = await respuesta.json().catch(() => null);
    throw new Error(ruta.split('?')[0]+' devolvió '+respuesta.status+' ('+error?.code+')');
  }
  return respuesta.status === 204 ? null : await respuesta.json();
}
const login = datos => post('/auth/v1/token?grant_type=password', datos);
const lector = await login(ficha.lector);
const titular = await login(ficha.titular);
const rpc = (metodo, args = {}, cuenta = lector) => post('/rest/v1/rpc/'+metodo, args, cuenta);
const evento = () => ({
  p_promotion_id: ficha.oferta, p_event_id: randomUUID(),
  p_latitude: 0, p_longitude: 0, p_accuracy_meters: 20,
  p_observed_at: new Date().toISOString(), p_utc_offset_minutes: -300,
});
const configurar = aceptar => rpc('proximidad_configurar_radar', {
  p_consentimiento: aceptar, p_radio: 1500, p_limite: 3,
  p_descanso_inicio: null, p_descanso_fin: null,
});
const candidatas = () => rpc('proximidad_candidatas', { p_latitud: 0, p_longitud: 0, p_radio: 500 });
const abrir = () => rpc('proximidad_puede_abrir', { p_promocion: ficha.oferta, p_establecimiento: ficha.negocio });

assert.deepEqual(JSON.parse(sql('select to_jsonb(c) from cercly_notification_private.proximidad_controles c;')),
  { unica: true, radar: false, geofencing: false, fcm: false });
assert.equal(sql('select transporte from cercly_difusion_privado.configuracion;'), 'apagado');
try {
  assert((await candidatas()).some(x => x.id === ficha.oferta));
  await configurar(true);
  assert.equal(await rpc('proximidad_reservar_radar', evento()), null);
  sql('update cercly_notification_private.proximidad_controles set radar=true,geofencing=true;');
  await rpc('configurar_mis_alertas_geofencing', { p_enabled: true, p_location_consent: true });
  const [radar, zonas] = await Promise.all([
    rpc('proximidad_reservar_radar', evento()),
    rpc('reservar_promocion_geofencing', evento()),
  ]);
  assert.equal(Number(radar !== null) + zonas.length, 1);
  const reserva = radar ?? zonas[0].reservation_id;
  const comprobar = (cuenta = lector) => rpc('proximidad_autorizar_presentacion', {p_reserva: reserva}, cuenta);
  assert.equal(await comprobar(titular), null);
  assert.equal(await comprobar(await login(ficha.lector)), null);
  const autorizadas = (await Promise.all([comprobar(), comprobar()])).filter(Boolean);
  assert.equal(autorizadas.length, 1);
  assert.equal(autorizadas[0].promotion_id, ficha.oferta);
  await rpc('proximidad_finalizar', { p_reservation_id: reserva, p_status: 'sent' });
  assert.equal(await comprobar(), null);
  assert(await abrir());
  console.log('PASS · Auth, reserva Radar/geofencing concurrente, entrega única y rechazo de otra sesión');

  await rpc('ugc_bloquear_responsable', { p_tipo: 'establecimiento', p_objetivo_id: ficha.negocio });
  assert.equal(await abrir(), false);
  assert((await candidatas()).every(x => x.id !== ficha.oferta));
  await configurar(false);
  assert.deepEqual(await rpc('reservar_promocion_geofencing', evento()), []);
  assert.equal(await rpc('proximidad_reservar_radar', evento()), null);
  console.log('PASS · Bloqueo en apertura, suspensión de ambos avisos de proximidad y difusión patrocinada apagada');
} finally {
  sql('update cercly_notification_private.proximidad_controles set radar=false,geofencing=false,fcm=false;');
}
