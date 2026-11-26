// Requiere una instancia local desechable de Cercly. Sin credenciales alojadas.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { setTimeout as esperar } from 'node:timers/promises';
import { crearPersistenciaPlay } from '../supabase/functions/_shared/play_billing/persistencia.mjs';
import { crearServicioComprasPlay } from '../supabase/functions/_shared/play_billing/servicio.mjs';
import { crearPlaySimulado } from '../supabase/functions/_shared/play_billing/simulador.mjs';
import { valor } from './test_helpers/play_billing_db.mjs';

const api = 'http://127.0.0.1:54321';
const proyecto = process.env.CERCLY_TEST_LOCAL_PROJECT ?? 'cercly_b6_aislado';
assert(['cercly_b6_aislado', 'cercly_b93_aislado', 'cercly_b93_comercial'].includes(proyecto),
  'Proyecto local no autorizado');
const contenedor = 'supabase_db_' + proyecto;
const [archivo, modo, ficha] = process.argv.slice(2);
assert(modo === undefined || ['--preparar-android','--confirmar-android','--estado-android'].includes(modo),
  'Modo de ensayo desconocido');
assert(modo === undefined || ficha, 'Indica el archivo privado de la prueba Android');
assert(archivo, 'Indica la salida JSON local de supabase start o status');
const salida = readFileSync(archivo,'utf8').trim();
const config = salida.startsWith('{')
  ? JSON.parse(salida)
  : salida.split('\n').filter(linea => linea.startsWith('{"DB_URL"')).map(JSON.parse).at(-1);
assert(config?.API_URL === api &&
  config.DB_URL === 'postgresql://postgres:postgres@127.0.0.1:54322/postgres',
  'Solo se permite la configuración de la instancia local desechable');
const ids = execFileSync('podman',['--remote=false','ps','--format','{{.Names}}'],{encoding:'utf8'}).split('\n');
assert(ids.includes(contenedor), 'Falta la instancia desechable elegida');
const puertoApi = execFileSync('podman', ['--remote=false','port','supabase_kong_'+proyecto,'8000/tcp'], {encoding:'utf8'});
const puertoDb = execFileSync('podman', ['--remote=false','port',contenedor,'5432/tcp'], {encoding:'utf8'});
assert(/:54321$/m.test(puertoApi.trim()) && /:54322$/m.test(puertoDb.trim()),
  'El proyecto aislado debe ocupar los puertos verificados');

function sql(sentencia) {
  const r = spawnSync('podman',['--remote=false','exec','-i',contenedor,'psql',
    '-XqAt','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1'],
  {input: sentencia, encoding:'utf8', timeout:10000});
  if (r.status !== 0) throw new Error('Falló una operación SQL del escenario local');
  return r.stdout.trim();
}

const tiempos = new Map();

async function http(ruta, {token, admin = false, metodo = 'GET', datos, binario, esperado} = {}) {
  const clave = admin ? config.SERVICE_ROLE_KEY : config.ANON_KEY;
  const inicio = performance.now();
  const respuesta = await fetch(api + ruta,{
    method:metodo, redirect:'error', signal:AbortSignal.timeout(6000),
    headers:{apikey:clave, Authorization:'Bearer ' + (token ?? clave),
      'Content-Type':binario ? 'image/png' : 'application/json'},
    body:binario ?? (datos === undefined ? undefined : JSON.stringify(datos)),
  });
  assert(esperado === undefined ? respuesta.ok : respuesta.status === esperado,
    ruta.split('?')[0] + ' devolvió HTTP ' + respuesta.status);
  const texto = await respuesta.text();
  const rutaMetrica = ruta.split('/').at(-1);
  if (['patrocinio_catalogo','patrocinio_registrar_evento'].includes(rutaMetrica)) {
    if (!tiempos.has(rutaMetrica)) tiempos.set(rutaMetrica,[]);
    tiempos.get(rutaMetrica).push(performance.now() - inicio);
  }
  return texto ? JSON.parse(texto) : null;
}

function iniciarSesion({email,password}) {
  assert(email.endsWith('@bloque6.cercly.test'), 'Se requiere una cuenta sintética de Cercly');
  return http('/auth/v1/token?grant_type=password',{metodo:'POST',datos:{email,password}});
}

async function cuenta(nombre) {
  const email = randomUUID() + '@bloque6.cercly.test';
  const password = randomBytes(20).toString('hex');
  const usuario = await http('/auth/v1/admin/users',{admin:true,metodo:'POST',
    datos:{email,password,email_confirm:true,user_metadata:{nombre}}});
  const credenciales = {email,password};
  const iniciar = () => iniciarSesion(credenciales);
  return { ...await iniciar(), id: usuario.id, iniciar, credenciales };
}

const rpc = (nombre,cuenta,datos) => http('/rest/v1/rpc/' + nombre,
  {token:cuenta?.access_token,metodo:'POST',datos});
const pass = (etapa) => console.log('PASS · ' + etapa);
async function confirmarCompra(dueno,intencion) {
  const play = crearPlaySimulado();
  const token = 'synthetic-' + randomUUID();
  play.fijarCompra(token,{
    testPurchaseContext:{fopType:'TEST'},
    purchaseStateContext:{purchaseState:'PURCHASED'},
    obfuscatedExternalAccountId:intencion.cuenta_opaca,
    obfuscatedExternalProfileId:intencion.contexto_opaco,
    productLineItem:[{productId:intencion.producto,
      productOfferDetails:{quantity:1,consumptionState:'CONSUMPTION_STATE_YET_TO_BE_CONSUMED'}}],
  });
  const servicio = crearServicioComprasPlay({
    play, claveCustodia:randomBytes(32),
    db:crearPersistenciaPlay(async (nombre,args) => {
      assert(/^play_[a-z_]+$/.test(nombre));
      return JSON.parse(sql(`select to_jsonb(cercly_comercial_privado.${nombre}(${args.map(valor).join(',')}));`));
    }),
    verificarSesion:async (jwt)=>{
      const perfil = await http('/auth/v1/user',{token:jwt});
      const claims = JSON.parse(Buffer.from(jwt.split('.')[1],'base64url'));
      return {usuario:perfil.id,sesion:claims.session_id};
    },
  });
  await servicio.recibirCompra(dueno.access_token,{intencion:intencion.intencion_id,token});
  assert.equal(await servicio.procesarUno(),'aplicada');
  assert.equal(await servicio.procesarUno(),'consumida');
}


if (modo === '--confirmar-android' || modo === '--estado-android') {
  const datos = JSON.parse(readFileSync(ficha,'utf8'));
  const titular = await iniciarSesion(datos.titular);
  const {negocio} = datos;
  const resumen = () => rpc('monetizacion_panel_resumen',titular,{p_establecimiento:negocio});
  if (modo === '--confirmar-android') {
    const solicitud = sql(`
select i.solicitud_id from cercly_comercial_privado.intenciones i
join cercly_comercial_privado.play_intenciones e on e.intencion_id = i.id
where i.comprador_id=${valor(titular.user.id)} and i.establecimiento_id=${valor(negocio)}
and i.codigo_plan='premium' and i.estado='pendiente' and i.vence_en>now()
order by i.creada_en desc limit 1;
`);
    assert(solicitud, 'Prepara una intención Premium desde el panel antes de confirmar');
    const intencion = await rpc('monetizacion_play_preparar',titular,
      {p_establecimiento:negocio,p_plan:'premium',p_solicitud:solicitud});
    await confirmarCompra(titular,intencion);
    assert.equal((await resumen()).derecho_activo?.disponibles,9);
    pass('Intención del panel confirmada con el adaptador Play simulado');
  } else {
    const estado = await resumen();
    const historial = await rpc('patrocinio_historial',titular,{p_establecimiento:negocio});
    const metricas = await rpc('patrocinio_estadisticas',titular,{p_establecimiento:negocio});
    const publicas = await rpc('patrocinio_catalogo',null,
      {p_superficie:'promociones',p_ciudad:'Tulcán',p_busqueda:datos.marca});
    const inicio = await rpc('patrocinio_catalogo',null,
      {p_superficie:'inicio',p_ciudad:'Tulcán',p_busqueda:datos.marca});
    const organica = await http('/rest/v1/promociones?select=id&id=eq.'+encodeURIComponent(datos.oferta));
    console.log(JSON.stringify({
      plan:estado.derecho_activo?.plan ?? null,
      cupos:estado.derecho_activo?.disponibles ?? null,
      consumidos:estado.derecho_activo?.consumidos ?? null,
      campañas:historial.map(({estado})=>estado),
      impresiones:metricas.impresiones ?? null, aperturas:metricas.aperturas ?? null,
      patrocinadas:publicas.length, inicio:inicio.length, organica:organica.length===1,
    },null,2));
  }
  process.exit(0);
}

const marca = randomUUID();
const dueno = await cuenta('Titular sintético');
const admin = modo === '--preparar-android' ? dueno : await cuenta('Moderación sintética');
const lector = await cuenta('Lector sintético');
const ajeno = modo === '--preparar-android' ? null : await cuenta('Otro titular sintético');
const negocio = randomUUID();
const ofertas = Array.from({length:modo === '--preparar-android' ? 1 : 4},()=>randomUUID());
const nombreOferta = (i) => 'Oferta ' + marca + ' ' + i;
const nombreNegocio = modo === '--preparar-android'
  ? 'Comercio QA ' + marca.slice(0,8) : 'Comercio sintético';
sql(`
update public.usuarios set rol='administrador' where id=${valor(admin.id)};
insert into public.establecimientos(id,propietario_id,categoria_id,nombre,direccion,latitud,longitud,estado,publicable,ciudad,provincia)
values (${valor(negocio)},${valor(dueno.id)},(select id from public.categorias order by id limit 1),
${valor(nombreNegocio)},'Dirección sintética',0,0,'aprobado',true,'Tulcán','Carchi');
select cercly_comercial_privado.fijar_autorizacion(${valor(dueno.id)},${valor(negocio)},true);
`);
const caps = await rpc('mis_capacidades',dueno,{});
assert.equal(caps[0].propietario,true);
assert.equal((await rpc('mis_capacidades',admin,{}))[0].administrador,true);
assert.equal((await rpc('mis_capacidades',lector,{}))[0].propietario,false);
const normas = await rpc('ugc_normas_publicacion',dueno,{});
await rpc('ugc_aceptar_normas',dueno,{p_version:normas.version,p_huella:normas.huella});
pass('Auth real, sesiones distintas y capacidades de usuario, propietario y administración');

const rutaImagen = dueno.id + '/' + negocio + '/' + ofertas[0] + '.png';
await http('/storage/v1/object/promociones-imagenes/' + rutaImagen, {
  token:dueno.access_token,metodo:'POST',
  binario:Buffer.from('iVBORw0KGgoAAAANSUhEUgAAACAAAAAQCAIAAAD4YuoOAAAAIklEQVR4nGNQzphKEkpYd4wkxDBqwagFoxaMWjBqwVCwAABzTvQfzEQZYwAAAABJRU5ErkJggg==','base64'),
});
for (let i=0;i<ofertas.length;i++) {
  await http('/rest/v1/promociones',{
    token:dueno.access_token,metodo:'POST',
    datos:{id:ofertas[i],establecimiento_id:negocio,titulo:nombreOferta(i),
      descripcion:'Condiciones sintéticas',fecha_inicio:new Date(Date.now()-60000).toISOString(),
      fecha_fin:new Date(Date.now()+3600000).toISOString(),
      ...(i===0 ? {imagen_ruta_storage:rutaImagen} : {})},
  });
}

if (modo === '--preparar-android') {
  writeFileSync(ficha,JSON.stringify({
    titular:dueno.credenciales, lector:lector.credenciales, negocio,
    nombreNegocio, oferta:ofertas[0], titulo:nombreOferta(0), marca,
  },null,2),{flag:'wx',mode:0o600});
  console.log('Fixture Android escrito en el archivo privado indicado.');
  process.exit(0);
}

const planes = await rpc('monetizacion_planes',dueno,{});
assert.equal(planes.length,3);
const intencion = await rpc('monetizacion_play_preparar',dueno,
  {p_establecimiento:negocio,p_plan:'premium',p_solicitud:randomUUID()});
await confirmarCompra(dueno,intencion);
const resumen = () => rpc('monetizacion_panel_resumen',dueno,{p_establecimiento:negocio});
assert.equal((await resumen()).derecho_activo.disponibles,9);
pass('Intención HTTP, compra Play simulada y derecho Premium confirmado');

const reservar = (indice) => rpc('monetizacion_reservar_promocion',dueno,
  {p_establecimiento:negocio,p_promocion:ofertas[indice],p_solicitud:randomUUID()});
async function decidir(id,accion) {
  const cola = await rpc('patrocinio_admin_pendientes',admin,{p_pendientes:false});
  const actual = cola.find((fila)=>fila.id===id);
  assert(actual,'Campaña visible al moderador');
  await rpc('patrocinio_admin_decidir',admin,{p_asignacion:id,p_revision:actual.revision_id,
    p_accion:accion,p_motivo:'Decisión sintética del recorrido local'});
}
await decidir(await reservar(1),'rechazar');
const cancelada = await reservar(2);
await rpc('patrocinio_accion_propietario',dueno,{p_establecimiento:negocio,p_asignacion:cancelada,p_accion:'cancelar'});
assert.equal((await resumen()).derecho_activo.disponibles,9);
const asignacion = await reservar(0);
await decidir(asignacion,'aprobar');
assert.equal((await resumen()).derecho_activo.consumidos,1);
pass('Storage real y ciclo de reserva, rechazo, cancelación y aprobación de versión');

const catalogo = (cuenta,superficie) => rpc('patrocinio_catalogo',cuenta,
  {p_superficie:superficie,p_ciudad:'Tulcán',p_busqueda:marca});
const [fila] = await catalogo(lector,'promociones');
assert.equal(fila.asignacion_id,asignacion);
assert.equal(fila.imagen_ruta_storage,rutaImagen);
assert.equal((await catalogo(lector,'inicio'))[0].asignacion_id,asignacion);
assert.equal((await catalogo(dueno,'inicio'))[0].exposicion,undefined);
const firmaImagen = await http('/storage/v1/object/sign/promociones-imagenes/' + rutaImagen,
  {metodo:'POST',token:lector.access_token,datos:{expiresIn:60}});
assert(firmaImagen.signedURL?.startsWith('/object/sign/'));
const imagen = await fetch(api + '/storage/v1' + firmaImagen.signedURL,
  {redirect:'error',signal:AbortSignal.timeout(6000)});
assert(imagen.ok && (await imagen.arrayBuffer()).byteLength > 0);
assert.equal(await rpc('patrocinio_publico_vigente',lector,{p_asignacion:asignacion}),true);
const evento = (cuenta,exposicion,tipo) => rpc('patrocinio_registrar_evento',cuenta,{p_exposicion:exposicion,p_tipo:tipo});
assert.equal(await evento(ajeno,fila.exposicion,'apertura'),'invalida');
const ultima = fila.exposicion.at(-1)==='0' ? '1' : '0';
assert.equal(await evento(lector,fila.exposicion.slice(0,-1)+ultima,'apertura'),'invalida');
await esperar(1100);
assert.deepEqual((await Promise.all([evento(lector,fila.exposicion,'impresion'),
  evento(lector,fila.exposicion,'impresion')])).sort(),['duplicado','registrado']);
assert.equal(await evento(lector,fila.exposicion,'apertura'),'registrado');
const lectorSegundo = await lector.iniciar();
const segunda = (await catalogo(lectorSegundo,'promociones'))[0].exposicion;
assert.equal(await evento(lectorSegundo,segunda,'apertura'),'duplicado');
const stats = await rpc('patrocinio_estadisticas',dueno,{p_establecimiento:negocio});
assert.equal(stats.impresiones,1);
assert.equal(stats.aperturas,1);
assert.equal(stats.superficies[0].superficie,'promociones');
await assert.rejects(fetch(api + '/rest/v1/',{signal:AbortSignal.abort()}),{name:'AbortError'});
const duenoSegundo = await dueno.iniciar();
assert.deepEqual(await rpc('patrocinio_estadisticas',duenoSegundo,{p_establecimiento:negocio}),stats);
await http('/rest/v1/rpc/patrocinio_estadisticas',{token:ajeno.access_token,metodo:'POST',
  datos:{p_establecimiento:negocio},esperado:403});
pass('Dos sesiones, prueba falsificada, deduplicación concurrente y métricas del propietario');

const bloqueable = (await catalogo(lector,'inicio'))[0].exposicion;
await rpc('ugc_bloquear_responsable',lector,{p_tipo:'promocion',p_objetivo_id:ofertas[0]});
assert.equal((await catalogo(lector,'inicio')).length,0);
assert.equal(await evento(lector,bloqueable,'apertura'),'no_elegible');
await rpc('ugc_desbloquear',lector,{p_bloqueado_id:dueno.id});
const ultimaValida = (await catalogo(lector,'inicio'))[0].exposicion;
await decidir(asignacion,'retirar');
assert.equal((await catalogo(lector,'promociones')).length,0);
assert.equal(await evento(lector,ultimaValida,'apertura'),'no_elegible');
assert.equal((await http('/rest/v1/promociones?select=id&id=eq.'+ofertas[0],{token:lector.access_token})).length,1);
const futura = await reservar(3);
await decidir(futura,'aprobar');
sql(`update cercly_comercial_privado.derechos set inicia_en=now()-interval '31 days',
vence_en=now()-interval '1 day' where establecimiento_id=${valor(negocio)};`);
assert.equal((await catalogo(lector,'inicio')).length,0);
assert.equal((await rpc('patrocinio_estadisticas',dueno,{p_establecimiento:negocio})).nivel,'gratuitas');
sql(`select cercly_comercial_privado.fijar_autorizacion(${valor(dueno.id)},${valor(negocio)},false);`);
await http('/rest/v1/rpc/patrocinio_estadisticas',{token:dueno.access_token,metodo:'POST',
  datos:{p_establecimiento:negocio},esperado:403});
pass('Bloqueo, retirada, oferta orgánica, vencimiento y revocación de autorización');

for (const [nombre,muestras] of tiempos) {
  muestras.sort((a,b)=>a-b);
  console.log(`HTTP local · ${nombre} · ${muestras.length} solicitudes · mediana ${muestras[Math.floor(muestras.length/2)].toFixed(1)} ms`);
}
