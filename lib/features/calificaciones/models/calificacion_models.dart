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
  });

  final String mensaje;
  final String? codigo;

  bool get requiereSesion => codigo == '28000';

  /// El backend no tiene la tabla, la relación o la RPC de calificaciones.
  final bool faltaEnBackend;

  @override
  String toString() => mensaje;
}
