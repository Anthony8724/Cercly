import 'package:http/http.dart' as http;

import 'billing_functional_options.dart';

/// Limita el cliente Supabase del release funcional a los contratos de Alpha.
/// Supabase sigue autenticando y aplicando RLS. Este filtro no otorga permisos.
final class AlphaSupabaseClient extends http.BaseClient {
  AlphaSupabaseClient([http.Client? transport])
    : _transport = transport ?? http.Client();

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

  static bool admite(String metodo, Uri uri) {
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
        metodo == 'POST' && _functions.contains(ruta),
      ['rest', 'v1', 'rpc', final rpc] =>
        metodo == 'POST' && _rpc.contains(rpc),
      ['rest', 'v1', final tabla] => _tables[tabla]?.contains(metodo) == true,
      ['storage', 'v1', 'object', 'sign', final bucket, _, ...] =>
        metodo == 'POST' && _buckets.contains(bucket),
      ['storage', 'v1', 'object', final bucket, _, ...] =>
        metodo == 'POST' && _buckets.contains(bucket),
      ['storage', 'v1', 'object', final bucket] =>
        metodo == 'DELETE' && _buckets.contains(bucket),
      _ => false,
    };
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!admite(request.method, request.url)) {
      throw http.ClientException(
        'Operación fuera del perfil funcional de Cercly.',
      );
    }
    request.followRedirects = false;
    return _transport.send(request);
  }

  @override
  void close() => _transport.close();
}
