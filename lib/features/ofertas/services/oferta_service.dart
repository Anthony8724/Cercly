import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../config/alpha_supabase_client.dart';
import '../../calificaciones/calificaciones_disponibilidad.dart';
import '../models/oferta_model.dart';

typedef EjecutarRpcOfertas = Future<Object?> Function(
  String funcion,
  Map<String, dynamic> parametros,
);

abstract interface class OfertaRepository {
  Future<List<OfertaModel>> listar(String establecimientoId);

  /// Crea (sin [id]) o edita un elemento. Devuelve su id.
  Future<String> guardar({
    required String establecimientoId,
    required TipoOferta tipo,
    required String nombre,
    String descripcion = '',
    bool publicado = true,
    String? id,
  });

  Future<bool> eliminar(String id);
}

class OfertaService implements OfertaRepository {
  OfertaService({SupabaseClient? supabase, EjecutarRpcOfertas? ejecutarRpc})
    : _ejecutarRpc =
          ejecutarRpc ??
          ((funcion, parametros) => (supabase ?? Supabase.instance.client)
              .rpc<Object?>(funcion, params: parametros));

  final EjecutarRpcOfertas _ejecutarRpc;

  static const _tiempoMaximo = Duration(seconds: 15);

  static const mensajeSesion = 'Tu sesión venció. Vuelve a iniciar sesión.';
  static const mensajeNormas =
      'Acepta las normas de publicación en Seguridad y contenido para '
      'publicar productos y servicios.';
  static const mensajeRetirado =
      'Este contenido fue retirado por moderación. Solo puedes eliminarlo.';
  static const mensajePermiso = 'No administras este establecimiento.';
  static const mensajeNoEncontrado = 'El elemento ya no existe.';
  static const mensajeLimite =
      'Alcanzaste el máximo permitido. Elimina algún elemento o inténtalo '
      'mañana.';
  static const mensajeDuplicado = 'Ya registraste un elemento con ese nombre.';
  static const mensajeLongitud =
      'El nombre debe tener entre 2 y 60 caracteres y la descripción hasta 160.';
  static const mensajeContenido =
      'Revisa el texto: sin enlaces, correos, teléfonos ni caracteres '
      'repetidos. Cada palabra clave tiene hasta 3 palabras.';
  static const mensajeNoDisponible =
      'Esta función aún no está disponible. Inténtalo más tarde.';
  static const mensajeRed =
      'No pudimos conectar. Revisa tu conexión e inténtalo de nuevo.';
  static const mensajeGenerico =
      'No pudimos guardar el cambio. Inténtalo de nuevo.';

  /// Validación local con los mismos límites que el servidor. Devuelve el
  /// mensaje de error o null si el texto es válido.
  static String? validar(TipoOferta tipo, String nombre, String descripcion) {
    final n = limpiarTextoOferta(nombre);
    final d = limpiarTextoOferta(descripcion);
    final util = n.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    if (n.length < LimitesOferta.nombreMinimo ||
        util.length < LimitesOferta.nombreMinimo) {
      return 'Escribe un nombre de al menos 2 letras.';
    }
    if (n.length > LimitesOferta.nombreMaximo ||
        d.length > LimitesOferta.descripcionMaxima) {
      return mensajeLongitud;
    }
    final todo = '$n $d';
    if (RegExp(
          r'(https?://|www\.|\S+@\S+\.\S+|\.(com|net|org|ec)\b)',
          caseSensitive: false,
        ).hasMatch(todo) ||
        RegExp(r'\d{7,}').hasMatch(todo) ||
        RegExp(r'(.)\1{3,}', caseSensitive: false).hasMatch(todo)) {
      return mensajeContenido;
    }
    if (tipo == TipoOferta.palabraClave &&
        (n.length > LimitesOferta.palabraClaveMaxima ||
            d.isNotEmpty ||
            n.split(' ').length > LimitesOferta.palabrasPorClave ||
            RegExp(r'[,;|#]').hasMatch(n))) {
      return 'Cada palabra clave es un término corto de hasta 3 palabras, '
          'sin listas.';
    }
    return null;
  }

  @override
  Future<List<OfertaModel>> listar(String establecimientoId) async {
    final respuesta = await _ejecutar('ofertas_establecimiento_gestion', {
      'p_establecimiento_id': establecimientoId.trim(),
    });
    if (respuesta is! List) return const [];
    return [
      for (final fila in respuesta)
        ?OfertaModel.desdeRpc(fila),
    ];
  }

  @override
  Future<String> guardar({
    required String establecimientoId,
    required TipoOferta tipo,
    required String nombre,
    String descripcion = '',
    bool publicado = true,
    String? id,
  }) async {
    final error = validar(tipo, nombre, descripcion);
    if (error != null) throw OfertaException(error, codigo: '22023');
    final respuesta = await _ejecutar('guardar_oferta_establecimiento', {
      'p_establecimiento_id': establecimientoId.trim(),
      'p_tipo': tipo.valor,
      'p_nombre': limpiarTextoOferta(nombre),
      'p_descripcion': tipo == TipoOferta.palabraClave
          ? ''
          : limpiarTextoOferta(descripcion),
      'p_publicado': publicado,
      'p_id': id,
    });
    if (respuesta is! String) {
      throw const OfertaException(mensajeGenerico);
    }
    return respuesta;
  }

  @override
  Future<bool> eliminar(String id) async =>
      await _ejecutar('eliminar_oferta_establecimiento', {'p_id': id}) == true;

  Future<Object?> _ejecutar(
    String funcion,
    Map<String, dynamic> parametros,
  ) async {
    try {
      return await _ejecutarRpc(funcion, parametros).timeout(_tiempoMaximo);
    } catch (error) {
      throw traducirError(error);
    }
  }

  /// Mensajes fijos del cliente: nunca se muestra el texto técnico.
  static OfertaException traducirError(Object error) {
    if (error is OfertaException) return error;
    if (error is AlphaOperationBlocked) {
      return const OfertaException(mensajeNoDisponible);
    }
    if (error is AuthException) {
      return const OfertaException(mensajeSesion, codigo: '28000');
    }
    if (error is SocketException ||
        error is TimeoutException ||
        error is HttpException ||
        error is ClientException) {
      return const OfertaException(mensajeRed);
    }
    if (error is PostgrestException) {
      final codigo = CalificacionesDisponibilidad.codigoDe(
        codigo: error.code,
        mensaje: error.message,
      );
      if (CalificacionesDisponibilidad.codigosSinRpc.contains(codigo) ||
          CalificacionesDisponibilidad.codigosSinEsquema.contains(codigo)) {
        return OfertaException(
          mensajeNoDisponible,
          codigo: codigo,
          faltaEnBackend: true,
        );
      }
      final texto = error.message.toLowerCase();
      final mensaje = switch (codigo) {
        '28000' => mensajeSesion,
        '42501' when texto.contains('normas') => mensajeNormas,
        '42501' when texto.contains('retirad') => mensajeRetirado,
        '42501' => mensajePermiso,
        'P0002' => mensajeNoEncontrado,
        '54000' => mensajeLimite,
        '23505' => mensajeDuplicado,
        '22001' => mensajeLongitud,
        '22023' => mensajeContenido,
        _ => mensajeGenerico,
      };
      return OfertaException(mensaje, codigo: codigo);
    }
    return const OfertaException(mensajeGenerico);
  }
}
