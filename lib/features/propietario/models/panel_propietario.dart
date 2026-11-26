typedef FilaComercial = Map<String, dynamic>;

class PlanComercial {
  PlanComercial.fromJson(FilaComercial row)
    : codigo = row['codigo'] as String,
      version = row['version'] as int,
      nombre = row['nombre'] as String,
      precio = row['importe_centavos'] as int,
      moneda = row['moneda'] as String,
      dias = row['dias'] as int,
      cupos = row['cupos'] as int,
      carrusel = row['carrusel'] as String,
      principal = row['permite_principal'] as bool,
      estadisticas = row['estadisticas'] as String,
      difusionPrevista = row['difusion_interna_prevista'] as bool;

  final String codigo, nombre, moneda, carrusel, estadisticas;
  final int version, precio, dias, cupos;
  final bool principal, difusionPrevista;

  String get referencia =>
      '$moneda ${(precio / 100).toStringAsFixed(precio % 100 == 0 ? 0 : 2)}';
}

String nombrePlan(String codigo) => switch (codigo) {
  'impulso' => 'Impulso',
  'estandar' => 'Estándar',
  'premium' => 'Premium',
  _ => codigo,
};

String nivelEstadisticas(String nivel) => switch (nivel) {
  'basicas' => 'Básicas',
  'por_promocion' => 'Por promoción',
  'avanzadas' => 'Avanzadas',
  _ => 'Gratuitas',
};

String fechaEcuador(String? valor) {
  final fecha = DateTime.tryParse('${valor ?? ''}Z');
  if (fecha == null) return 'Fecha no disponible';
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year}, '
      '${dos(fecha.hour)}:${dos(fecha.minute)} (Ecuador)';
}

class DerechoComercial {
  DerechoComercial.fromJson(FilaComercial row)
    : plan = row['plan'] as String,
      inicio = row['inicia_ec'] as String?,
      vencimiento = row['vence_ec'] as String?,
      disponibles = row['disponibles'] as int,
      cupos = row['cupos'] as int,
      publicadas = row['publicadas_vigentes'] as int,
      estadisticas = row['estadisticas'] as String;

  final String plan, estadisticas;
  final String? inicio, vencimiento;
  final int disponibles, cupos, publicadas;
}

class PeriodoComercial {
  PeriodoComercial.fromJson(FilaComercial row)
    : plan = row['plan'] as String,
      estado = row['estado'] as String,
      vencimiento = row['vence_ec'] as String?;

  final String plan, estado;
  final String? vencimiento;
}

class CompraComercial {
  CompraComercial.fromJson(FilaComercial row)
    : id = (row['intencion_id'] ?? row['id']) as String,
      plan = row['plan'] as String,
      estado = _estado(row),
      intencionPendiente = row['estado'] == 'pendiente',
      fecha = row['creada_ec'] as String?;

  final String id, plan, estado;
  final String? fecha;

  final bool intencionPendiente;

  static String _estado(FilaComercial row) {
    final compras = (row['compras'] as List?) ?? const [];
    for (final compra in compras) {
      final estado = (compra as Map)['estado'] as String;
      if (const {'aplicada', 'revocada', 'reembolsada'}.contains(estado)) {
        return estado;
      }
    }
    return compras.isEmpty
        ? row['estado'] as String
        : (compras.first as Map)['estado'] as String;
  }

  String get etiqueta => switch (estado) {
    'pendiente' => 'Pendiente de verificación',
    'vencida' => 'Intención vencida',
    'rechazada' => 'Compra rechazada',
    'incompatible' => 'Compra incompatible',
    'aplicada' => 'Compra aplicada',
    'revocada' => 'Compra revocada',
    'reembolsada' => 'Compra reembolsada',
    'completada' => 'Intención completada',
    'consumida' => 'Compra verificada y consumida',
    _ => 'Estado en revisión',
  };
}

class CampanaVigente {
  CampanaVigente.fromJson(FilaComercial row)
    : promocionId = row['promocion_id'] as String,
      principal = row['principal'] as bool,
      carrusel = row['carrusel'] as String;

  final String promocionId, carrusel;
  final bool principal;
}

class ResumenComercial {
  const ResumenComercial({
    this.derecho,
    this.ultimoPeriodo,
    this.compras = const [],
    this.campanas = const [],
  });

  final DerechoComercial? derecho;
  final PeriodoComercial? ultimoPeriodo;
  final List<CompraComercial> compras;
  final List<CampanaVigente> campanas;
}

enum MetricaNegocio {
  ficha('Visualizaciones de la ficha', 'Aperturas registradas de la ficha.'),
  promocion(
    'Aperturas de promociones',
    'Aperturas registradas del detalle de una promoción.',
  ),
  interaccion('Interacciones', 'Acciones medidas sobre una promoción.'),
  contacto('Contactos', 'Pulsaciones sobre un canal de contacto.'),
  ruta('Solicitudes de ruta', 'Acciones para abrir indicaciones.');

  const MetricaNegocio(this.nombre, this.definicion);
  final String nombre, definicion;
}

/// Un valor ausente indica que ninguna fuente produjo la métrica del período.
typedef MetricasNegocio = Map<MetricaNegocio, int>;
