/**
 * El transporte recibe una instalación y un recibo comercial opaco.
 * Devuelve un resultado normalizado, sin cuerpo del proveedor ni identificadores.
 */
export function crearSimulador(resolver = () => ({ estado: 'aceptada' })) {
  return Object.freeze({
    modo: 'simulado',
    async enviar({ fid, id }) {
      if (!/^qa_[A-Za-z0-9_-]{13,125}$/.test(fid)) return { estado: 'fallida' };
      return await resolver({ fid, id });
    },
  });
}

function demoraReintento(valor, ahora) {
  if (!valor) return 0;
  const segundos = /^\d+$/.test(valor)
    ? Number(valor)
    : Math.ceil((Date.parse(valor) - ahora) / 1000);
  return Number.isFinite(segundos) ? Math.min(86400, Math.max(0, segundos)) : 0;
}

/**
 * Adaptador HTTP v1. El token OAuth de vida corta debe obtenerlo el servidor.
 * La función Edge de este bloque solo admite el simulador.
 */
export function crearFcm({ habilitado = false, proyecto, obtenerAcceso, solicitar = fetch, ahora = Date.now }) {
  if (habilitado !== true) throw new Error('Transporte FCM comercial deshabilitado');
  if (typeof proyecto !== 'string' || !/^[a-z][a-z0-9-]{4,62}$/.test(proyecto) ||
      typeof obtenerAcceso !== 'function') throw new TypeError('Configuración FCM inválida');
  const endpoint = 'https://fcm.googleapis.com/v1/projects/' + proyecto + '/messages:send';
  return Object.freeze({
    modo: 'fcm',
    async enviar({ fid, id, vence_en }) {
      if (typeof fid !== 'string' || !/^[A-Za-z0-9_-]{16,128}$/.test(fid) ||
          typeof id !== 'string' || !/^[0-9a-f-]{36}$/i.test(id) ||
          !(Date.parse(vence_en) > ahora())) return { estado: 'fallida' };
      let acceso;
      try {
        acceso = await obtenerAcceso(AbortSignal.timeout(4000));
        if (typeof acceso !== 'string' || !acceso) return { estado: 'transitoria' };
      } catch {
        return { estado: 'transitoria' };
      }
      if (Date.parse(vence_en) <= ahora()) return { estado: 'fallida' };
      try {
        const respuesta = await solicitar(endpoint, {
          method: 'POST',
          redirect: 'error',
          signal: AbortSignal.timeout(8000),
          headers: { authorization: 'Bearer ' + acceso, 'content-type': 'application/json' },
          body: JSON.stringify({
            message: {
              fid,
              data: { tipo: 'difusion_patrocinada', recibo: id },
              android: { priority: 'NORMAL', ttl: '0s' },
            },
          }),
        });
        const datos = await respuesta.json().catch(() => null);
        if (respuesta.ok) return { estado: typeof datos?.name === 'string' ? 'aceptada' : 'incierta' };
        const codigo = datos?.error?.details?.find?.((x) =>
          x?.['@type'] === 'type.googleapis.com/google.firebase.fcm.v1.FcmError')?.errorCode;
        if (respuesta.status === 404 && codigo === 'UNREGISTERED') return { estado: 'no_registrada' };
        if (respuesta.status === 429 || (respuesta.status === 503 &&
            (codigo === 'UNAVAILABLE' || datos?.error?.status === 'UNAVAILABLE'))) {
          return { estado: 'transitoria', demora: demoraReintento(respuesta.headers.get('Retry-After'), ahora()) };
        }
        return { estado: respuesta.status >= 500 ? 'incierta' : 'fallida' };
      } catch {
        // Una conexión interrumpida puede haber alcanzado el proveedor.
        return { estado: 'incierta' };
      }
    },
  });
}
