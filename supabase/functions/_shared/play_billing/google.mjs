const paqueteCercly = 'com.cercly.cercly';
const base = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/';
const productos = new Set(['cercly_impulso_8d', 'cercly_estandar_30d', 'cercly_premium_30d']);

function segmento(valor) {
  if (typeof valor !== 'string' || !/^[!-~]{1,2048}$/.test(valor) || valor === '.' || valor === '..') {
    throw new Error('Identificador Play inválido');
  }
  return encodeURIComponent(valor);
}

/** El puerto existente se conserva. Solo admite recursos de compra de licencia. */
export function crearPlayGoogle({ autorizado = false, obtenerAcceso, solicitar = fetch }) {
  if (autorizado !== true || typeof obtenerAcceso !== 'function') {
    throw new Error('Conexión oficial Play deshabilitada');
  }

  async function pedir(paquete, ruta, signal, metodo = 'GET') {
    if (paquete !== paqueteCercly) throw new Error('Paquete Play no autorizado');
    try {
      const acceso = await obtenerAcceso(signal);
      if (typeof acceso !== 'string' || !/^[!-~]{1,8192}$/.test(acceso)) throw new Error();
      return await solicitar(base + paquete + ruta, {
        method: metodo,
        redirect: 'error',
        signal,
        headers: { authorization: 'Bearer ' + acceso, accept: 'application/json' },
      });
    } catch {
      // No propagar URL, token, OAuth ni el cuerpo del error.
      throw new Error('Google Play no disponible');
    }
  }

  async function leer(respuesta) {
    try {
      const recurso = await respuesta.json();
      if (!recurso || Array.isArray(recurso) || typeof recurso !== 'object') throw new Error();
      return recurso;
    } catch {
      throw new Error('Respuesta de Google Play no admitida');
    }
  }

  return Object.freeze({
    async obtener({ paquete, token, signal }) {
      const respuesta = await pedir(paquete, '/purchases/productsv2/tokens/' + segmento(token), signal);
      if (respuesta.status === 404 || respuesta.status === 410) return { tipo: 'no_encontrada' };
      if (!respuesta.ok) throw new Error('Google Play no disponible');
      const compra = await leer(respuesta);
      const items = compra.productLineItem;
      const opcion = Array.isArray(items) && items.length === 1 ? items[0]?.productOfferDetails : null;
      if (compra.testPurchaseContext?.fopType !== 'TEST' || opcion?.purchaseOptionId !== 'cercly-licencia' ||
          opcion.offerId || opcion.rentOfferDetails || opcion.preorderOfferDetails) {
        return { tipo: 'fuera_de_licencia' };
      }
      return { tipo: 'encontrada', compra };
    },
    async consumir({ paquete, token, producto, signal }) {
      if (!productos.has(producto)) throw new Error('Producto Play no autorizado');
      const ruta = '/purchases/products/' + producto + '/tokens/' + segmento(token) + ':consume';
      const respuesta = await pedir(paquete, ruta, signal, 'POST');
      if (!respuesta.ok) throw new Error('Consumo pendiente de confirmar');
    },
    async listarAnuladas({ paquete, pagina, signal }) {
      const consulta = new URLSearchParams({ type: '0', maxResults: '1000', includeQuantityBasedPartialRefund: 'true' });
      if (pagina !== undefined) {
        segmento(pagina);
        consulta.set('token', pagina);
      }
      const respuesta = await pedir(paquete, '/purchases/voidedpurchases?' + consulta, signal);
      if (!respuesta.ok) throw new Error('Conciliación Play no disponible');
      return leer(respuesta);
    },
  });
}
