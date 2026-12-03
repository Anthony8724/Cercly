// Solo fixtures en memoria. Una reconstrucción del worker vuelve a consultar
// el mismo proveedor simulado y recupera el estado durable desde PostgreSQL.
export function crearPlaySimulado() {
  const compras = new Map();
  const anuladas = [];
  const fallos = { obtener: [], consumir: [], listarAnuladas: [] };
  const llamadas = { obtener: 0, consumir: 0, listarAnuladas: 0 };

  async function ejecutar(operacion) {
    llamadas[operacion] += 1;
    await fallos[operacion].shift()?.();
  }

  return {
    llamadas,
    fijarCompra(token, compra, tipo = 'encontrada') {
      compras.set(token, { tipo, compra: structuredClone(compra) });
    },
    anular(token, cantidad) {
      anuladas.push({ purchaseToken: token, ...(cantidad === undefined ? {} : { voidedQuantity: cantidad }) });
    },
    antes(operacion, accion) {
      fallos[operacion].push(accion);
    },
    async obtener({ token }) {
      await ejecutar('obtener');
      return structuredClone(compras.get(token) ?? { tipo: 'no_encontrada' });
    },
    async consumir({ token, producto }) {
      await ejecutar('consumir');
      const compra = compras.get(token)?.compra;
      const linea = compra?.productLineItem[0];
      if (compra?.purchaseStateContext.purchaseState !== 'PURCHASED' || linea.productId !== producto) {
        throw new Error('Consumo rechazado por el proveedor simulado');
      }
      linea.productOfferDetails.consumptionState = 'CONSUMPTION_STATE_CONSUMED';
    },
    async listarAnuladas({ pagina }) {
      await ejecutar('listarAnuladas');
      const indice = Number(pagina ?? 0);
      return {
        voidedPurchases: structuredClone(anuladas.slice(indice, indice + 2)),
        ...(indice + 2 < anuladas.length && { tokenPagination: { nextPageToken: String(indice + 2) } }),
      };
    },
  };
}
