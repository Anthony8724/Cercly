// Supabase aislado del Bloque 6 y FIDs sintéticos. Sin acceso a Firebase.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { valor } from './test_helpers/play_billing_db.mjs';
import { crearSimulador } from '../supabase/functions/_shared/difusion/transporte.mjs';
import { procesarDifusion } from '../supabase/functions/_shared/difusion/procesador.mjs';

const api = 'http://127.0.0.1:54321';
const contenedor = 'supabase_db_cercly_b6_aislado';
const archivo = process.argv[2];
assert(archivo, 'Indica el estado JSON de Supabase local');
const texto = readFileSync(archivo, 'utf8').trim();
const config = texto.startsWith('{') ? JSON.parse(texto)
  : texto.split('\n').filter(x => x.startsWith('{"DB_URL"')).map(JSON.parse).at(-1);
assert(config?.API_URL === api &&
  config.DB_URL === 'postgresql://postgres:postgres@127.0.0.1:54322/postgres');
const marca = randomUUID();
const ciudad = 'Ciudad QA ' + marca;
const modo = { p_transporte: 'simulado' };
const pass = nombre => console.log('PASS · ' + nombre);

function sql(sentencia) {
  const r = spawnSync('podman', ['--remote=false', 'exec', '-i', contenedor,
    'psql', '-XqAt', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
  { input: sentencia, encoding: 'utf8', timeout: 10000 });
  assert.equal(r.status, 0, 'Falló una consulta en el contenedor sintético');
  return r.stdout.trim();
}

async function http(ruta, datos, cuenta, esperado) {
  const apikey = cuenta === 'servidor' ? config.SERVICE_ROLE_KEY : config.ANON_KEY;
  const r = await fetch(api + ruta, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
    headers: { apikey, Authorization: 'Bearer ' + (cuenta?.access_token ?? apikey),
      'Content-Type': 'application/json' },
    body: JSON.stringify(datos),
  });
  const body = await r.json().catch(() => null);
  assert(esperado === undefined ? r.ok : r.status === esperado, ruta.split('?')[0] +
    ' devolvió HTTP ' + r.status + (body?.code ? ' (' + body.code + ')' : ''));
  return body;
}
const rpc = (nombre, args = {}, cuenta = 'servidor', esperado) =>
  http('/rest/v1/rpc/' + nombre, args, cuenta, esperado);

async function usuario() {
  const cred = { email: randomUUID() + '@bloque7.cercly.test', password: randomBytes(20).toString('hex') };
  const alta = await http('/auth/v1/admin/users', { ...cred, email_confirm: true }, 'servidor');
  const iniciar = () => http('/auth/v1/token?grant_type=password', cred, null);
  const sesion = await iniciar();
  return { ...sesion, id: alta.id, iniciar };
}
const categoria = sql('select id from public.categorias where activa order by id limit 1;');
assert(categoria);
const anterior = JSON.parse(sql('select to_jsonb(c) from cercly_difusion_privado.configuracion c;'));
assert.equal(anterior.transporte, 'apagado', 'La instancia aislada debe iniciar con campaña comercial apagada');
sql(`update cercly_difusion_privado.configuracion set transporte='simulado',
  descanso_inicia=(clock_timestamp() at time zone 'America/Guayaquil')::time+interval '1 hour',
  descanso_termina=(clock_timestamp() at time zone 'America/Guayaquil')::time+interval '2 hours';`);

try {
  const [dueno, admin, grupo1, grupo2, grupo3, grupo4, baja] = await Promise.all(
    Array.from({ length: 7 }, () => usuario()));
  const negocio = randomUUID();
  const nuevaOferta = () => randomUUID();
  const ofertas = Array.from({ length: 6 }, nuevaOferta);
  sql(`update public.usuarios set rol='administrador' where id=${valor(admin.id)};
    insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable,ciudad,provincia)
    values(${valor(negocio)},${valor(dueno.id)},${valor(categoria)},'Comercio sintético B7','QA',0,0,'aprobado',true,${valor(ciudad)},'Carchi');
    select cercly_comercial_privado.fijar_autorizacion(${valor(dueno.id)},${valor(negocio)},true);
    insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin)
    select id,${valor(negocio)},'Oferta sintética local',now()-interval '1 hour',now()+interval '1 day'
    from unnest(array[${ofertas.map(valor).join(',')}]::uuid[]) id;`);
  const normas = await rpc('ugc_normas_publicacion', {}, dueno);
  await rpc('ugc_aceptar_normas', { p_version:normas.version, p_huella:normas.huella }, dueno);
  const intencion = await rpc('monetizacion_crear_intencion',
    { p_establecimiento: negocio, p_plan: 'premium', p_solicitud: randomUUID() }, dueno);
  sql(`select cercly_comercial_privado.registrar_resultado_compra(
    ${valor(intencion)},'simulado',${valor('b7-'+marca)},'aprobada',1500,'USD');`);
  const campanas = [];
  const asignaciones = [];
  for (const oferta of ofertas) {
    const asignacion = await rpc('monetizacion_reservar_promocion', {
      p_establecimiento: negocio, p_promocion: oferta, p_solicitud: randomUUID(),
    }, dueno);
    const revision = sql(`select revision_id from cercly_comercial_privado.asignaciones where id=${valor(asignacion)};`);
    await rpc('patrocinio_admin_decidir', { p_asignacion: asignacion, p_revision: revision,
      p_accion: 'aprobar', p_motivo: 'Aprobación sintética del patrocinio' }, admin);
    const args = { p_establecimiento: negocio, p_asignacion: asignacion, p_solicitud: randomUUID(),
      p_programada: new Date(Date.now() + 600000).toISOString() };
    const campana = await rpc('difusion_solicitar', args, dueno);
    assert.equal(await rpc('difusion_solicitar', args, dueno), campana);
    asignaciones.push({ asignacion, revision });
    campanas.push(campana);
    await rpc('difusion_decidir', { p_campana: campana, p_accion: 'aprobar', p_motivo: 'Aprobación sintética de difusión' }, admin);
  }

  const habilitar = (cuenta, habilitada) => rpc('difusion_configurar', {
    p_ciudad: ciudad, p_provincia: 'Carchi', p_categorias: [categoria],
    p_etiquetas: ['ofertas'], p_habilitada: habilitada, p_consentimiento: true,
  }, cuenta);
  const grupo = [grupo1, grupo2, grupo3, grupo4, baja];
  const dispositivos = new Map();
  for (const cuenta of grupo) {
    const vinculo = { p_instalacion: randomUUID(), p_fid: 'qa_' + randomUUID() };
    await habilitar(cuenta, true);
    await rpc('difusion_registrar_instalacion', vinculo, cuenta);
    dispositivos.set(cuenta.id, vinculo);
  }
  const segundo = { p_instalacion: randomUUID(), p_fid: 'qa_' + randomUUID() };
  await rpc('difusion_registrar_instalacion', segundo, grupo1);
  dispositivos.set(grupo1.id, segundo);
  await rpc('difusion_tomar', modo, dueno, 403);
  await rpc('difusion_panel', { p_establecimiento: negocio }, grupo1, 403);

  const activar = campana => sql(`update cercly_difusion_privado.campanas
    set programada_en=clock_timestamp()-interval '1 minute' where id=${valor(campana)};`);
  const entrega = (campana, cuenta) => sql(`select id from cercly_difusion_privado.entregas
    where campana=${valor(campana)} and usuario=${valor(cuenta.id)};`);
  const estado = id => sql(`select estado from cercly_difusion_privado.entregas where id=${valor(id)};`);
  const renovar = id => sql(`update cercly_difusion_privado.entregas set arriendo_hasta=now()-interval '1 second' where id=${valor(id)};`);
  const adelantar = id => sql(`update cercly_difusion_privado.entregas set disponible_en=now()-interval '5 minutes' where id=${valor(id)};`);
  const clave = tarea => ({ p_entrega: tarea.id, p_arriendo: tarea.arriendo });
  const panel = async i => (await rpc('difusion_panel', { p_establecimiento: negocio }, dueno))
    .campanas.find(x => x.id === campanas[i]);

  assert.equal((await panel(0)).aceptadas, null);
  activar(campanas[0]);
  assert.deepEqual((await Promise.all([rpc('difusion_planificar', modo), rpc('difusion_planificar', modo)])).sort(),
    [5, null]);
  await habilitar(baja, false);
  const anteriorALlamada = entrega(campanas[0], grupo4);
  adelantar(anteriorALlamada);
  const arrendada = await rpc('difusion_tomar', modo);
  assert.equal(arrendada.id, anteriorALlamada);
  renovar(arrendada.id);
  await rpc('difusion_mantener', modo);
  assert.equal(estado(arrendada.id), 'pendiente');
  adelantar(anteriorALlamada);
  const nueva = await rpc('difusion_tomar', modo);
  assert.equal(nueva.id, arrendada.id);
  assert.notEqual(nueva.arriendo, arrendada.arriendo);
  assert.equal(await rpc('difusion_preenvio', { ...modo, ...clave(arrendada) }), null);
  const iniciada = await rpc('difusion_preenvio', { ...modo, ...clave(nueva) });
  assert(iniciada);
  renovar(nueva.id);
  await rpc('difusion_mantener', modo);
  assert.equal(estado(nueva.id), 'incierta');
  assert.equal(await rpc('difusion_resultado', { ...clave(nueva), p_resultado: 'aceptada' }), false);

  const conteo = new Map();
  const transporte = crearSimulador(({ fid }) => {
    const veces = (conteo.get(fid) ?? 0) + 1;
    conteo.set(fid, veces);
    if (fid === dispositivos.get(grupo2.id).p_fid && veces <= 2) return { estado: 'transitoria', demora: 90 };
    if (fid === dispositivos.get(grupo3.id).p_fid) throw new Error('corte sintético');
    return { estado: 'aceptada' };
  });
  const ejecutar = () => procesarDifusion({ rpc, transporte });
  const resultados = await Promise.all([ejecutar(), ejecutar()]);
  assert.equal(resultados.reduce((total, r) => total + r.intentadas, 0), 3);
  assert.equal(conteo.get(segundo.p_fid), 1);
  assert.equal(estado(entrega(campanas[0], baja)), 'cancelada');
  assert.equal(estado(entrega(campanas[0], grupo3)), 'incierta');
  const reintento = entrega(campanas[0], grupo2);
  assert.equal(estado(reintento), 'pendiente');
  assert.equal((await ejecutar()).intentadas, 0);
  adelantar(reintento);
  assert.equal((await ejecutar()).intentadas, 1);
  adelantar(reintento);
  assert.equal((await ejecutar()).intentadas, 1);
  assert.equal(conteo.get(dispositivos.get(grupo2.id).p_fid), 3);
  assert.equal((await panel(0)).aceptadas, 2);
  assert.equal((await panel(0)).inciertas, 2);
  pass('Dos trabajadores, dos dispositivos, baja tardía, reintentos y recuperación sin duplicados');

  const id = entrega(campanas[0], grupo1);
  const abrir = (cuenta, p_apertura = false) => rpc('difusion_resolver',
    { p_entrega: id, p_instalacion: segundo.p_instalacion, p_apertura }, cuenta);
  assert.equal(await abrir(grupo2), null);
  assert.equal(await abrir(grupo1, true), null);
  assert.equal((await abrir(grupo1)).promocion, ofertas[0]);
  await Promise.all([abrir(grupo1, true), abrir(grupo1, true)]);
  assert.equal((await panel(0)).abiertas, 1);
  const otraSesion = await grupo1.iniciar();
  await rpc('difusion_registrar_instalacion', segundo, otraSesion);
  assert.equal(await abrir(otraSesion), null);
  assert.equal(await abrir(grupo1), null);
  pass('Una apertura con recibo, rechazo de reenvíos y aislamiento de sesión');

  activar(campanas[1]);
  assert.equal((await ejecutar()).intentadas, 0);
  assert.equal((await panel(1)).aceptadas, 0);
  sql(`update cercly_difusion_privado.entregas set frecuencia_en=now()-interval '2 days' where campana=${valor(campanas[0])};`);
  activar(campanas[2]);
  const segundoDia = await ejecutar();
  assert.equal(segundoDia.intentadas, 4);
  sql(`update cercly_difusion_privado.entregas set frecuencia_en=now()-interval '1 day'
    where campana=${valor(campanas[2])} and frecuencia_en is not null;`);
  activar(campanas[3]);
  const tercerDia = await ejecutar();
  assert.equal(tercerDia.intentadas, 0);
  pass('Máximo diario y dos aceptaciones o intentos de resultado incierto por siete días');

  activar(campanas[4]);
  assert.equal(await rpc('difusion_planificar', modo), 4);
  const tarea = await rpc('difusion_tomar', modo);
  await rpc('patrocinio_admin_decidir', { p_asignacion: asignaciones[4].asignacion,
    p_revision: asignaciones[4].revision, p_accion: 'retirar', p_motivo: 'Retirada sintética de patrocinio' }, admin);
  assert.equal(await rpc('difusion_preenvio', { ...modo, ...clave(tarea) }), null);
  await rpc('difusion_mantener', modo);
  assert.equal((await panel(4)).estado, 'cancelada');
  assert.equal(sql(`select activa from public.promociones where id=${valor(ofertas[4])};`), 't');
  for (const cuenta of grupo) await habilitar(cuenta, false);
  activar(campanas[5]);
  await ejecutar();
  assert.equal((await panel(5)).estado, 'sin_audiencia');
  assert.equal(conteo.has(dispositivos.get(baja.id).p_fid), false);
  pass('Retirada después de reclamar, promoción orgánica y cierre sin audiencia');
} finally {
  sql(`update cercly_difusion_privado.configuracion set transporte=${valor(anterior.transporte)},
    descanso_inicia=${valor(anterior.descanso_inicia)},descanso_termina=${valor(anterior.descanso_termina)};`);
}
