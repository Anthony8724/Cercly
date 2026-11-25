import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { setTimeout as esperar } from 'node:timers/promises';
import test from 'node:test';

import { crearPersistenciaPlay } from '../supabase/functions/_shared/play_billing/persistencia.mjs';
import { crearServicioComprasPlay } from '../supabase/functions/_shared/play_billing/servicio.mjs';
import { crearPlaySimulado } from '../supabase/functions/_shared/play_billing/simulador.mjs';
import { autenticado, consulta, invocar, json } from './test_helpers/play_billing_db.mjs';

const claveCustodia = randomBytes(32);
const suscripcion = 'projects/cercly-local/subscriptions/pruebas-play';
const db = crearPersistenciaPlay(invocar);
const digest = (token) => createHash('sha256').update(token).digest('hex');

async function fixture({ plan = 'impulso', usuario = randomUUID(), sesion = randomUUID(), preparar = true } = {}) {
  const negocio = randomUUID();
  const promocion = randomUUID();
  const solicitud = randomUUID();
  const email = `${usuario}@billing.cercly.test`;
  await consulta(`
insert into auth.users(id,email,raw_user_meta_data) values ('${usuario}','${email}','{}') on conflict (id) do nothing;
insert into auth.sessions(id,user_id,created_at) values ('${sesion}','${usuario}',now()) on conflict (id) do nothing;
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable)
values ('${negocio}','${usuario}',(select id from public.categorias order by id limit 1),
  'Comercio Billing','Dirección de prueba',0,0,'aprobado',true);
insert into public.promociones(id,establecimiento_id,titulo,fecha_inicio,fecha_fin)
values ('${promocion}','${negocio}','Oferta Billing',now() - interval '1 hour',now() + interval '2 days');
select cercly_comercial_privado.fijar_autorizacion('${usuario}','${negocio}',true);
`);
  const crear = () => autenticado(usuario,sesion,
    `select public.monetizacion_play_preparar('${negocio}','${plan}','${solicitud}');`);
  const intencion = preparar ? await crear() : null;
  return { usuario, sesion, negocio, promocion, intencion, crear };
}

function caso(f) {
  const play = crearPlaySimulado();
  const token = `synthetic-${randomUUID()}`;
  const credencial = { usuario: f.usuario, sesion: f.sesion };
  const servicio = (opciones = {}) => crearServicioComprasPlay({
    play, db, claveCustodia, suscripcion,
    verificarSesion: async (dato) => dato,
    verificarPubSub: async (dato) => dato === 'rtdn-local-verificado',
    ...opciones,
  });
  const recibir = (contexto = f.intencion, identidad = credencial) =>
    servicio().recibirCompra(identidad, { intencion: contexto.intencion_id, token });
  const compra = (estado = 'PURCHASED', campos = {}) => ({
    testPurchaseContext: { fopType: 'TEST' },
    purchaseStateContext: { purchaseState: estado },
    obfuscatedExternalAccountId: f.intencion.cuenta_opaca,
    obfuscatedExternalProfileId: f.intencion.contexto_opaco,
    productLineItem: [{
      productId: f.intencion.producto,
      productOfferDetails: { quantity: 1, consumptionState: 'CONSUMPTION_STATE_YET_TO_BE_CONSUMED' },
    }],
    ...campos,
  });
  const evento = (id, tipo = 1, datos = {}) => ({
    subscription: suscripcion,
    message: { messageId: id, data: Buffer.from(JSON.stringify({
      version: '1.0', packageName: 'com.cercly.cercly',
      oneTimeProductNotification: { version: '1.0', notificationType: tipo, purchaseToken: token },
      ...datos,
    })).toString('base64') },
  });
  const derechos = () => json(`select to_jsonb(count(*)) from cercly_comercial_privado.derechos
    where establecimiento_id = '${f.negocio}';`);
  const activos = () => json(`select to_jsonb(count(*)) from cercly_comercial_privado.derechos
    where establecimiento_id = '${f.negocio}' and periodo @> statement_timestamp();`);
  const estado = () => autenticado(f.usuario,f.sesion,
    `select public.monetizacion_play_estado('${f.intencion.intencion_id}');`);
  const adelantar = () => consulta(`update cercly_comercial_privado.play_trabajos set siguiente_en = clock_timestamp()
    where huella = '${digest(token)}' and estado = 'en_cola';`);
  return { play, token, recibir, compra, servicio, evento, derechos, activos, estado, adelantar };
}

async function aislarCola() {
  // Las verificaciones pendientes de una prueba no compiten con la siguiente.
  await consulta("update cercly_comercial_privado.play_trabajos set siguiente_en = 'infinity' where estado = 'en_cola';");
}

async function nuevoCaso(datos) {
  await aislarCola();
  const f = await fixture(datos);
  return { ...f, ...caso(f) };
}

test('PostgreSQL local y proveedor Play simulado', async (t) => {
  await t.test('RLS, grants, preparación idempotente e aislamiento por establecimiento', async () => {
    const f = await nuevoCaso();
    assert.deepEqual(await f.crear(), f.intencion);
    assert.equal(f.intencion.producto, 'cercly_impulso_8d');
    const productos = await autenticado(f.usuario,f.sesion,`select jsonb_agg(producto order by producto)
      from public.monetizacion_play_productos() where not compra_habilitada;`);
    assert.deepEqual(productos, ['cercly_estandar_30d', 'cercly_impulso_8d', 'cercly_premium_30d']);
    const otro = await fixture();
    assert.equal((await f.recibir(f.intencion,{ usuario: otro.usuario,sesion: otro.sesion })).estado,'sin_autorizacion');
    await assert.rejects(autenticado(otro.usuario,otro.sesion,
      `select public.monetizacion_play_estado('${f.intencion.intencion_id}');`), /Sin autorización/);
    await assert.rejects(autenticado(otro.usuario,otro.sesion,
      `select public.monetizacion_play_preparar('${f.negocio}','premium','${randomUUID()}');`), /Sin autorización comercial/);
    assert.equal(await json(`select to_jsonb(count(*) = 5 and bool_and(c.relrowsecurity)
      and bool_and(not has_table_privilege('authenticated',c.oid,'INSERT,SELECT,UPDATE,DELETE'))
      and bool_and(not has_table_privilege('service_role',c.oid,'SELECT')))
      from pg_class c where c.relnamespace = 'cercly_comercial_privado'::regnamespace
        and c.relkind = 'r' and c.relname like 'play_%';`), true);
    assert.equal(await json(`select to_jsonb(bool_and(not has_function_privilege('authenticated',p.oid,'execute')
      and not has_function_privilege('service_role',p.oid,'execute')))
      from pg_proc p where p.pronamespace = 'cercly_comercial_privado'::regnamespace and p.proname like 'play_%';`),
    true);
  });

  await t.test('compra aprobada, token duplicado, segunda compra y consumo único', async () => {
    const f = await nuevoCaso({ plan: 'premium' });
    assert.equal(f.intencion.producto, 'cercly_premium_30d');
    f.play.fijarCompra(f.token,f.compra());
    const primera = await f.recibir();
    const repetida = await f.recibir();
    assert.deepEqual(repetida, primera);
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.deepEqual((await f.estado()).compras, [{ estado: 'aplicada', consumida: false }]);
    await assert.rejects(autenticado(f.usuario,f.sesion,
      `select public.monetizacion_play_preparar('${f.negocio}','impulso','${randomUUID()}');`), /plan activo/);
    const segundoToken = f.token + '-segundo';
    f.play.fijarCompra(segundoToken,f.compra());
    await f.servicio().recibirCompra({ usuario: f.usuario,sesion: f.sesion },
      { intencion: f.intencion.intencion_id,token: segundoToken });
    assert.equal(await f.servicio().procesarUno(), 'consumida');
    assert.equal(await f.servicio().procesarUno(), 'incompatible');
    assert.equal(f.play.llamadas.consumir, 1);
    assert.equal(await f.derechos(), 1);
    const estado = JSON.stringify(await f.estado());
    assert.ok(!estado.includes(f.token) && !estado.includes(digest(f.token)));
    assert.equal(await json(`select to_jsonb(count(*)) from cercly_comercial_privado.play_trabajos
      where huella = '${digest(f.token)}' and sobre is not null;`), 0);
  });

  await t.test('compra pendiente espera y solo la lectura PURCHASED la activa', async () => {
    const f = await nuevoCaso({ plan: 'estandar' });
    assert.equal(f.intencion.producto, 'cercly_estandar_30d');
    f.play.fijarCompra(f.token,f.compra('PENDING'));
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'pendiente');
    assert.equal(await f.derechos(), 0);
    assert.equal(f.play.llamadas.consumir, 0);
    f.play.fijarCompra(f.token,f.compra());
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.servicio().procesarUno(), 'consumida');
    assert.equal(await f.derechos(), 1);
  });

  for (const [nombre, tipo, resultado] of [
    ['compra cancelada','encontrada','cancelada'], ['rechazo simulado','rechazada','rechazada'],
  ]) {
    await t.test(nombre + ' y aprobación posterior sin derecho', async () => {
      const f = await nuevoCaso();
      f.play.fijarCompra(f.token,f.compra('CANCELLED'),tipo);
      await f.recibir();
      assert.equal(await f.servicio().procesarUno(), resultado);
      f.play.fijarCompra(f.token,f.compra());
      assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(randomUUID())), 'encolada');
      assert.equal(await f.servicio().procesarUno(), resultado);
      assert.equal(await f.derechos(), 0);
    });
  }

  await t.test('token reutilizado para otro establecimiento no ocupa la compra auténtica', async () => {
    const f = await nuevoCaso();
    const otro = await fixture({ usuario: f.usuario,sesion: f.sesion });
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir(otro.intencion);
    assert.equal(await f.servicio().procesarUno(), 'compra_no_coincide');
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.derechos(), 1);
    assert.equal(await json(`select to_jsonb(count(*)) from cercly_comercial_privado.derechos
      where establecimiento_id = '${otro.negocio}';`), 0);
  });

  for (const [nombre, cambiar] of [
    ['producto incorrecto', (compra) => { compra.productLineItem[0].productId = 'cercly_premium_30d'; }],
    ['cuenta incorrecta', (compra) => { compra.obfuscatedExternalAccountId = randomUUID(); }],
    ['intención incorrecta', (compra) => { compra.obfuscatedExternalProfileId = randomUUID(); }],
  ]) {
    await t.test(nombre + ' en respuesta de proveedor', async () => {
      const f = await nuevoCaso();
      const compra = f.compra();
      cambiar(compra);
      f.play.fijarCompra(f.token,compra);
      await f.recibir();
      assert.equal(await f.servicio().procesarUno(), 'compra_no_coincide');
      assert.equal(await f.derechos(), 0);
    });
  }

  await t.test('respuesta sin contexto de prueba y cantidad múltiple fallan cerrado', async () => {
    for (const mutar of [
      (compra) => { delete compra.testPurchaseContext; },
      (compra) => { compra.productLineItem[0].productOfferDetails.quantity = 2; },
    ]) {
      const f = await nuevoCaso();
      const compra = f.compra();
      mutar(compra);
      f.play.fijarCompra(f.token,compra);
      await f.recibir();
      assert.equal(await f.servicio().procesarUno(), 'respuesta_no_admitida');
      assert.equal(await f.derechos(), 0);
    }
  });

  await t.test('respuesta tardía tras vencer la intención', async () => {
    const f = await nuevoCaso();
    await consulta(`update cercly_comercial_privado.intenciones
      set creada_en = now() - interval '31 minutes', vence_en = now() - interval '1 minute'
      where id = '${f.intencion.intencion_id}';`);
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'incompatible');
    assert.equal((await f.estado()).estado, 'vencida');
    assert.equal(await f.derechos(), 0);
  });

  await t.test('timeout, conexión interrumpida y recuperación de la verificación', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    f.play.antes('obtener', () => esperar(80));
    f.play.antes('obtener', () => { throw new Error('Error simulado con ' + f.token); });
    await f.recibir();
    assert.equal(await f.servicio({ plazoMs: 15 }).procesarUno(), 'proveedor_no_disponible');
    assert.equal(await f.derechos(), 0);
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'proveedor_no_disponible');
    assert.equal(await f.derechos(), 0);
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.derechos(), 1);
  });

  await t.test('RTDN autenticada, deduplicada y reconsulta estado oficial', async () => {
    const f = await nuevoCaso();
    const id = randomUUID();
    f.play.fijarCompra(f.token,f.compra('PENDING'));
    assert.equal(await f.servicio().recibirRTDN('credencial-invalida',f.evento(id)), 'sin_autorizacion');
    assert.equal(await f.servicio({ suscripcion: undefined }).recibirRTDN('rtdn-local-verificado',
      { ...f.evento(id), subscription: undefined }), 'sin_autorizacion');
    assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',
      f.evento(id,1,{ packageName: 'com.otro.paquete' })), 'evento_ignorado');
    assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(id)), 'encolada');
    assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(id)), 'duplicada');
    assert.equal(await f.servicio().procesarUno(), 'pendiente');
    assert.equal(await f.derechos(), 0);
    assert.equal(f.play.llamadas.obtener, 1);
  });

  await t.test('RTDN fuera de orden y revocación verificada conservan un solo derecho', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.servicio().procesarUno(), 'consumida');
    assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(randomUUID(),2)), 'encolada');
    assert.equal(await f.servicio().procesarUno(), 'anulacion_por_confirmar');
    assert.equal(await f.activos(), 1);
    f.play.fijarCompra(f.token,f.compra('CANCELLED'));
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'revocada');
    assert.equal(await f.activos(), 0);
    f.play.fijarCompra(f.token,f.compra());
    await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(randomUUID()));
    assert.equal(await f.servicio().procesarUno(), 'revocada');
    assert.equal(await f.derechos(), 1);
  });

  await t.test('aviso de cancelación previo impide adjudicar hasta confirmar', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(randomUUID(),2));
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'anulacion_por_confirmar');
    assert.equal(await f.servicio().procesarUno(), 'anulacion_por_confirmar');
    assert.equal(await f.derechos(), 0);
  });

  await t.test('RTDN voided pide verificación y Voided Purchases resuelve la espera', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    const evento = f.evento(randomUUID(),1,{
      oneTimeProductNotification: undefined,
      voidedPurchaseNotification: { productType: 2, refundType: 1, purchaseToken: f.token },
    });
    assert.equal(await f.servicio().recibirRTDN('rtdn-local-verificado',evento), 'encolada');
    assert.equal(await f.servicio().procesarUno(), 'anulacion_por_confirmar');
    f.play.anular(f.token);
    assert.deepEqual(await f.servicio().reconciliarAnulaciones(), { estado: 'completada', procesadas: 1 });
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'reembolsada');
    assert.equal(await f.derechos(), 0);
  });

  await t.test('reembolso paginado y repetido retira solo beneficios comerciales', async () => {
    const f = await nuevoCaso();
    const r = await fixture();
    const segundo = caso(r);
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.servicio().procesarUno(), 'consumida');

    f.play.anular(f.token);
    f.play.anular(segundo.token,1);
    f.play.anular('sintetico-anulado-sin-intencion');
    assert.deepEqual(await f.servicio().reconciliarAnulaciones(), { estado: 'completada', procesadas: 3 });
    assert.deepEqual(await f.servicio().reconciliarAnulaciones(), { estado: 'completada', procesadas: 3 });
    assert.equal(f.play.llamadas.listarAnuladas, 4);
    assert.equal(await f.activos(), 0);
    assert.equal((await f.estado()).compras[0].estado, 'reembolsada');
    assert.equal(await json(`select to_jsonb(count(*)) from cercly_comercial_privado.auditoria
      where establecimiento_id = '${f.negocio}' and accion = 'reversion_compra';`), 1);

    segundo.play.fijarCompra(segundo.token,segundo.compra());
    await segundo.recibir();
    assert.equal(await segundo.servicio().procesarUno(), 'reembolsada');
    assert.equal(await segundo.derechos(), 0);
    const lector = await fixture();
    assert.equal(await autenticado(lector.usuario,lector.sesion,`
select public.configurar_mis_alertas_geofencing(true,true);
select to_jsonb(count(*)) from public.reservar_promocion_geofencing('${f.promocion}','${randomUUID()}',
  0::double precision,0::double precision,10::double precision,statement_timestamp(),-300::smallint);
`), 1);
    assert.equal(await json(`select to_jsonb(activa) from public.promociones where id = '${f.promocion}';`), true);
  });

  await t.test('fallo de consumo, reintento y respuesta regenerada sin segundo derecho', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    f.play.antes('consumir', () => { throw new Error('Red simulada'); });
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.servicio().procesarUno(), 'consumo_por_confirmar');
    assert.equal(await f.derechos(), 1);
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'consumida');
    assert.equal(await f.derechos(), 1);
    assert.equal(f.play.llamadas.consumir, 2);
    assert.ok((await f.estado()).compras[0].consumida);
  });

  await t.test('token consumido fuera del flujo no concede un derecho nuevo', async () => {
    const f = await nuevoCaso();
    const compra = f.compra();
    compra.productLineItem[0].productOfferDetails.consumptionState = 'CONSUMPTION_STATE_CONSUMED';
    f.play.fijarCompra(f.token,compra);
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'incompatible');
    assert.equal(await f.derechos(), 0);
    assert.equal(f.play.llamadas.consumir, 0);
  });

  await t.test('consumo aceptado sin respuesta se recupera sin repetir el consumo', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    const play = { ...f.play, async consumir(args) {
      await f.play.consumir(args);
      throw new Error('Se perdió el acuse');
    } };
    assert.equal(await f.servicio({ play }).procesarUno(), 'consumo_por_confirmar');
    await f.adelantar();
    assert.equal(await f.servicio().procesarUno(), 'consumida');
    assert.equal(f.play.llamadas.consumir, 1);
    assert.equal(await f.derechos(), 1);
  });

  await t.test('cambio de sesión durante la consulta requiere recuperar con el comprador original', async () => {
    const f = await nuevoCaso();
    const otro = await fixture();
    f.play.fijarCompra(f.token,f.compra());
    f.play.antes('obtener', () => consulta(`delete from auth.sessions where id = '${f.sesion}';`));
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'sesion_cambio');
    assert.equal(await f.derechos(), 0);
    assert.equal((await f.recibir(f.intencion,{ usuario: otro.usuario,sesion: otro.sesion })).estado,'sin_autorizacion');
    const nueva = randomUUID();
    await consulta(`insert into auth.sessions(id,user_id,created_at) values ('${nueva}','${f.usuario}',now());`);
    assert.equal((await f.recibir(f.intencion,{ usuario: f.usuario,sesion: nueva })).estado,'en_cola');
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    assert.equal(await f.derechos(), 1);
  });

  await t.test('dos workers concurrentes y RTDN del mismo token dejan una adjudicación y un consumo', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    await f.servicio().recibirRTDN('rtdn-local-verificado',f.evento(randomUUID()));
    let consultas = 0;
    let liberar;
    const ambasEnProveedor = new Promise((resolve) => { liberar = resolve; });
    const barrera = async () => {
      consultas += 1;
      if (consultas === 2) liberar();
      await ambasEnProveedor;
    };
    f.play.antes('obtener',barrera);
    f.play.antes('obtener',barrera);
    const resultados = await Promise.all([f.servicio().procesarUno(),f.servicio().procesarUno()]);
    assert.equal(consultas, 2);
    assert.deepEqual(resultados, ['aplicada','aplicada']);
    assert.equal(await f.derechos(), 1);
    assert.equal(await json(`select to_jsonb(count(*)) from cercly_comercial_privado.play_trabajos
      where huella = '${digest(f.token)}' and tipo = 'consumo';`), 1);
    assert.equal(await f.servicio().procesarUno(), 'consumida');
  });

  await t.test('reinicio del proceso recupera un lease abandonado y detecta cierre viejo', async () => {
    const f = await nuevoCaso();
    f.play.fijarCompra(f.token,f.compra());
    await f.recibir();
    assert.equal(await f.servicio().procesarUno(), 'aplicada');
    const abandonado = await db.reclamar();
    assert.equal(abandonado.tipo, 'consumo');
    assert.equal(abandonado.huella, digest(f.token));
    assert.ok(!abandonado.sobre.includes(f.token));
    await consulta(`update cercly_comercial_privado.play_trabajos set lease_hasta = now() - interval '1 second'
      where id = '${abandonado.id}';`);
    const scripts = [
      "import { crearPersistenciaPlay } from './supabase/functions/_shared/play_billing/persistencia.mjs';",
      "import { crearServicioComprasPlay } from './supabase/functions/_shared/play_billing/servicio.mjs';",
      "import { crearPlaySimulado } from './supabase/functions/_shared/play_billing/simulador.mjs';",
      "import { invocar } from './scripts/test_helpers/play_billing_db.mjs';",
      "let entrada = ''; for await (const parte of process.stdin) entrada += parte;",
      "const {token,compra,clave} = JSON.parse(entrada); const play = crearPlaySimulado();",
      "play.fijarCompra(token,compra);",
      "const servicio=crearServicioComprasPlay({play,db:crearPersistenciaPlay(invocar),claveCustodia:Buffer.from(clave,'hex')});",
      "process.stdout.write(JSON.stringify([await servicio.procesarUno(),await servicio.procesarUno()]));",
    ].join('\n');
    const salida = await new Promise((resolve,reject) => {
      const proceso = spawn(process.execPath,['--input-type=module','-e',scripts],
        { stdio: ['pipe','pipe','pipe'] });
      let datos = '', error = '';
      proceso.stdout.setEncoding('utf8').on('data',(texto) => { datos += texto; });
      proceso.stderr.setEncoding('utf8').on('data',(texto) => { error += texto; });
      proceso.on('error',reject);
      proceso.stdin.on('error',reject);
      proceso.on('close',(codigo) => codigo ? reject(new Error(error)) : resolve(datos));
      proceso.stdin.end(JSON.stringify({ token: f.token,compra: f.compra(),clave: claveCustodia.toString('hex') }));
    });
    assert.deepEqual(JSON.parse(salida), ['consumida','sin_trabajo']);
    assert.equal(await db.cerrar(abandonado.id,abandonado.lease,'obsoleta','finalizado'), 'lease_perdido');
    assert.equal(await f.derechos(), 1);
  });
});
