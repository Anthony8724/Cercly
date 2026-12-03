import 'package:http/http.dart' as http;

import 'actualizacion_103.dart';
import 'billing_functional_options.dart';
import 'busqueda_options.dart';
import 'calificaciones_options.dart';
import 'ofertas_options.dart';

/// Rechazo local del perfil HTTP, no un fallo de conectividad.
final class AlphaOperationBlocked extends http.ClientException {
  AlphaOperationBlocked() : super('Operación fuera del perfil funcional de Cercly.');
}

/// Limita el cliente Supabase del release funcional a los contratos de Alpha.
/// Supabase sigue autenticando y aplicando RLS. Este filtro no otorga permisos.
final class AlphaSupabaseClient extends http.BaseClient {
  AlphaSupabaseClient([http.Client? transport, this.actualizacion])
    : _transport = transport ?? http.Client();

  final Actualizacion103? actualizacion;

  final http.Client _transport;

  static const _auth = {
    'signup': {'POST'},
    'token': {'POST'},
    'logout': {'POST'},
    'otp': {'POST'},
    'verify': {'POST'},
    'recover': {'POST'},
    'user': {'GET', 'PUT'},
  };
  static const _functions = {'calcular-ruta', 'eliminar-cuenta'};
  static const _rpc = {
    'admin_estadisticas_resumen',
    'admin_estadisticas_registros',
    'admin_usuarios_activos_detalle',
    'aplicar_correccion_establecimiento',
    'buscar_establecimientos_cercanos',
    'es_administrador',
    'guardar_preferencias_usuario',
    'mis_capacidades',
    'moderar_estado_establecimiento',
    'puede_gestionar_como_propietario',
    'recuperar_mi_perfil',
    'reemplazar_horarios_establecimiento',
    'responder_solicitud_establecimiento',
    'ugc_aceptar_normas',
    'ugc_bloquear_responsable',
    'ugc_contexto_denuncia',
    'ugc_denunciar',
    'ugc_denuncias_admin',
    'ugc_desbloquear',
    'ugc_mis_bloqueos',
    'ugc_mis_denuncias',
    'ugc_normas_publicacion',
    'ugc_revisar_denuncia',
  };
  static const _calificaciones = {
    'mi_calificacion_establecimiento',
    'calificar_establecimiento',
    'eliminar_mi_calificacion',
    'estadisticas_calificaciones_establecimiento',
    'admin_calificaciones_establecimiento',
    'admin_moderar_calificacion',
  };
  static const _busqueda = {
    'buscar_establecimientos_v2',
    'sugerencias_busqueda',
  };
  static const _ofertas = {
    'ofertas_establecimiento_gestion',
    'guardar_oferta_establecimiento',
    'eliminar_oferta_establecimiento',
  };
  static const _comercial = {
    'monetizacion_panel_resumen',
    'monetizacion_planes',
    'monetizacion_promociones_vigentes',
    'monetizacion_reservar_promocion',
    'monetizacion_resumen',
    'patrocinio_accion_propietario',
    'patrocinio_admin_decidir',
    'patrocinio_admin_pendientes',
    'patrocinio_catalogo',
    'patrocinio_elegibilidad',
    'patrocinio_estadisticas',
    'patrocinio_historial',
    'patrocinio_publico_vigente',
    'patrocinio_registrar_evento',
  };
  static const _fcm = {
    'registrar_mi_instalacion_fcm',
    'proximidad_abrir_aviso_fcm',
  };
  static const _radar = {
    'proximidad_configurar_radar',
    'proximidad_candidatas',
    'proximidad_reservar_radar',
    'proximidad_autorizar_presentacion',
    'proximidad_finalizar',
    'proximidad_puede_abrir',
  };
  static const _tables = {
    'categorias': {'GET'},
    'subcategorias': {'GET'},
    'usuarios': {'GET'},
    'establecimientos': {'GET', 'PATCH'},
    'establecimiento_categorias': {'GET'},
    'fotos_establecimiento': {'GET', 'POST', 'PATCH', 'DELETE'},
    'horarios_establecimiento': {'GET'},
    'miembros_establecimiento': {'GET'},
    'preferencias_usuario': {'GET'},
    'preferencias_usuario_categorias': {'GET'},
    'promociones': {'GET', 'POST', 'PATCH', 'DELETE'},
    'solicitudes_establecimientos': {'GET', 'POST', 'DELETE'},
  };
  static const _buckets = {'establecimientos-imagenes', 'promociones-imagenes'};

  bool _admite(String metodo, Uri uri) {
    if (uri.scheme != 'https' ||
        uri.origin != BillingFunctionalOptions.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    final segmentos = uri.pathSegments;
    if (segmentos.any(
      (s) =>
          s.isEmpty ||
          s == '.' ||
          s == '..' ||
          s.contains('/') ||
          s.contains('\\'),
    )) {
      return false;
    }

    return switch (segmentos) {
      ['auth', 'v1', final ruta] => _auth[ruta]?.contains(metodo) == true,
      ['functions', 'v1', final ruta] =>
        metodo == 'POST' &&
            (_functions.contains(ruta) ||
                (Actualizacion103.habilitada &&
                    actualizacion?.value.fcm == true &&
                    ruta == 'evaluar-promocion-push')),
      ['rest', 'v1', 'rpc', final rpc] => metodo == 'POST' && _admiteRpc(rpc),
      ['rest', 'v1', final tabla] =>
        _tables[tabla]?.contains(metodo) == true ||
            (CalificacionesOptions.habilitadas &&
                tabla == 'resumen_calificaciones' && metodo == 'GET'),
      ['storage', 'v1', 'object', 'sign', final bucket, _, ...] =>
        metodo == 'POST' && _buckets.contains(bucket),
      ['storage', 'v1', 'object', final bucket, _, ...] =>
        metodo == 'POST' && _buckets.contains(bucket),
      ['storage', 'v1', 'object', final bucket] =>
        metodo == 'DELETE' && _buckets.contains(bucket),
      _ => false,
    };
  }

  bool _admiteRpc(String rpc) {
    if (_rpc.contains(rpc)) return true;
    if (CalificacionesOptions.habilitadas && _calificaciones.contains(rpc)) {
      return true;
    }
    if (BusquedaOptions.v2Habilitada && _busqueda.contains(rpc)) return true;
    if (OfertasOptions.habilitadas && _ofertas.contains(rpc)) return true;
    if (!Actualizacion103.habilitada) return false;
    final capacidades = actualizacion?.value;
    if (capacidades == null) return false;
    return rpc == Actualizacion103.rpc ||
        rpc == 'retirar_mi_instalacion_fcm' ||
        (capacidades.consultado &&
            rpc == 'configurar_mis_alertas_push_promociones') ||
        (capacidades.fcm && _fcm.contains(rpc)) ||
        (capacidades.comercial && _comercial.contains(rpc)) ||
        (capacidades.radar && _radar.contains(rpc)) ||
        (Actualizacion103.geofencingIncluido &&
            (rpc == 'configurar_mis_alertas_geofencing' ||
                (capacidades.geofencing &&
                    (rpc == 'proximidad_puede_abrir' ||
                        rpc == 'proximidad_candidatas'))));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!_admite(request.method, request.url)) {
      throw AlphaOperationBlocked();
    }
    request.followRedirects = false;
    return _transport.send(request);
  }

  @override
  void close() => _transport.close();
}
