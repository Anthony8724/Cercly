import 'dart:async';
import 'dart:io' show HttpException, SocketException;

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../calificaciones_disponibilidad.dart';
import '../models/calificacion_models.dart';

/// Operaciones de la persona usuaria sobre su propia calificación.
///
/// Todas las reglas (sesión, rango 1–5, propietarios, fichas no publicadas,
/// bloqueos, cuota) se validan en el servidor mediante RPC; la aplicación nunca
/// escribe tablas de calificaciones ni el resumen.
abstract interface class CalificacionRepository {
  /// Estrellas propias, o `null` si la persona aún no calificó.
  Future<int?> miCalificacion(String establecimientoId);

  /// Alta o edición atómica.
  Future<ResultadoCalificacion> calificar(
    String establecimientoId,
    int estrellas,
  );

  /// Devuelve `true` si existía una calificación propia.
  Future<bool> eliminar(String establecimientoId);

  /// Resumen público vigente (una sola fila), o `null` si no hay
  /// calificaciones.
  Future<ResumenCalificacion?> resumen(String establecimientoId);
}

typedef EjecutarRpcCalificaciones = Future<Object?> Function(
  String funcion,
  Map<String, dynamic> parametros,
);
typedef LeerResumenCalificaciones = Future<Map<String, dynamic>?> Function(
  String establecimientoId,
);

class CalificacionService implements CalificacionRepository {
  CalificacionService({this._supabase, this._ejecutarRpc, this._leerResumen});

  final SupabaseClient? _supabase;
  final EjecutarRpcCalificaciones? _ejecutarRpc;
  final LeerResumenCalificaciones? _leerResumen;

  static const Duration _tiempoMaximo = Duration(seconds: 15);

  SupabaseClient get _cliente => _supabase ?? Supabase.instance.client;

  @override
  Future<int?> miCalificacion(String establecimientoId) async {
    final valor = await _rpc('mi_calificacion_establecimiento', {
      'p_establecimiento_id': _id(establecimientoId),
    });
    return switch (valor) {
      final num n => n.toInt(),
      _ => null,
    };
  }

  @override
  Future<ResultadoCalificacion> calificar(
    String establecimientoId,
    int estrellas,
  ) async {
    if (estrellas < 1 || estrellas > 5) {
      throw const CalificacionException(mensajeRango, codigo: '22023');
    }
    final valor = await _rpc('calificar_establecimiento', {
      'p_establecimiento_id': _id(establecimientoId),
      'p_estrellas': estrellas,
    });
    if (valor is! Map) {
      throw const CalificacionException(
        'No se pudo confirmar tu calificación. Inténtalo de nuevo.',
      );
    }
    return ResultadoCalificacion.desdeRpc(Map<String, dynamic>.from(valor));
  }

  @override
  Future<bool> eliminar(String establecimientoId) async {
    final valor = await _rpc('eliminar_mi_calificacion', {
      'p_establecimiento_id': _id(establecimientoId),
    });
    return valor == true;
  }

  @override
  Future<ResumenCalificacion?> resumen(String establecimientoId) async {
    final id = _id(establecimientoId);
    try {
      final fila = _leerResumen != null
          ? await _leerResumen(id)
          : await _cliente
                .from('resumen_calificaciones')
                .select('total, promedio')
                .eq('establecimiento_id', id)
                .maybeSingle()
                .timeout(_tiempoMaximo);
      if (fila == null) return null;
      return ResumenCalificacion.desdeValores(
        total: fila['total'],
        promedio: fila['promedio'],
      );
    } catch (error) {
      throw traducirError(error);
    }
  }

  Future<Object?> _rpc(String funcion, Map<String, dynamic> parametros) async {
    try {
      if (_ejecutarRpc != null) return await _ejecutarRpc(funcion, parametros);
      return await _cliente
          .rpc<Object?>(funcion, params: parametros)
          .timeout(_tiempoMaximo);
    } catch (error) {
      throw traducirError(error);
    }
  }

  static String _id(String establecimientoId) {
    final id = establecimientoId.trim();
    if (id.isEmpty) {
      throw ArgumentError(
        'El identificador del establecimiento es obligatorio.',
      );
    }
    return id;
  }

  static const mensajeAdministra =
      'No puedes calificar un establecimiento que administras.';
  static const mensajeNoDisponible =
      'Este establecimiento no está disponible para calificar.';
  static const mensajeLimiteDiario =
      'Alcanzaste el límite diario de nuevas calificaciones. '
      'Inténtalo de nuevo mañana.';
  static const mensajeSesion =
      'Tu sesión expiró. Vuelve a iniciar sesión para calificar.';
  static const mensajeRango =
      'La calificación debe ser un número entero entre 1 y 5.';

  /// Convierte errores de red y de PostgREST en mensajes comprensibles. Los
  /// textos se fijan en el cliente por código SQLSTATE: nunca se muestra un
  /// mensaje técnico del servidor.
  static CalificacionException traducirError(Object error) {
    if (error is CalificacionException) return error;
    if (error is PostgrestException) {
      final codigo = CalificacionesDisponibilidad.codigoDe(
        codigo: error.code,
        mensaje: error.message,
      );
      if (CalificacionesDisponibilidad.esFaltaEnBackend(codigo)) {
        return CalificacionException(
          'Las calificaciones no están disponibles por ahora.',
          codigo: codigo,
          faltaEnBackend: true,
        );
      }
      final mensaje = switch (codigo) {
        '28000' => mensajeSesion,
        '42501' => mensajeAdministra,
        'P0002' => mensajeNoDisponible,
        '54000' => mensajeLimiteDiario,
        '22023' || '22P02' => mensajeRango,
        _ => 'No se pudo completar la operación. Inténtalo de nuevo.',
      };
      return CalificacionException(mensaje, codigo: codigo);
    }
    if (error is AuthException) {
      return const CalificacionException(mensajeSesion, codigo: '28000');
    }
    if (error is SocketException ||
        error is TimeoutException ||
        error is HttpException ||
        error is ClientException) {
      return const CalificacionException(
        'Sin conexión con Cercly. Revisa tu internet e inténtalo de nuevo.',
      );
    }
    return const CalificacionException(
      'No se pudo completar la operación. Inténtalo de nuevo.',
    );
  }
}
