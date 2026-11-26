import 'package:supabase_flutter/supabase_flutter.dart';

import '../../ugc/ugc_service.dart';

class Patrocinio {
  Patrocinio.fromJson(Map<String, dynamic> row)
    : id = row['id'] as String,
      revisionId = row['revision_id'] as String,
      estado = row['estado'] as String,
      plan = row['plan'] as String,
      titulo = row['titulo'] as String,
      descripcion = row['descripcion'] as String? ?? '',
      negocio = row['negocio'] as String? ?? 'Establecimiento retirado',
      imagen = row['imagen'] as String?,
      decision = row['decision'] as String?,
      activada = row['activada_ec'] as String?,
      vence = row['vence_ec'] as String?,
      principal = row['principal'] == true,
      consumida = row['consumida'] == true;

  final String id, revisionId, estado, plan, titulo, descripcion, negocio;
  final String? imagen, decision, activada, vence;
  final bool principal, consumida;

  bool get modificable => const {
    'pendiente',
    'activa',
    'no_elegible',
    'suspendida',
  }.contains(estado);

  String get etiqueta => switch (estado) {
    'pendiente' => 'Pendiente de revisión',
    'activa' => 'Aprobada y activa',
    'rechazada' => 'Rechazada',
    'vencida' => 'Vencida',
    'revocada' => 'Derecho revocado',
    'no_elegible' => 'Retirada de superficies patrocinadas',
    'suspendida' => 'Suspendida',
    'cancelada' => 'Cancelada',
    _ => 'Estado por confirmar',
  };
}

abstract interface class PatrocinioRepository {
  Future<Map<String, String>> elegibilidad(String negocio);
  Future<List<Patrocinio>> historial(String negocio);
  Future<void> reservar(String negocio, String promocion, String solicitud);
  Future<void> actuar(String negocio, Patrocinio campana, String accion);
  Future<List<Patrocinio>> revision({
    required bool pendientes,
    required int desde,
  });
  Future<void> decidir(Patrocinio campana, String accion, String motivo);
}

class PatrocinioService implements PatrocinioRepository {
  PatrocinioService({SupabaseClient? supabase})
    : _db = supabase ?? Supabase.instance.client {
    _usuario = _db.auth.currentUser?.id;
  }
  final SupabaseClient _db;
  late final String? _usuario;

  Future<T> _rpc<T>(String nombre, Map<String, dynamic> parametros) async {
    if (_usuario == null || _db.auth.currentUser?.id != _usuario) {
      throw StateError('Sesión requerida');
    }
    final resultado = await _db
        .rpc<T>(nombre, params: parametros)
        .timeout(const Duration(seconds: 12));
    if (_db.auth.currentUser?.id != _usuario) throw StateError('Sesión cambió');
    return resultado;
  }

  @override
  Future<Map<String, String>> elegibilidad(String negocio) async {
    final filas = await _rpc<List<dynamic>>('patrocinio_elegibilidad', {
      'p_establecimiento': negocio,
    });
    return {
      for (final fila in filas)
        (fila['promocion_id'] as String): fila['estado'] as String,
    };
  }

  @override
  Future<List<Patrocinio>> historial(String negocio) async {
    final filas = await _rpc<List<dynamic>>('patrocinio_historial', {
      'p_establecimiento': negocio,
    });
    return filas
        .map((fila) => Patrocinio.fromJson(fila as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> reservar(
    String negocio,
    String promocion,
    String solicitud,
  ) async {
    await _rpc<String>('monetizacion_reservar_promocion', {
      'p_establecimiento': negocio,
      'p_promocion': promocion,
      'p_solicitud': solicitud,
    });
  }

  @override
  Future<void> actuar(String negocio, Patrocinio campana, String accion) async {
    await _rpc<void>('patrocinio_accion_propietario', {
      'p_establecimiento': negocio,
      'p_asignacion': campana.id,
      'p_accion': accion,
    });
    UgcService.cambios.value++;
  }

  @override
  Future<List<Patrocinio>> revision({
    required bool pendientes,
    required int desde,
  }) async {
    final filas = await _rpc<List<dynamic>>('patrocinio_admin_pendientes', {
      'p_pendientes': pendientes,
      'p_desde': desde,
    });
    return filas
        .map((fila) => Patrocinio.fromJson(fila as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> decidir(Patrocinio campana, String accion, String motivo) async {
    await _rpc<void>('patrocinio_admin_decidir', {
      'p_asignacion': campana.id,
      'p_revision': campana.revisionId,
      'p_accion': accion,
      'p_motivo': motivo,
    });
    UgcService.cambios.value++;
  }

  static String mensaje(Object error) {
    if (error is PostgrestException) {
      return switch (error.code) {
        'PGRST202' ||
        '42883' => 'El módulo de patrocinio aún no está disponible.',
        '42501' ||
        '28000' ||
        'PGRST301' => 'Verifica tus permisos y tu sesión.',
        'PT409' => 'Cambió la elegibilidad, el cupo o la versión. Revisa los datos actualizados.',
        _ => 'No se pudo completar la operación.',
      };
    }
    return 'No se pudo completar la operación. Comprueba tu conexión.';
  }
}
