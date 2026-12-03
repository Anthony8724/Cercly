// El transporte futuro debe usar una conexión confiable y parámetros enlazados.
// El servidor nunca expone estas funciones como RPC de cliente.
export function crearPersistenciaPlay(invocar) {
  return {
    recibirCliente: (...args) => invocar('play_recibir_cliente', args),
    recibirRTDN: (...args) => invocar('play_recibir_rtdn', args),
    reclamar: () => invocar('play_reclamar', []),
    cerrar: (...args) => invocar('play_cerrar_trabajo', args),
    aplicar: (...args) => invocar('play_aplicar_observacion', args),
    confirmarConsumo: (...args) => invocar('play_confirmar_consumo', args),
    registrarAnulacion: (...args) => invocar('play_registrar_anulacion', args),
  };
}
