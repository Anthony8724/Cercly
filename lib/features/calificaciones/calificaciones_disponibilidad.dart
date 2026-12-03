import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Disponibilidad de calificaciones en el backend durante esta sesión.
///
/// Con `CERCLY_CALIFICACIONES=true` contra un backend sin la migración
/// `20261203090000`, la primera consulta que falle por falta de esquema marca
/// las calificaciones como no disponibles: el listado se repite sin el
/// resumen y la interfaz las oculta hasta reiniciar la aplicación. Nunca se
/// vuelve a intentar en la misma sesión.
class CalificacionesDisponibilidad extends ValueNotifier<bool> {
  CalificacionesDisponibilidad._() : super(true);

  static final instancia = CalificacionesDisponibilidad._();

  /// Relación o tabla inexistente: PostgREST no encuentra el embebido
  /// (PGRST200), lo encuentra ambiguo (PGRST201) o no conoce la tabla
  /// (PGRST205); PostgreSQL no tiene la relación (42P01).
  static const codigosSinEsquema = {
    'PGRST200',
    'PGRST201',
    'PGRST205',
    '42P01',
  };

  /// Función inexistente en PostgREST (PGRST202) o en PostgreSQL (42883).
  static const codigosSinRpc = {'PGRST202', '42883'};

  static bool esFaltaDeEsquema(String? codigo) =>
      codigosSinEsquema.contains(codigo);

  static bool esFaltaEnBackend(String? codigo) =>
      codigosSinEsquema.contains(codigo) || codigosSinRpc.contains(codigo);

  /// Código SQLSTATE o PGRST del error. Con `.maybeSingle()`, postgrest-dart
  /// entrega el estado HTTP como código y el cuerpo JSON en el mensaje: se
  /// extrae de ahí para no perder la detección.
  static String? codigoDe({required String? codigo, required String mensaje}) {
    if (esFaltaEnBackend(codigo)) return codigo;
    final texto = mensaje.trimLeft();
    if (!texto.startsWith('{')) return codigo;
    try {
      final cuerpo = jsonDecode(texto);
      if (cuerpo is Map && cuerpo['code'] is String) {
        return cuerpo['code'] as String;
      }
    } on FormatException {
      // Mensaje no JSON: se conserva el código original.
    }
    return codigo;
  }

  bool get disponible => value;

  void marcarNoDisponible(String origen, {String? codigo}) {
    if (!value) return;
    value = false;
    if (kDebugMode) {
      debugPrint(
        'Cercly: calificaciones ocultas en esta sesión ($origen, código '
        '${codigo ?? 'desconocido'}). El backend no tiene la migración '
        '20261203090000.',
      );
    }
  }

  @visibleForTesting
  void restablecer() => value = true;
}
