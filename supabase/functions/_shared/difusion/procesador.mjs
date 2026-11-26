const resultados = new Set(['aceptada', 'transitoria', 'no_registrada', 'fallida', 'incierta']);

export async function procesarDifusion({ rpc, transporte, limite = 20 }) {
  const modo = transporte.modo;
  if (!['simulado', 'fcm'].includes(modo) || !Number.isInteger(limite) || limite < 1 || limite > 100) {
    throw new TypeError('Configuración de procesamiento inválida');
  }
  const args = { p_transporte: modo };
  await rpc('difusion_mantener', args);
  const planificadas = await rpc('difusion_planificar', args);
  let intentadas = 0;
  for (let i = 0; i < limite; i++) {
    const tarea = await rpc('difusion_tomar', args);
    if (!tarea) break;
    const clave = { p_entrega: tarea.id, p_arriendo: tarea.arriendo };
    const entrega = await rpc('difusion_preenvio', { ...clave, ...args });
    if (!entrega) continue;
    let resultado;
    try {
      resultado = await transporte.enviar(entrega);
    } catch {
      resultado = { estado: 'incierta' };
    }
    await rpc('difusion_resultado', {
      ...clave,
      p_resultado: resultados.has(resultado?.estado) ? resultado.estado : 'incierta',
      p_reintento_seg: Number.isInteger(resultado?.demora) ? resultado.demora : 0,
    });
    intentadas++;
  }
  await rpc('difusion_mantener', args);
  return { planificadas, intentadas };
}
