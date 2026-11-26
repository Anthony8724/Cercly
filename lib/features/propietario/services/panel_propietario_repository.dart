import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../establecimientos/models/establecimiento_model.dart';
import '../../establecimientos/services/establecimiento_service.dart';
import '../../promociones/models/promocion_model.dart';
import '../../promociones/services/promocion_service.dart';
import '../models/panel_propietario.dart';

enum FalloPanel implements Exception {
  sesion('Tu sesión ya no está disponible. Vuelve a iniciar sesión.'),
  permiso('No tienes autorización comercial para este negocio.'),
  noDisponible('El módulo comercial aún no está disponible en este entorno.'),
  incompatible('Hay un plan activo o una solicitud de prueba incompatible.'),
  conexion(
    'No pudimos cargar la información. Comprueba tu conexión y reintenta.',
  );

  const FalloPanel(this.mensaje);
  final String mensaje;

  static FalloPanel from(Object error) =>
      error is FalloPanel ? error : conexion;
}

class ProductoPlay {
  ProductoPlay(FilaComercial row)
    : plan = row['plan'] as String,
      version = row['version'] as int,
      producto = row['producto'] as String;

  final String plan, producto;
  final int version;
}

abstract interface class PanelPropietarioRepository {
  bool get permiteSimulacion;
  Future<List<EstablecimientoModel>> negocios();
  Future<List<PromocionModel>> promociones(String negocioId);
  Future<ResumenComercial> resumen(String negocioId);
  Future<List<PlanComercial>> planes();
  Future<List<ProductoPlay>> productos();
  Future<MetricasNegocio> estadisticas(String negocioId);
  Future<EstadisticasPatrocinio?> rendimientoPatrocinado(String negocioId);
  Future<void> prepararPrueba(String negocioId, String plan, String solicitud);
  Future<CompraComercial> estadoCompra(
    CompraComercial compra,
    String negocioId,
  );
}

bool permiteSimulacionPropietario({
  required bool habilitada,
  required bool release,
  required String backend,
}) {
  final uri = Uri.tryParse(backend);
  return habilitada &&
      !release &&
      uri != null &&
      const {'http', 'https'}.contains(uri.scheme) &&
      uri.userInfo.isEmpty &&
      const {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
}

class SupabasePanelPropietarioRepository implements PanelPropietarioRepository {
  SupabasePanelPropietarioRepository({
    required this.usuarioId,
    SupabaseClient? client,
  }) : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;
  final String usuarioId;

  @override
  bool get permiteSimulacion => permiteSimulacionPropietario(
    habilitada: const bool.fromEnvironment('CERCLY_OWNER_LOCAL_SIMULATION'),
    release: kReleaseMode,
    backend: _client.rest.url,
  );

  void _verificarSesion() {
    if (_client.auth.currentUser?.id != usuarioId) throw FalloPanel.sesion;
  }

  Future<T> _consulta<T>(Future<T> Function() ejecutar) async {
    _verificarSesion();
    try {
      final resultado = await ejecutar().timeout(const Duration(seconds: 12));
      _verificarSesion();
      return resultado;
    } on PostgrestException catch (error) {
      throw switch (error.code) {
        'PGRST202' || '42883' => FalloPanel.noDisponible,
        '42501' => FalloPanel.permiso,
        '28000' || 'PGRST301' || 'PGRST303' => FalloPanel.sesion,
        'PT409' => FalloPanel.incompatible,
        _ => FalloPanel.conexion,
      };
    }
  }

  @override
  Future<List<EstablecimientoModel>> negocios() => _consulta(
    EstablecimientoService(supabase: _client).listarEstablecimientosDelUsuario,
  );

  @override
  Future<List<PromocionModel>> promociones(String negocioId) => _consulta(
    () =>
        PromocionService(supabase: _client).listarPorEstablecimiento(negocioId),
  );

  @override
  Future<List<PlanComercial>> planes() => _consulta(() async {
    final rows = await _client.rpc<List<dynamic>>('monetizacion_planes');
    return rows
        .map((row) => PlanComercial.fromJson(row as FilaComercial))
        .toList();
  });

  @override
  Future<List<ProductoPlay>> productos() => _consulta(() async {
    final rows = await _client.rpc<List<dynamic>>(
      'monetizacion_play_productos',
    );
    return rows.map((row) => ProductoPlay(row as FilaComercial)).toList();
  });

  @override
  Future<ResumenComercial> resumen(String negocioId) => _consulta(() async {
    final params = {'p_establecimiento': negocioId};
    final resumen = await _leerResumen(params);
    final derecho = resumen['derecho_activo'] as FilaComercial?;
    final ultimo = resumen['ultimo_periodo'] as FilaComercial?;
    final campanas = resumen['campanas'] as List;
    return ResumenComercial(
      derecho: derecho == null ? null : DerechoComercial.fromJson(derecho),
      ultimoPeriodo: ultimo == null ? null : PeriodoComercial.fromJson(ultimo),
      compras: (resumen['historial_propio'] as List)
          .map((row) => CompraComercial.fromJson(row as FilaComercial))
          .toList(),
      campanas: campanas
          .map((row) => CampanaVigente.fromJson(row as FilaComercial))
          .toList(),
    );
  });

  Future<FilaComercial> _leerResumen(Map<String, String> params) async {
    try {
      return await _client.rpc<FilaComercial>(
        'monetizacion_panel_resumen',
        params: params,
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
    }
    final resumen = await _client.rpc<FilaComercial>(
      'monetizacion_resumen',
      params: params,
    );
    final campanas = resumen['derecho_activo'] == null
        ? const <dynamic>[]
        : await _client.rpc<List<dynamic>>(
            'monetizacion_promociones_vigentes',
            params: params,
          );
    return {...resumen, 'campanas': campanas};
  }

  @override
  Future<MetricasNegocio> estadisticas(String negocioId) async {
    _verificarSesion();
    return const {};
  }

  @override
  Future<EstadisticasPatrocinio?> rendimientoPatrocinado(String negocioId) =>
      _consulta(() async {
        try {
          final datos = await _client.rpc<FilaComercial>(
            'patrocinio_estadisticas',
            params: {'p_establecimiento': negocioId},
          );
          return EstadisticasPatrocinio.fromJson(datos);
        } on PostgrestException catch (error) {
          if (error.code == 'PGRST202' || error.code == '42883') return null;
          rethrow;
        }
      });

  @override
  Future<void> prepararPrueba(
    String negocioId,
    String plan,
    String solicitud,
  ) async {
    if (!permiteSimulacion) throw FalloPanel.noDisponible;
    await _consulta(
      () => _client.rpc(
        'monetizacion_play_preparar',
        params: {
          'p_establecimiento': negocioId,
          'p_plan': plan,
          'p_solicitud': solicitud,
        },
      ),
    );
  }

  @override
  Future<CompraComercial> estadoCompra(
    CompraComercial compra,
    String negocioId,
  ) => _consulta(() async {
    final row = await _client.rpc<FilaComercial>(
      'monetizacion_play_estado',
      params: {'p_intencion': compra.id},
    );
    if (row['establecimiento_id'] != negocioId) throw FalloPanel.permiso;
    return CompraComercial.fromJson({...row, 'plan': compra.plan});
  });
}
