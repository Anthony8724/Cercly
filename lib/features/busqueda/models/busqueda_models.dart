import 'package:flutter/foundation.dart';

/// Por qué un establecimiento coincide con la búsqueda, tal como lo devuelve
/// `buscar_establecimientos_v2` (`coincidencia_tipo`, `coincidencia_texto`).
class CoincidenciaBusqueda {
  const CoincidenciaBusqueda({required this.tipo, this.texto});

  final String tipo;

  /// Texto real del servidor: fragmento de la descripción, título de la
  /// promoción, nombre del producto o de la categoría. Nunca se inventa.
  final String? texto;

  static CoincidenciaBusqueda? desdeRpc(Object? tipo, Object? texto) {
    if (tipo is! String || tipo.trim().isEmpty) return null;
    final limpio = texto is String ? texto.trim() : null;
    return CoincidenciaBusqueda(
      tipo: tipo,
      texto: limpio == null || limpio.isEmpty ? null : limpio,
    );
  }

  /// Línea para la tarjeta, o null si no aporta (coincidencia por nombre, tipo
  /// desconocido o sin texto). Solo los tipos que salen del contenido del
  /// propio negocio se presentan como «Coincidencia: …»; la taxonomía y los
  /// sinónimos se nombran como categoría para no afirmar que vende algo.
  String? get linea {
    final t = texto;
    return switch (tipo) {
      'descripcion' ||
      'producto_servicio' ||
      'palabra_clave' => t == null ? null : 'Coincidencia: $t',
      'promocion' => t == null ? null : 'Coincidencia: promoción «$t»',
      'subcategoria' ||
      'categoria' => t == null ? null : 'Coincide por categoría: $t',
      'categoria_relacionada' => t == null ? null : 'Categoría relacionada: $t',
      'aproximada' => 'Coincidencia aproximada con tu búsqueda',
      _ => null,
    };
  }
}

/// Sugerencia de `sugerencias_busqueda`: términos del diccionario y nombres de
/// la taxonomía, nunca nombres de negocios.
class SugerenciaBusqueda {
  const SugerenciaBusqueda({required this.texto, required this.tipo});

  final String texto;
  final String tipo;

  static SugerenciaBusqueda? desdeRpc(Object? fila) {
    if (fila is! Map) return null;
    final texto = fila['sugerencia'];
    if (texto is! String || texto.trim().isEmpty) return null;
    return SugerenciaBusqueda(
      texto: texto.trim(),
      tipo: fila['tipo'] is String ? fila['tipo'] as String : 'termino',
    );
  }
}

/// El backend no tiene la RPC del buscador v2 (PGRST202 o 42883).
class BusquedaV2NoDisponible implements Exception {
  const BusquedaV2NoDisponible(this.codigo);

  final String? codigo;

  @override
  String toString() => 'Buscador v2 no disponible ($codigo)';
}

/// Disponibilidad del buscador v2 durante esta sesión. La primera vez que la
/// RPC no existe se vuelve al buscador anterior hasta reiniciar la app.
class BusquedaV2Disponibilidad extends ValueNotifier<bool> {
  BusquedaV2Disponibilidad._() : super(true);

  static final instancia = BusquedaV2Disponibilidad._();

  bool get disponible => value;

  void marcarNoDisponible({String? codigo}) {
    if (!value) return;
    value = false;
    if (kDebugMode) {
      debugPrint(
        'Cercly: buscador v2 no disponible en esta sesión (código '
        '${codigo ?? 'desconocido'}); se usa el buscador anterior.',
      );
    }
  }

  @visibleForTesting
  void restablecer() => value = true;
}

/// «450 m» o «1,2 km». Null si la distancia no es válida.
String? formatearDistanciaBusqueda(double? metros) {
  if (metros == null || !metros.isFinite || metros < 0) return null;
  if (metros < 1000) return '${metros.round()} m';
  return '${(metros / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
}
