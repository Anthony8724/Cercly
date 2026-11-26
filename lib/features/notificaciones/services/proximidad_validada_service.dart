import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../explorar/models/ubicacion_usuario.dart';
import '../../promociones/models/promocion_destacada_model.dart';
import '../models/configuracion_alertas_proximidad.dart';
import 'session_notification_barrier.dart';

class ProximidadValidadaService {
  ProximidadValidadaService([this._cliente]);

  final SupabaseClient? _cliente;
  SupabaseClient get _db => _cliente ?? Supabase.instance.client;
  static final _aleatorio = Random.secure();

  Future<T> _rpc<T>(String metodo, Map<String, dynamic> argumentos) async {
    final sesion = _db.auth.currentSession;
    if (sesion == null || SessionNotificationBarrier.blocked) {
      throw StateError('Sesión de proximidad no vigente');
    }
    final respuesta = await _db
        .rpc<T>(metodo, params: argumentos)
        .timeout(const Duration(seconds: 6));
    if (SessionNotificationBarrier.blocked ||
        !SessionNotificationBarrier.sameSession(
          sesion,
          _db.auth.currentSession,
        )) {
      throw StateError('Cambió la sesión de proximidad');
    }
    return respuesta;
  }

  Future<void> configurarRadar(ConfiguracionAlertasProximidad config) =>
      _rpc<void>('proximidad_configurar_radar', {
        'p_consentimiento': config.activadas,
        'p_radio': config.radioMetros,
        'p_limite': config.frecuencia.maximoPorDia,
        'p_descanso_inicio': config.horarioDescanso?.inicioMinutos,
        'p_descanso_fin': config.horarioDescanso?.finMinutos,
      });

  Future<List<PromocionDestacadaModel>> candidatas(
    UbicacionUsuario ubicacion,
    int radio,
  ) async {
    final filas = await _rpc<List<dynamic>>('proximidad_candidatas', {
      'p_latitud': ubicacion.latitud,
      'p_longitud': ubicacion.longitud,
      'p_radio': radio,
    });
    return filas
        .map(
          (fila) => PromocionDestacadaModel.fromSupabase(
            fila as Map<String, dynamic>,
          ),
        )
        .toList(growable: false);
  }

  Future<String?> reservarRadar(
    String promocion,
    UbicacionUsuario ubicacion,
    DateTime ahora,
  ) => _rpc<String?>('proximidad_reservar_radar', {
    'p_promotion_id': promocion,
    'p_event_id': _evento(),
    'p_latitude': ubicacion.latitud,
    'p_longitude': ubicacion.longitud,
    'p_accuracy_meters': ubicacion.precisionMetros,
    'p_observed_at': ubicacion.capturadaEn?.toUtc().toIso8601String(),
    'p_utc_offset_minutes': ahora.toLocal().timeZoneOffset.inMinutes,
  });

  Future<Map<String, dynamic>?> autorizar(String id) =>
      _rpc('proximidad_autorizar_presentacion', {'p_reserva': id});

  Future<void> finalizar(String id, bool mostrada) => _rpc(
    'proximidad_finalizar',
    {'p_reservation_id': id, 'p_status': mostrada ? 'sent' : 'failed'},
  );

  Future<bool> puedeAbrir(String promocion, String negocio) => _rpc(
    'proximidad_puede_abrir',
    {'p_promocion': promocion, 'p_establecimiento': negocio},
  );

  static String _evento() {
    final bytes = List<int>.generate(16, (_) => _aleatorio.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
