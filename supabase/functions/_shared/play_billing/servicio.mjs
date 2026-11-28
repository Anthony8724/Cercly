import { Buffer } from 'node:buffer';
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';

const paquete = 'com.cercly.cercly';
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const tokenValido = (token) => typeof token === 'string' && /^[!-~]{1,2048}$/.test(token);
const huella = (token) => createHash('sha256').update(token, 'utf8').digest('hex');

function custodiarTokens(clave) {
  if (!Buffer.isBuffer(clave) || clave.length !== 32) throw new Error('Clave local de custodia inválida');
  const aad = (digest) => Buffer.from(`cercly/play/v1/${paquete}/${digest}`);
  return {
    sellar(token) {
      const digest = huella(token);
      const iv = randomBytes(12);
      const cifrador = createCipheriv('aes-256-gcm', clave, iv);
      cifrador.setAAD(aad(digest));
      const cifrado = Buffer.concat([cifrador.update(token, 'utf8'), cifrador.final()]);
      return { digest, sobre: Buffer.concat([iv, cifrador.getAuthTag(), cifrado]).toString('base64url') };
    },
    abrir(digest, sobre) {
      const bytes = Buffer.from(sobre, 'base64url');
      const descifrador = createDecipheriv('aes-256-gcm', clave, bytes.subarray(0, 12));
      descifrador.setAAD(aad(digest));
      descifrador.setAuthTag(bytes.subarray(12, 28));
      const token = Buffer.concat([descifrador.update(bytes.subarray(28)), descifrador.final()]).toString('utf8');
      if (!tokenValido(token) || huella(token) !== digest) throw new Error('Recibo cifrado inválido');
      return token;
    },
  };
}

function interpretar(respuesta) {
  const compra = respuesta?.compra;
  const items = compra?.productLineItem;
  const item = items?.[0];
  const estadoPlay = compra?.purchaseStateContext?.purchaseState;
  const detalles = item?.productOfferDetails;
  if (!['encontrada','rechazada'].includes(respuesta?.tipo)
    || !compra?.testPurchaseContext || typeof compra.testPurchaseContext !== 'object'
    || !Array.isArray(items) || items.length !== 1 || detalles?.quantity !== 1
    || !uuid.test(compra.obfuscatedExternalAccountId ?? '') || !uuid.test(compra.obfuscatedExternalProfileId ?? '')
    || typeof item.productId !== 'string' || !/^cercly_[a-z0-9_]{1,60}$/.test(item.productId)
    || !['PURCHASED','PENDING','CANCELLED'].includes(estadoPlay)
    || (respuesta.tipo === 'rechazada' && estadoPlay !== 'CANCELLED')) {
    return null;
  }
  const consumo = detalles.consumptionState;
  if (estadoPlay === 'PURCHASED'
    && !['CONSUMPTION_STATE_CONSUMED','CONSUMPTION_STATE_YET_TO_BE_CONSUMED'].includes(consumo)) return null;
  return {
    cuenta: compra.obfuscatedExternalAccountId,
    contexto: compra.obfuscatedExternalProfileId,
    producto: item.productId,
    estado: respuesta.tipo === 'rechazada' ? 'rechazada'
      : { PURCHASED: 'aprobada', PENDING: 'pendiente', CANCELLED: 'cancelada' }[estadoPlay],
    consumida: consumo === 'CONSUMPTION_STATE_CONSUMED',
  };
}

function leerRtdn(entrega, suscripcion) {
  const mensaje = entrega?.message;
  if (entrega?.subscription !== suscripcion || typeof mensaje?.messageId !== 'string'
    || !/^[A-Za-z0-9._:-]{1,100}$/.test(mensaje.messageId) || typeof mensaje.data !== 'string'
    || !/^[A-Za-z0-9+/]+={0,2}$/.test(mensaje.data) || mensaje.data.length > 8192) return null;
  let datos;
  try {
    datos = JSON.parse(Buffer.from(mensaje.data, 'base64').toString('utf8'));
  } catch {
    return null;
  }
  if (datos?.packageName !== paquete || datos.version !== '1.0'
    || datos.subscriptionNotification || datos.testNotification) return null;
  const compra = datos.oneTimeProductNotification;
  const anulacion = datos.voidedPurchaseNotification;
  if (compra && !anulacion && compra.version === '1.0' && [1, 2].includes(compra.notificationType)
    && tokenValido(compra.purchaseToken)) {
    return { token: compra.purchaseToken, anulacion: compra.notificationType === 2, evento: mensaje.messageId };
  }
  if (!compra && anulacion?.productType === 2 && [1, 2].includes(anulacion.refundType)
    && tokenValido(anulacion.purchaseToken)) {
    return { token: anulacion.purchaseToken, anulacion: true, evento: mensaje.messageId };
  }
  return null;
}

async function conPlazo(operacion, plazoMs) {
  const controller = new AbortController();
  let temporizador;
  try {
    return await Promise.race([
      Promise.resolve().then(() => operacion(controller.signal)),
      new Promise((_, reject) => {
        temporizador = setTimeout(() => {
          controller.abort();
          reject(new Error('plazo_proveedor'));
        }, plazoMs);
      }),
    ]);
  } finally {
    clearTimeout(temporizador);
  }
}

/**
 * Puerto Play: obtener({ paquete, token, signal }) devuelve el recurso v2
 * empaquetado como { tipo, compra }. consumir recibe también producto.
 * listarAnuladas devuelve la página oficial. En este bloque solo se admiten
 * recursos de prueba. El llamador inyecta identidad y autenticación de Pub/Sub.
 * db invoca únicamente funciones del esquema privado con parámetros enlazados.
 */
export function crearServicioComprasPlay({
  play, db, claveCustodia, verificarSesion, verificarPubSub, suscripcion, plazoMs = 5000, pilotoUsb,
}) {
  if (!Number.isSafeInteger(plazoMs) || plazoMs < 1 || plazoMs > 10000) {
    throw new Error('Plazo de proveedor fuera de rango');
  }
  const custodia = custodiarTokens(claveCustodia);
  if (pilotoUsb !== undefined && !uuid.test(pilotoUsb)) throw new Error('Tester USB inválido');

  function interpretarUsb(respuesta) {
    return respuesta?.compra?.testPurchaseContext?.fopType === 'TEST' &&
      respuesta.compra.productLineItem?.[0]?.productOfferDetails?.purchaseOptionId === 'cercly-licencia'
      ? interpretar(respuesta) : null;
  }

  return {
    async recibirCompra(credencial, entrada) {
      let sesion;
      try {
        sesion = await verificarSesion(credencial);
      } catch {
        return { estado: 'sin_autorizacion' };
      }
      if (!uuid.test(sesion?.usuario ?? '') || !uuid.test(sesion?.sesion ?? '')) {
        return { estado: 'sin_autorizacion' };
      }
      if (!uuid.test(entrada?.intencion ?? '') || !tokenValido(entrada?.token)) return { estado: 'solicitud_invalida' };
      let contexto = [];
      if (pilotoUsb !== undefined) {
        if (sesion.usuario !== pilotoUsb) return { estado: 'sin_autorizacion' };
        try {
          const observacion = interpretarUsb(await conPlazo(
            signal => play.obtener({ paquete, token: entrada.token, signal }), plazoMs));
          if (!observacion) return { estado: 'compra_fuera_del_piloto' };
          contexto = [observacion.cuenta, observacion.contexto, observacion.producto];
        } catch {
          return { estado: 'proveedor_no_disponible' };
        }
      }
      const { digest, sobre } = custodia.sellar(entrada.token);
      return db.recibirCliente(entrada.intencion, sesion.usuario, sesion.sesion, digest, sobre, ...contexto);
    },

    async recibirRTDN(credencial, entrega) {
      if (pilotoUsb !== undefined || typeof suscripcion !== 'string' || !suscripcion) return 'sin_autorizacion';
      try {
        if (await verificarPubSub(credencial) !== true) return 'sin_autorizacion';
      } catch {
        return 'sin_autorizacion';
      }
      const mensaje = leerRtdn(entrega, suscripcion);
      if (!mensaje) return 'evento_ignorado';
      const { digest, sobre } = custodia.sellar(mensaje.token);
      return db.recibirRTDN(mensaje.evento, digest, sobre, mensaje.anulacion);
    },

    async procesarUno() {
      const trabajo = await db.reclamar();
      if (!trabajo) return 'sin_trabajo';
      const { id, lease } = trabajo;
      let token;
      try {
        token = custodia.abrir(trabajo.huella, trabajo.sobre);
      } catch {
        return db.cerrar(id, lease, 'custodia_invalida', 'revision');
      }

      let respuesta;
      try {
        respuesta = await conPlazo((signal) => play.obtener({ paquete, token, signal }), plazoMs);
      } catch {
        return db.cerrar(id, lease, 'proveedor_no_disponible', 'error_temporal');
      }
      if (respuesta?.tipo === 'no_encontrada') {
        return db.cerrar(id, lease, 'compra_por_confirmar', 'error_temporal');
      }
      const observacion = pilotoUsb === undefined ? interpretar(respuesta) : interpretarUsb(respuesta);
      if (!observacion) {
        return db.cerrar(id, lease, 'respuesta_no_admitida', 'revision');
      }
      const { cuenta, contexto, producto, estado, consumida } = observacion;
      const accion = await db.aplicar(id, lease, cuenta, contexto, producto, estado, consumida);
      if (accion === 'consumo_confirmado') return db.confirmarConsumo(id, lease);
      if (accion !== 'consumir') return accion;
      try {
        await conPlazo((signal) => play.consumir({ paquete, token, producto, signal }), plazoMs);
      } catch {
        return db.cerrar(id, lease, 'consumo_por_confirmar', 'error_temporal');
      }
      return db.confirmarConsumo(id, lease);
    },

    async reconciliarAnulaciones() {
      let pagina;
      let procesadas = 0;
      let ignoradas = 0;
      const resultado = estado => pilotoUsb === undefined
        ? { estado, procesadas } : { estado, procesadas, ignoradas };
      const vistas = new Set();
      // Sin checkpoint adelantado. Repetir el barrido de la ventana oficial es seguro.
      for (let numero = 0; numero < 100; numero += 1) {
        let respuesta;
        try {
          respuesta = await conPlazo((signal) => play.listarAnuladas({ paquete, pagina, signal }), plazoMs);
        } catch {
          return resultado('proveedor_no_disponible');
        }
        if (!respuesta || typeof respuesta !== 'object' || Array.isArray(respuesta)
          || (respuesta.voidedPurchases !== undefined && !Array.isArray(respuesta.voidedPurchases))) {
          return resultado('respuesta_no_admitida');
        }
        for (const anulada of respuesta?.voidedPurchases ?? []) {
          // Se vende una unidad. Una cantidad anulada de uno cubre la compra completa.
          if (!tokenValido(anulada?.purchaseToken)
            || (anulada.voidedQuantity !== undefined && anulada.voidedQuantity !== 1)) {
            if (pilotoUsb === undefined) return resultado('respuesta_no_admitida');
            ignoradas += 1;
            continue;
          }
          const estado = await db.registrarAnulacion(huella(anulada.purchaseToken));
          if (pilotoUsb !== undefined && estado === 'ignorada_fuera_del_piloto') ignoradas += 1;
          else procesadas += 1;
        }
        const siguiente = respuesta?.tokenPagination?.nextPageToken;
        if (siguiente === undefined) return resultado('completada');
        if (typeof siguiente !== 'string' || !siguiente || vistas.has(siguiente)) {
          return resultado('paginacion_invalida');
        }
        vistas.add(siguiente);
        pagina = siguiente;
      }
      return resultado('limite_paginas');
    },
  };
}
