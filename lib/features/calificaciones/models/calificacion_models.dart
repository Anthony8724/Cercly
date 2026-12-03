/// Significado de cada puntuación (sección 4.2 de los requisitos).
const Map<int, String> etiquetasEstrellas = {
  1: 'Muy mala',
  2: 'Mala',
  3: 'Regular',
  4: 'Buena',
  5: 'Excelente',
};

/// «4,6»: una cifra decimal con coma, como se muestra en Ecuador.
String formatearPromedio(double promedio) =>
    promedio.toStringAsFixed(1).replaceAll('.', ',');

String textoCantidadCalificaciones(int total) =>
    total == 1 ? '1 calificación' : '$total calificaciones';

/// Resumen público de un establecimiento (`public.resumen_calificaciones`).
///
/// Solo existe si hay al menos una calificación vigente. Sin resumen, la
/// interfaz muestra «Sin calificaciones», nunca cero estrellas.
class ResumenCalificacion {
  const ResumenCalificacion({required this.total, required this.promedio});

  final int total;
  final double promedio;

  /// Lee el recurso embebido por PostgREST (`resumen_calificaciones(...)`):
  /// un objeto, una lista de un elemento o `null` cuando no hay fila.
  static ResumenCalificacion? desdeEmbebido(Object? datos) {
    final fila = switch (datos) {
      final Map<dynamic, dynamic> mapa => mapa,
      final List<dynamic> lista when lista.isNotEmpty && lista.first is Map =>
        lista.first as Map<dynamic, dynamic>,
      _ => null,
    };
    if (fila == null) return null;
    return desdeValores(total: fila['total'], promedio: fila['promedio']);
  }

  /// Total y promedio sueltos (RPC o columnas de búsqueda). Un total nulo o
  /// cero, o un promedio ausente, significa «Sin calificaciones».
  static ResumenCalificacion? desdeValores({
    required Object? total,
    required Object? promedio,
  }) {
    final cantidad = switch (total) {
      final num n => n.toInt(),
      final String s => int.tryParse(s),
      _ => null,
    };
    final media = switch (promedio) {
      final num n => n.toDouble(),
      final String s => double.tryParse(s),
      _ => null,
    };
    if (cantidad == null || cantidad <= 0 || media == null) return null;
    if (media < 1 || media > 5) return null;
    return ResumenCalificacion(total: cantidad, promedio: media);
  }

  String get promedioTexto => formatearPromedio(promedio);

  /// «4,6 (28 calificaciones)».
  String get texto => '$promedioTexto (${textoCantidadCalificaciones(total)})';

  String get etiquetaAccesible =>
      'Calificación $promedioTexto de 5, ${textoCantidadCalificaciones(total)}';

  @override
  bool operator ==(Object other) =>
      other is ResumenCalificacion &&
      other.total == total &&
      other.promedio == promedio;

  @override
  int get hashCode => Object.hash(total, promedio);
}

/// Respuesta de `calificar_establecimiento`.
class ResultadoCalificacion {
  const ResultadoCalificacion({
    required this.estrellas,
    required this.nueva,
    required this.resumen,
  });

  final int estrellas;
  final bool nueva;
  final ResumenCalificacion? resumen;

  factory ResultadoCalificacion.desdeRpc(Map<String, dynamic> datos) {
    return ResultadoCalificacion(
      estrellas: (datos['estrellas'] as num).toInt(),
      nueva: datos['nueva'] as bool? ?? false,
      resumen: ResumenCalificacion.desdeValores(
        total: datos['total'],
        promedio: datos['promedio'],
      ),
    );
  }
}

/// Error de calificaciones con un mensaje apto para la persona usuaria.
class CalificacionException implements Exception {
  const CalificacionException(
    this.mensaje, {
    this.codigo,
    this.faltaEnBackend = false,
    this.requiereSesionReciente = false,
  });

  final String mensaje;
  final String? codigo;

  bool get requiereSesion => codigo == '28000';

  /// Moderar exige una sesión iniciada hace menos de 5 minutos.
  final bool requiereSesionReciente;

  /// El backend no tiene la tabla, la relación o la RPC de calificaciones.
  final bool faltaEnBackend;

  @override
  String toString() => mensaje;
}

int? _entero(Object? valor) => switch (valor) {
  final num n => n.toInt(),
  final String t => int.tryParse(t),
  _ => null,
};

DateTime? _fecha(Object? valor) =>
    valor is String ? DateTime.tryParse(valor)?.toLocal() : null;

/// Agregados para quien gestiona el negocio
/// (`estadisticas_calificaciones_establecimiento`). Nunca identidades.
class EstadisticasCalificacion {
  const EstadisticasCalificacion({
    required this.total,
    required this.distribucion,
    required this.ultimos30Dias,
    this.promedio,
  });

  final int total;
  final double? promedio;

  /// Estrellas (1..5) → cantidad vigente.
  final Map<int, int> distribucion;
  final int ultimos30Dias;

  bool get sinCalificaciones => total <= 0;

  /// «★ 4,6 · 28 calificaciones», o «Sin calificaciones».
  String get texto {
    final media = promedio;
    if (sinCalificaciones || media == null) return 'Sin calificaciones';
    return '★ ${formatearPromedio(media)} · '
        '${textoCantidadCalificaciones(total)}';
  }

  static EstadisticasCalificacion desdeRpc(Object? datos) {
    final mapa = datos is Map ? datos : const {};
    final crudo = mapa['distribucion'];
    final distribucion = <int, int>{
      for (var e = 1; e <= 5; e++)
        e: crudo is Map ? (_entero(crudo['$e']) ?? 0).clamp(0, 1 << 30) : 0,
    };
    final promedio = switch (mapa['promedio']) {
      final num n => n.toDouble(),
      final String t => double.tryParse(t),
      _ => null,
    };
    return EstadisticasCalificacion(
      total: (_entero(mapa['total']) ?? 0).clamp(0, 1 << 30),
      promedio: promedio,
      distribucion: distribucion,
      ultimos30Dias: (_entero(mapa['ultimos_30_dias']) ?? 0).clamp(0, 1 << 30),
    );
  }
}

/// Fila de `admin_calificaciones_establecimiento`: sin identidad del autor.
class CalificacionAdmin {
  const CalificacionAdmin({
    required this.id,
    required this.estrellas,
    required this.excluida,
    required this.cuentaReciente,
    required this.altasAutor24h,
    this.creadoEn,
    this.actualizadoEn,
  });

  final String id;
  final int estrellas;
  final bool excluida;
  final DateTime? creadoEn;
  final DateTime? actualizadoEn;

  /// La cuenta del autor tenía menos de 7 días al calificar.
  final bool cuentaReciente;

  /// Calificaciones dadas por el mismo autor en las 24 h previas.
  final int altasAutor24h;

  static CalificacionAdmin? desdeRpc(Object? fila) {
    if (fila is! Map) return null;
    final id = fila['id'];
    final estrellas = _entero(fila['estrellas']);
    if (id is! String || estrellas == null || estrellas < 1 || estrellas > 5) {
      return null;
    }
    return CalificacionAdmin(
      id: id,
      estrellas: estrellas,
      excluida: fila['excluida'] == true,
      creadoEn: _fecha(fila['creado_en']),
      actualizadoEn: _fecha(fila['actualizado_en']),
      cuentaReciente: fila['cuenta_reciente'] == true,
      altasAutor24h: _entero(fila['altas_autor_24h']) ?? 0,
    );
  }
}
