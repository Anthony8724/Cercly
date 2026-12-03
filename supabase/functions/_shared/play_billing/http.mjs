import { timingSafeEqual, createHash } from 'node:crypto';

export const modoBillingUsb = 'billing_usb_qa_sin_rtdn';

const json = (datos, status = 200) => Response.json(datos, {
  status, headers: { 'cache-control': 'no-store' },
});
function bearer(req) {
  const cabecera = req.headers.get('authorization') ?? '';
  return /^Bearer ([\w.-]{1,8192})$/.exec(cabecera)?.[1] ?? null;
}

async function leer(req, maximo) {
  if (Number(req.headers.get('content-length')) > maximo ||
      !/^application\/json(?:;|$)/i.test(req.headers.get('content-type') ?? '') || !req.body) throw new Error();
  const reader = req.body.getReader();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let total = 0, texto = '';
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maximo) throw new Error();
      texto += decoder.decode(value, { stream: true });
    }
    return JSON.parse(texto + decoder.decode());
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export function crearManejadorPlay({
  modo = 'apagado', servicio, verificarSesion, secretoTrabajador, comprobarPreparacion = async () => false,
}) {
  const digest = valor => createHash('sha256').update(valor).digest();
  const clave = typeof secretoTrabajador === 'string' && secretoTrabajador.length >= 32
    ? digest(secretoTrabajador) : null;

  return async (req) => {
    if (!['licencia','sintetico',modoBillingUsb].includes(modo)) return json({ estado: 'deshabilitado' }, 503);
    if (req.method !== 'POST') return json({ estado: 'metodo_invalido' }, 405);
    const accion = new URL(req.url).pathname.split('/').at(-1);
    if (modo === modoBillingUsb && accion === 'rtdn') return json({ estado: 'ruta_invalida' }, 404);
    try {
      if (accion === 'procesar' || accion === 'conciliar') {
        const recibido = req.headers.get('x-cercly-worker') ?? '';
        if (!clave || recibido.length > 256 || !timingSafeEqual(clave, digest(recibido))) {
          return json({ estado: 'sin_autorizacion' }, 403);
        }
        if (accion === 'conciliar') return json(await servicio.reconciliarAnulaciones());
        return json({ estado: await servicio.procesarUno() });
      }
      if (!['estado','recibir','rtdn'].includes(accion)) return json({ estado: 'ruta_invalida' }, 404);
      const jwt = bearer(req);
      if (!jwt) return json({ estado: 'sin_autorizacion' }, 401);
      if (accion === 'estado') {
        if (!await verificarSesion(jwt)) return json({ estado: 'sin_autorizacion' }, 403);
        if ((modo === 'licencia' || modo === modoBillingUsb) && await comprobarPreparacion() !== true) {
          return json({ estado: 'no_disponible' }, 503);
        }
        return json(modo === modoBillingUsb
          ? { estado: modo, google_oficial: false } : { estado: modo });
      }
      let datos;
      try {
        datos = await leer(req, accion === 'rtdn' ? 16384 : 4096);
      } catch {
        return json({ estado: 'solicitud_invalida' }, 400);
      }
      if (accion === 'rtdn') {
        const estado = await servicio.recibirRTDN(jwt, datos);
        if (estado === 'sin_autorizacion') return json({ estado }, 403);
        if (['encolada','duplicada','evento_ignorado'].includes(estado)) {
          return new Response(null, { status: 204, headers: { 'cache-control': 'no-store' } });
        }
        return json({ estado: 'no_disponible' }, 503);
      }
      const resultado = await servicio.recibirCompra(jwt, datos);
      const estado = resultado?.estado;
      if (estado === 'sin_autorizacion') return json({ estado }, 403);
      if (estado === 'solicitud_invalida') return json({ estado }, 400);
      if (estado === 'compra_fuera_del_piloto') return json({ estado }, 422);
      if (estado === 'limite_intencion') return json({ estado }, 409);
      if (['en_cola','espera_sesion','revision','finalizado'].includes(estado)) {
        return json({ estado, solicitud_id: resultado.solicitud_id }, 202);
      }
      return json({ estado: 'no_disponible' }, 503);
    } catch {
      return json({ estado: 'no_disponible' }, 503);
    }
  };
}
