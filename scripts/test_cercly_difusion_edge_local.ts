// Ejecuta el handler de la Edge Function en Deno con PostgREST local real.
const ruta = Deno.args[0];
if (!ruta) throw new Error('Indica el estado de Supabase local');
const texto = (await Deno.readTextFile(ruta)).trim();
const config = JSON.parse(texto.startsWith('{') ? texto
  : texto.split('\n').find((linea) => linea.startsWith('{"DB_URL"')) ?? '{}');
if (config.API_URL !== 'http://127.0.0.1:54321' ||
    config.DB_URL !== 'postgresql://postgres:postgres@127.0.0.1:54322/postgres') {
  throw new Error('Instancia de prueba incorrecta');
}

let manejar!: (req: Request) => Promise<Response>;
Object.defineProperty(Deno, 'serve', { value: (handler: typeof manejar) => { manejar = handler; } });
await import('../supabase/functions/procesar-difusion-patrocinada/index.ts');
const secreto = crypto.randomUUID() + crypto.randomUUID();
Deno.env.set('SUPABASE_URL', config.API_URL);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', config.SERVICE_ROLE_KEY);
Deno.env.set('CERCLY_DIFUSION_WORKER_SECRET', secreto);

async function probar(modo: string | null, esperado: number, recibido = secreto, metodo = 'POST') {
  if (modo === null) Deno.env.delete('CERCLY_DIFUSION_MODO');
  else Deno.env.set('CERCLY_DIFUSION_MODO', modo);
  const respuesta = await manejar(new Request(config.API_URL + '/functions/v1/procesar-difusion-patrocinada',
    { method: metodo, headers: { 'x-cercly-worker': recibido } }));
  if (respuesta.status !== esperado) throw new Error('Estado inesperado: ' + respuesta.status);
  return respuesta;
}

await probar(null, 503);
await probar('fcm', 503);
await probar('simulado', 403, 'secreto-incorrecto');
await probar('simulado', 405, secreto, 'GET');
const resultado = await (await probar('simulado', 200)).json();
if (resultado.intentadas !== 0 || resultado.planificadas !== null) {
  throw new Error('El interruptor PostgreSQL debe estar apagado al ejecutar esta prueba');
}
console.log('PASS · Handler Deno y PostgREST local: modo apagado, FCM bloqueado, autenticación y cola desactivada');
