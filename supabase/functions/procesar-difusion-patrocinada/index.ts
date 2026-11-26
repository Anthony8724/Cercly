import { crearSimulador } from '../_shared/difusion/transporte.mjs';
import { procesarDifusion } from '../_shared/difusion/procesador.mjs';

async function coincide(secreto: string, recibido: string) {
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([secreto, recibido].map(async (s) =>
    new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(s)))));
  return a.reduce((diferencia, byte, i) => diferencia | (byte ^ b[i]), 0) === 0;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response(null, { status: 405 });
  if (Deno.env.get('CERCLY_DIFUSION_MODO') !== 'simulado') return new Response(null, { status: 503 });
  const secreto = Deno.env.get('CERCLY_DIFUSION_WORKER_SECRET') ?? '';
  const recibido = req.headers.get('x-cercly-worker') ?? '';
  if (secreto.length < 32 || recibido.length > 256 || !await coincide(secreto, recibido)) {
    return new Response(null, { status: 403 });
  }
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!/^http:\/\/(kong|127\.0\.0\.1|localhost)(:\d+)?\/?$/.test(url) || !clave) {
    return new Response(null, { status: 503 });
  }
  try {
    const resultado = await procesarDifusion({
      transporte: crearSimulador(),
      async rpc(nombre: string, args: Record<string, unknown>) {
        const respuesta = await fetch(new URL('/rest/v1/rpc/' + nombre, url), {
          method: 'POST',
          redirect: 'error',
          signal: AbortSignal.timeout(12000),
          headers: { apikey: clave, authorization: 'Bearer ' + clave, 'content-type': 'application/json' },
          body: JSON.stringify(args),
        });
        if (!respuesta.ok) throw new Error('Operación de difusión local fallida');
        return respuesta.status === 204 ? null : await respuesta.json();
      },
    });
    return Response.json(resultado);
  } catch {
    return new Response(null, { status: 500 });
  }
});
