import 'package:supabase_flutter/supabase_flutter.dart';

const difusionPatrocinadaVisible = bool.fromEnvironment(
  'CERCLY_DIFUSION_PATROCINADA',
);

const etiquetasDifusion = {'ofertas': 'Ofertas', 'novedades': 'Novedades'};

class CampanaDifusion {
  CampanaDifusion(Map<String, dynamic> datos)
    : id = datos['id'] as String,
      asignacion = datos['asignacion'] as String,
      titulo = datos['titulo'] as String? ?? 'Promoción patrocinada',
      negocio = datos['negocio'] as String? ?? 'Establecimiento',
      estado = datos['estado'] as String,
      modo = datos['modo'] as String,
      fecha = datos['programada_ec'] as String?,
      vence = datos['vence_ec'] as String?,
      motivo = datos['motivo'] as String?,
      ciudad = datos['ciudad'] as String?,
      categoria = datos['categoria'] as String?,
      etiqueta = datos['etiqueta'] as String?,
      ampliada = datos['ampliada'] == true,
      aceptadas = datos['aceptadas'] as int?,
      abiertas = datos['abiertas'] as int?,
      fallidas = datos['fallidas'] as int?,
      inciertas = datos['inciertas'] as int?;

  final String id, asignacion, titulo, negocio, estado, modo;
  final String? fecha, vence, motivo, ciudad, categoria, etiqueta;
  final bool ampliada;
  final int? aceptadas, abiertas, fallidas, inciertas;

  String get audiencia => [
    ?ciudad,
    ?(ampliada ? 'Alcance ampliado' : categoria),
    ?etiquetasDifusion[etiqueta],
  ].join(' · ');

  bool get cancelable => estado == 'pendiente' || estado == 'programada';

  String get estadoVisible => switch (estado) {
    'pendiente' => 'Pendiente de revisión',
    'programada' => 'Programada',
    'procesando' => 'Procesando',
    'completada' => 'Procesamiento finalizado',
    'sin_audiencia' => 'Sin audiencia elegible',
    'rechazada' => 'Rechazada',
    'suspendida' => 'Suspendida',
    'cancelada' => 'Cancelada',
    'vencida' => 'Vencida',
    _ => 'Estado por confirmar',
  };
}

class DifusionService {
  DifusionService({SupabaseClient? supabase})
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

  Future<({String modo, int cupos, List<CampanaDifusion> campanas})> panel(
    String negocio,
  ) async {
    final datos = await _rpc<Map<String, dynamic>>('difusion_panel', {
      'p_establecimiento': negocio,
    });
    return (
      modo: datos['modo'] as String,
      cupos: datos['cupos'] as int? ?? 0,
      campanas: (datos['campanas'] as List<dynamic>)
          .map((c) => CampanaDifusion(c as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<void> solicitar({
    required String negocio,
    required String asignacion,
    required String solicitud,
    required DateTime fecha,
    required String? etiqueta,
    required bool ampliada,
  }) async {
    await _rpc<String>('difusion_solicitar', {
      'p_establecimiento': negocio,
      'p_asignacion': asignacion,
      'p_solicitud': solicitud,
      'p_programada': fecha.toUtc().toIso8601String(),
      'p_etiqueta': etiqueta,
      'p_ampliada': ampliada,
    });
  }

  Future<List<CampanaDifusion>> moderacion() async =>
      (await _rpc<List<dynamic>>(
        'difusion_admin_pendientes',
        {},
      )).map((c) => CampanaDifusion(c as Map<String, dynamic>)).toList();

  Future<void> decidir(String id, String accion, String? motivo) async {
    await _rpc<void>('difusion_decidir', {
      'p_campana': id,
      'p_accion': accion,
      'p_motivo': motivo,
    });
  }

  Future<Map<String, dynamic>> preferencias() =>
      _rpc('difusion_mis_preferencias', {});

  Future<void> configurar({
    required String ciudad,
    required String provincia,
    required Set<String> categorias,
    required Set<String> etiquetas,
    required bool habilitada,
    required bool consentimiento,
  }) => _rpc('difusion_configurar', {
    'p_ciudad': ciudad,
    'p_provincia': provincia,
    'p_categorias': categorias.toList(),
    'p_etiquetas': etiquetas.toList(),
    'p_habilitada': habilitada,
    'p_consentimiento': consentimiento,
  });
}
