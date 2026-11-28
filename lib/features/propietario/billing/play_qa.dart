import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../config/billing_license_options.dart';
import '../../../config/billing_usb_options.dart';
import '../../../config/supabase_options.dart';
import '../../../shared/solicitud_comercial.dart';
import '../services/panel_propietario_repository.dart';

bool get billingQaVisible =>
    BillingLicenseOptions.isValid ||
    BillingUsbOptions.isValid ||
    (kDebugMode &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        const bool.fromEnvironment('CERCLY_ANDROID_LOCAL_QA') &&
        const bool.fromEnvironment('CERCLY_ANDROID_BILLING_QA') &&
        SupabaseOptions.url == 'http://127.0.0.1:54321');

class PlayOfertaQa {
  const PlayOfertaQa(this.producto, this.precio, this.opcion);
  final String producto, precio, opcion;
}

class PlayVinculoQa {
  const PlayVinculoQa(
    this.id,
    this.negocio,
    this.producto,
    this.cuenta,
    this.contexto,
  );
  PlayVinculoQa.fromJson(Map<String, dynamic> fila)
    : this(
        fila['intencion_id'] as String,
        fila['establecimiento_id'] as String,
        fila['producto'] as String,
        fila['cuenta_opaca'] as String,
        fila['contexto_opaco'] as String,
      );
  final String id, negocio, producto, cuenta, contexto;
}

class PlayCompraQa {
  const PlayCompraQa({
    required this.producto,
    required this.cuenta,
    required this.contexto,
    required this.token,
    required this.pendiente,
  });
  final String producto, cuenta, contexto, token;
  final bool pendiente;
}

typedef PlayRespuestaQa = ({String estado, List<PlayCompraQa> compras});

abstract interface class PlayDispositivoQa {
  Future<bool> disponible();
  Future<List<PlayOfertaQa>> productos(List<String> skus);
  Future<String> iniciar(PlayOfertaQa oferta, PlayVinculoQa vinculo);
  Future<PlayRespuestaQa> recuperar();
  Future<void> invalidar();
  Stream<PlayRespuestaQa> get eventos;
}

class PlayAndroidQa implements PlayDispositivoQa {
  static const _canal = MethodChannel('cercly/billing/qa');
  static const _eventos = EventChannel('cercly/billing/eventos');

  @override
  Future<bool> disponible() async =>
      billingQaVisible &&
      (await _canal.invokeMethod<bool>('disponible')) == true;

  @override
  Future<List<PlayOfertaQa>> productos(List<String> skus) async {
    final fila = await _canal.invokeMapMethod<Object?, Object?>('productos', {
      'productos': skus,
    });
    if (fila?['estado'] != 'ok') throw FalloPanel.noDisponible;
    return (fila!['ofertas'] as List)
        .cast<Map>()
        .map(
          (f) => PlayOfertaQa(
            f['producto'] as String,
            f['precio'] as String,
            f['opcion'] as String,
          ),
        )
        .toList();
  }

  @override
  Future<String> iniciar(PlayOfertaQa oferta, PlayVinculoQa vinculo) async =>
      (await _canal.invokeMethod<String>('comprar', {
        'producto': oferta.producto,
        'precio': oferta.precio,
        'opcion': oferta.opcion,
        'cuenta': vinculo.cuenta,
        'contexto': vinculo.contexto,
      })) ??
      'play_no_disponible';

  @override
  Future<void> invalidar() => _canal.invokeMethod<void>('invalidar');

  static PlayRespuestaQa _respuesta(Map fila) => (
    estado: fila['estado'] as String,
    compras: (fila['compras'] as List)
        .cast<Map>()
        .map(
          (c) => PlayCompraQa(
            producto: c['producto'] as String,
            cuenta: c['cuenta'] as String,
            contexto: c['contexto'] as String,
            token: c['token'] as String,
            pendiente: c['estado'] == 'pendiente',
          ),
        )
        .toList(),
  );

  @override
  Stream<PlayRespuestaQa> get eventos =>
      _eventos.receiveBroadcastStream().cast<Map>().map(_respuesta);

  @override
  Future<PlayRespuestaQa> recuperar() async {
    final fila = await _canal.invokeMapMethod<Object?, Object?>('recuperar');
    return _respuesta(fila ?? {'estado': 'play_no_disponible', 'compras': []});
  }
}

abstract interface class PlayServidorQa {
  String? get identidad;
  Future<bool> disponible();
  Future<PlayVinculoQa> preparar(String negocio, String plan, String solicitud);
  Future<PlayVinculoQa?> resolver(String cuenta, String contexto);
  Future<void> recibir(String intencion, String token);
  Future<String> estado(String intencion, String negocio);
}

class PlaySupabaseQa implements PlayServidorQa {
  PlaySupabaseQa(this.usuario, [SupabaseClient? cliente])
    : _db = cliente ?? Supabase.instance.client;

  final String usuario;
  final SupabaseClient _db;

  @override
  String? get identidad {
    final sesion = _db.auth.currentSession;
    if (sesion == null || sesion.user.id != usuario) return null;
    try {
      final datos = jsonDecode(
        utf8.decode(
          base64Url.decode(
            base64Url.normalize(sesion.accessToken.split('.')[1]),
          ),
        ),
      ) as Map;
      final id = datos['session_id'] as String?;
      return id == null ? null : '$usuario|$id';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> disponible() async {
    final respuesta = await _db.functions
        .invoke('play-billing/estado')
        .timeout(const Duration(seconds: 8));
    return (respuesta.data as Map?)?['estado'] == 'licencia';
  }

  @override
  Future<PlayVinculoQa> preparar(
    String negocio,
    String plan,
    String solicitud,
  ) async {
    final fila = await _db
        .rpc<Map<String, dynamic>>(
          'monetizacion_play_preparar',
          params: {
            'p_establecimiento': negocio,
            'p_plan': plan,
            'p_solicitud': solicitud,
          },
        )
        .timeout(const Duration(seconds: 10));
    if (fila['estado'] != 'pendiente') throw FalloPanel.incompatible;
    return PlayVinculoQa.fromJson(fila);
  }

  @override
  Future<PlayVinculoQa?> resolver(String cuenta, String contexto) async {
    final fila = await _db
        .rpc<Map<String, dynamic>?>(
          'monetizacion_play_recuperar_contexto',
          params: {'p_contexto': contexto, 'p_cuenta': cuenta},
        )
        .timeout(const Duration(seconds: 10));
    return fila == null ? null : PlayVinculoQa.fromJson(fila);
  }

  @override
  Future<void> recibir(String intencion, String token) async {
    await _db.functions
        .invoke(
          'play-billing/recibir',
          body: {'intencion': intencion, 'token': token},
        )
        .timeout(const Duration(seconds: 10));
  }

  @override
  Future<String> estado(String intencion, String negocio) async {
    final fila = await _db
        .rpc<Map<String, dynamic>>(
          'monetizacion_play_estado',
          params: {'p_intencion': intencion},
        )
        .timeout(const Duration(seconds: 10));
    if (fila['establecimiento_id'] != negocio) throw FalloPanel.permiso;
    final compras = (fila['compras'] as List).cast<Map>();
    if (compras.isNotEmpty) {
      final recibo = compras.first;
      return recibo['estado'] == 'aplicada' && recibo['consumida'] != true
          ? 'consumo_por_confirmar'
          : recibo['estado'] as String;
    }
    final verificaciones = (fila['verificaciones'] as List).cast<Map>();
    if (verificaciones.isNotEmpty &&
        verificaciones.first['resultado'] != null) {
      return verificaciones.first['resultado'] as String;
    }
    return fila['estado'] as String;
  }
}

class FlujoPlayQa {
  FlujoPlayQa({
    required this.negocio,
    required this.dispositivo,
    required this.servidor,
    required this.catalogo,
  }) : _identidad = servidor.identidad;

  final String negocio;
  final PlayDispositivoQa dispositivo;
  final PlayServidorQa servidor;
  final List<ProductoPlay> catalogo;
  final String? _identidad;
  final _solicitudes = <String, String>{};

  void _sesion() {
    if (_identidad == null || servidor.identidad != _identidad) {
      throw FalloPanel.sesion;
    }
  }

  Future<List<PlayOfertaQa>?> cargar() async {
    _sesion();
    if (!await dispositivo.disponible()) return null;
    _sesion();
    if (!await servidor.disponible()) return null;
    _sesion();
    final skus = catalogo.map((p) => p.producto).toSet().toList();
    if (skus.isEmpty) return [];
    final ofertas = await dispositivo.productos(skus);
    _sesion();
    return ofertas
        .where(
          (o) =>
              skus.contains(o.producto) &&
              o.precio.isNotEmpty &&
              o.opcion.isNotEmpty,
        )
        .toList();
  }

  Future<String> iniciar(PlayOfertaQa oferta) async {
    _sesion();
    final producto = catalogo
        .where((p) => p.producto == oferta.producto)
        .singleOrNull;
    if (producto == null ||
        !await dispositivo.disponible() ||
        !await servidor.disponible()) {
      throw FalloPanel.noDisponible;
    }
    _sesion();
    final referencia = _solicitudes.putIfAbsent(
      producto.producto,
      nuevaSolicitudComercial,
    );
    final vinculo = await servidor.preparar(negocio, producto.plan, referencia);
    _sesion();
    if (vinculo.negocio != negocio || vinculo.producto != oferta.producto) {
      throw FalloPanel.incompatible;
    }
    final resultado = await dispositivo.iniciar(oferta, vinculo);
    _sesion();
    return resultado;
  }

  Future<PlayRespuestaQa> recuperar() async {
    _sesion();
    final r = await dispositivo.recuperar();
    _sesion();
    return r;
  }

  Future<String?> verificar(PlayCompraQa compra) async {
    _sesion();
    final vinculo = await servidor.resolver(compra.cuenta, compra.contexto);
    _sesion();
    if (vinculo == null ||
        vinculo.negocio != negocio ||
        vinculo.producto != compra.producto ||
        vinculo.cuenta != compra.cuenta ||
        vinculo.contexto != compra.contexto) {
      return null;
    }
    await servidor.recibir(vinculo.id, compra.token);
    _sesion();
    final estado = await servidor.estado(vinculo.id, negocio);
    _sesion();
    if (compra.pendiente && estado == 'pendiente') return 'pendiente_play';
    return estado;
  }
}
