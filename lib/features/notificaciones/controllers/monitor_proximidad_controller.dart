import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../config/actualizacion_103.dart';
import '../../../config/billing_functional_options.dart';
import '../../explorar/models/ubicacion_usuario.dart';
import '../../explorar/services/ubicacion_service.dart';
import '../../promociones/models/promocion_destacada_model.dart';
import '../../promociones/services/promocion_publica_service.dart';
import '../models/configuracion_alertas_proximidad.dart';
import '../services/control_notificaciones_promocion.dart';
import '../services/historial_notificaciones_promocion.dart';
import '../services/notificacion_local_service.dart';
import '../services/preferencias_alertas_proximidad.dart';
import '../services/proximidad_validada_service.dart';
import '../services/session_notification_barrier.dart';
import '../push/fcm_push_service.dart';
import '../push/fcm_environment_policy.dart';
import '../push/push_promotions_repository.dart';

class MonitorProximidadController extends ChangeNotifier {
  MonitorProximidadController({
    UbicacionService? ubicacionService,
    PromocionesCercanasRepository? promocionesService,
    NotificacionPromocionGateway? notificaciones,
    ControlNotificacionesPromocion? control,
    HistorialNotificacionesPromocion? historial,
    PreferenciasAlertasProximidadRepository? preferencias,
    FreshLocationPushEvaluator? pushEvaluator,
    ProximidadValidadaService? proximidad,
    FcmEnvironmentPolicy? pushPolicy,
    Future<void> Function(String establecimientoId)? alAbrirEstablecimiento,
    Future<void> Function(String promocion, String negocio, String sesion)?
    alAbrirPromocion,
    this.intervalo = const Duration(minutes: 3),
    this.precisionMaximaMetros = 100,
    this.edadMaximaUbicacion = const Duration(minutes: 2),
    DateTime Function()? ahora,
    String? Function()? usuarioId,
    Session? Function()? sesionActual,
  }) : _ubicacionService = ubicacionService ?? GeolocatorUbicacionService(),
       _promocionesService = promocionesService ?? PromocionPublicaService(),
       _notificaciones =
           notificaciones ??
           NotificacionLocalService(
             alAbrirEstablecimiento: alAbrirEstablecimiento,
             alAbrirPromocion: alAbrirPromocion,
           ),
       _proximidad =
           proximidad ??
           (promocionesService == null &&
                   (!BillingFunctionalOptions.enabled ||
                       Actualizacion103.habilitada)
               ? ProximidadValidadaService()
               : null),
       _control = control ?? ControlNotificacionesPromocion(),
       _historial =
           historial ??
           HistorialNotificacionesPromocionLocal(
             usuarioId: usuarioId ?? _usuarioActual,
           ),
       _preferencias = preferencias ?? PreferenciasAlertasProximidadLocal(),
       _pushEvaluator = pushEvaluator ?? FcmPushService.shared,
       _pushPolicy = pushPolicy ?? const FcmEnvironmentPolicy.build(),
       _ahora = ahora ?? DateTime.now,
       _usuarioId = usuarioId ?? _usuarioActual,
       _sesionActual = sesionActual ?? _leerSesionActual;

  static Session? _leerSesionActual() {
    try {
      return Supabase.instance.client.auth.currentSession;
    } catch (_) {
      return null;
    }
  }

  static String? _usuarioActual() {
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  final UbicacionService _ubicacionService;
  final PromocionesCercanasRepository _promocionesService;
  final NotificacionPromocionGateway _notificaciones;
  final ControlNotificacionesPromocion _control;
  final ProximidadValidadaService? _proximidad;
  final HistorialNotificacionesPromocion _historial;
  final PreferenciasAlertasProximidadRepository _preferencias;
  final FreshLocationPushEvaluator _pushEvaluator;
  final FcmEnvironmentPolicy _pushPolicy;
  final DateTime Function() _ahora;
  final String? Function() _usuarioId;
  final Session? Function() _sesionActual;
  final Duration intervalo;
  final Duration edadMaximaUbicacion;
  final double precisionMaximaMetros;

  Timer? _temporizador;
  Future<void>? _inicioPendiente;
  StreamSubscription<ConfiguracionAlertasProximidad>? _preferenciasSuscripcion;
  bool _consultando = false;
  bool _historialCargado = false;
  bool _disposed = false;
  bool _radarActivo = false;
  bool _radarVisible = false;
  bool _appEnPrimerPlano = true;
  int _generacionRadar = 0;
  String? _usuarioCargado;
  List<PromocionDestacadaModel> _promocionesRadar = const [];
  bool _cargandoRadar = false;
  String _ultimoResultadoDiagnostico = 'sin_evaluacion';
  static const _ultimaComprobacionKey =
      'cercly.alertas_proximidad.ultima_comprobacion_ms.v1';

  String get ultimoResultadoDiagnostico => _ultimoResultadoDiagnostico;
  bool get radarActivo => _radarActivo;
  bool get cargandoRadar => _cargandoRadar;
  List<PromocionDestacadaModel> get promocionesRadar => _promocionesRadar;

  void _publicarEstado() {
    if (!_disposed) notifyListeners();
  }

  void setRadarVisible(bool visible) {
    if (_disposed || _radarVisible == visible) return;
    _radarVisible = visible;
    _generacionRadar++;
    if (visible && _radarActivo && _appEnPrimerPlano) {
      unawaited(iniciar());
    } else if (!visible) {
      pausar();
    }
  }

  void setRadarActivo(bool activo) {
    if (_disposed || _radarActivo == activo) return;
    _radarActivo = activo;
    _generacionRadar++;
    if (activo && _radarVisible && _appEnPrimerPlano) {
      unawaited(iniciar());
    } else if (!activo) {
      pausar();
      _promocionesRadar = const [];
    }
    _publicarEstado();
  }

  Future<DateTime?> cargarUltimaComprobacion() async {
    try {
      final milisegundos = await SharedPreferencesAsync().getInt(
        _ultimaComprobacionKey,
      );
      return milisegundos == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(milisegundos, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  Future<EstadoPermisoNotificaciones> consultarPermisoNotificaciones() async {
    final servicio = _notificaciones;
    if (servicio is DiagnosticoPermisoNotificaciones) {
      return (servicio as DiagnosticoPermisoNotificaciones)
          .consultarEstadoDetallado();
    }
    try {
      return await servicio.tienePermisoParaNotificar()
          ? EstadoPermisoNotificaciones.concedido
          : EstadoPermisoNotificaciones.desactivadoEnAjustes;
    } catch (_) {
      return EstadoPermisoNotificaciones.errorTecnico;
    }
  }

  Future<void> iniciar() {
    if (_disposed) return Future.value();
    return _inicioPendiente ??= _iniciarInterno().whenComplete(() {
      _inicioPendiente = null;
    });
  }

  Future<void> _iniciarInterno() async {
    if (_disposed) return;
    _preferenciasSuscripcion ??= _preferencias.cambios.listen((configuracion) {
      _generacionRadar++;
      if (_radarActivo && _radarVisible && _appEnPrimerPlano) {
        unawaited(iniciar());
      }
    });

    if (_temporizador != null) return;

    // Inicializar callbacks incluso con alertas apagadas permite abrir una
    // notificación ya publicada; un fallo no bloquea el listado del Radar.
    try {
      await _notificaciones.inicializar();
    } catch (_) {
      // La vista del Radar sigue disponible sin el canal de notificaciones.
    }
    try {
      if (!_radarActivo || !_radarVisible || !_appEnPrimerPlano) return;
      await verificarAhora(mostrarEnRadar: true);
    } catch (_) {
      return;
    }

    if (_disposed ||
        _temporizador != null ||
        !_radarActivo ||
        !_radarVisible ||
        !_appEnPrimerPlano) {
      return;
    }
    _temporizador = Timer.periodic(
      intervalo,
      (_) => unawaited(verificarAhora(mostrarEnRadar: true)),
    );
  }

  Future<void> verificarAhora({bool mostrarEnRadar = false}) async {
    if (_disposed) return;
    if (_consultando) {
      _ultimoResultadoDiagnostico = 'evaluacion_en_curso';
      return;
    }
    _consultando = true;
    final generacion = _generacionRadar;
    final usuarioAlInicio = _usuarioId();
    final proximidad = BillingFunctionalOptions.radarValidado
        ? _proximidad
        : null;
    final sesionOriginal = proximidad == null ? null : _sesionActual();
    bool sesionVigente() =>
        _sesionSigueVigente(usuarioAlInicio) &&
        !SessionNotificationBarrier.blocked &&
        (proximidad == null ||
            SessionNotificationBarrier.sameSession(
              sesionOriginal,
              _sesionActual(),
            ));
    bool radarVigente() =>
        sesionVigente() &&
        (!mostrarEnRadar ||
            (_radarActivo &&
                _radarVisible &&
                _appEnPrimerPlano &&
                generacion == _generacionRadar));

    try {
      if (proximidad != null && !mostrarEnRadar) return;
      final configuracion = await _preferencias.cargar();
      if (!sesionVigente()) return;
      if (!configuracion.activadas &&
          !(configuracion.pushPromocionesActivadas && _pushPolicy.enabled) &&
          !mostrarEnRadar) {
        _ultimoResultadoDiagnostico = 'alertas_desactivadas';
        return;
      }
      if (configuracion.pushPromocionesActivadas &&
          _pushPolicy.enabled &&
          !mostrarEnRadar) {
        _ultimoResultadoDiagnostico = 'push_requiere_radar_visible';
        return;
      }
      if (mostrarEnRadar &&
          (!_radarActivo ||
              !_radarVisible ||
              !_appEnPrimerPlano ||
              generacion != _generacionRadar)) {
        return;
      }
      if (mostrarEnRadar) {
        _cargandoRadar = true;
        _promocionesRadar = const [];
        _publicarEstado();
      }
      final servicioNotificaciones = _notificaciones;
      if (!mostrarEnRadar &&
          servicioNotificaciones is DiagnosticoPermisoNotificaciones) {
        final estado =
            await (servicioNotificaciones as DiagnosticoPermisoNotificaciones)
                .consultarEstadoDetallado();
        if (!sesionVigente()) return;
        if (estado != EstadoPermisoNotificaciones.concedido) {
          _ultimoResultadoDiagnostico = switch (estado) {
            EstadoPermisoNotificaciones.denegado ||
            EstadoPermisoNotificaciones.desactivadoEnAjustes =>
              'permiso_notificaciones_pendiente',
            EstadoPermisoNotificaciones.noDisponible =>
              'permiso_notificaciones_indeterminado',
            EstadoPermisoNotificaciones.errorTecnico =>
              'error_permiso_notificaciones',
            EstadoPermisoNotificaciones.concedido => 'sin_evaluacion',
          };
          return;
        }
      } else if (!mostrarEnRadar) {
        final permiso = await _notificaciones.tienePermisoParaNotificar();
        if (!sesionVigente()) return;
        if (!permiso) {
          _ultimoResultadoDiagnostico = 'permiso_notificaciones_pendiente';
          return;
        }
      }
      if (!mostrarEnRadar &&
          servicioNotificaciones is DiagnosticoCanalNotificaciones) {
        final disponible =
            await (servicioNotificaciones as DiagnosticoCanalNotificaciones)
                .canalPromocionesDisponible();
        if (!sesionVigente()) return;
        if (disponible == false) {
          _ultimoResultadoDiagnostico = 'canal_notificaciones_bloqueado';
          return;
        }
      }
      if (configuracion.activadas &&
          !await _asegurarHistorialCargado(usuarioAlInicio)) {
        return;
      }

      final fuenteUbicacion = _ubicacionService;
      Future<bool> precisionPermitida() async =>
          fuenteUbicacion is! PrecisionUbicacionService ||
          await (fuenteUbicacion as PrecisionUbicacionService)
                  .ubicacionPrecisa() !=
              false;
      if (proximidad != null && !await precisionPermitida()) {
        _ultimoResultadoDiagnostico = 'ubicacion_imprecisa_o_desactualizada';
        return;
      }
      if (!sesionVigente()) return;
      final resultado = await fuenteUbicacion.obtenerUbicacion();
      if (!sesionVigente()) return;
      if (resultado.estado != EstadoUbicacion.disponible) {
        if (mostrarEnRadar) {
          _promocionesRadar = const [];
          _publicarEstado();
        }
        _ultimoResultadoDiagnostico = switch (resultado.estado) {
          EstadoUbicacion.servicioDesactivado =>
            'ubicacion_servicio_desactivado',
          EstadoUbicacion.permisoDenegado => 'permiso_ubicacion_pendiente',
          EstadoUbicacion.permisoDenegadoPermanentemente =>
            'permiso_ubicacion_revocado',
          _ => 'error_ubicacion',
        };
        return;
      }
      if (resultado.ubicacion == null ||
          !_ubicacionEsSuficientementePrecisa(resultado.ubicacion!)) {
        _ultimoResultadoDiagnostico = 'ubicacion_imprecisa_o_desactualizada';
        _promocionesRadar = const [];
        _publicarEstado();
        return;
      }

      final ubicacion = resultado.ubicacion!;
      late final List<PromocionDestacadaModel> promociones;
      final servicioPromociones = _promocionesService;
      if (proximidad case final servidor?) {
        if (usuarioAlInicio == null) return;
        promociones = await servidor.candidatas(
          ubicacion,
          configuracion.radioMetros,
        );
        if (!radarVigente()) return;
        if (promociones.isEmpty) {
          _ultimoResultadoDiagnostico = 'sin_promociones_en_radio';
        }
      } else if (servicioPromociones
          is PromocionesCercanasDiagnosticoRepository) {
        final diagnostico =
            await (servicioPromociones
                    as PromocionesCercanasDiagnosticoRepository)
                .diagnosticarCercanas(
                  latitudUsuario: ubicacion.latitud,
                  longitudUsuario: ubicacion.longitud,
                  radioUsuarioMetros: configuracion.radioMetros,
                );
        if (!sesionVigente()) return;
        promociones = diagnostico.promocionesEnRadio;
        if (diagnostico.promocionesVigentes == 0) {
          _ultimoResultadoDiagnostico = 'sin_promociones_vigentes';
        } else if (promociones.isEmpty) {
          _ultimoResultadoDiagnostico = 'sin_promociones_en_radio';
        }
      } else {
        promociones = await _promocionesService.listarCercanas(
          latitudUsuario: ubicacion.latitud,
          longitudUsuario: ubicacion.longitud,
          radioUsuarioMetros: configuracion.radioMetros,
        );
        if (!sesionVigente()) return;
        if (promociones.isEmpty) {
          _ultimoResultadoDiagnostico = 'sin_promociones_elegibles';
        }
      }
      if (mostrarEnRadar &&
          (_disposed ||
              !_radarActivo ||
              !_radarVisible ||
              !_appEnPrimerPlano ||
              generacion != _generacionRadar ||
              usuarioAlInicio != _usuarioId())) {
        return;
      }
      if (mostrarEnRadar) {
        final ahora = _ahora();
        _promocionesRadar =
            promociones.where((item) {
              final distancia = item.distanciaMetros;
              return item.activa &&
                  item.estaVigenteEn(ahora) &&
                  distancia != null &&
                  distancia.isFinite &&
                  distancia >= 0 &&
                  distancia + ubicacion.precisionMetros! <=
                      configuracion.radioMetros &&
                  distancia + ubicacion.precisionMetros! <=
                      item.radioAlertaMetros;
            }).toList()..sort((a, b) {
              final orden = a.distanciaMetros!.compareTo(b.distanciaMetros!);
              return orden != 0 ? orden : a.id.compareTo(b.id);
            });
        _publicarEstado();
      }
      final politica = await _preferencias.cargar();
      if (!sesionVigente()) return;
      if (!politica.activadas &&
          !(politica.pushPromocionesActivadas && _pushPolicy.enabled)) {
        _ultimoResultadoDiagnostico = 'alertas_desactivadas_o_permiso_revocado';
        return;
      }
      if (politica.pushPromocionesActivadas && _pushPolicy.enabled) {
        if (!mostrarEnRadar ||
            usuarioAlInicio == null ||
            !_radarActivo ||
            !_radarVisible ||
            !_appEnPrimerPlano) {
          return;
        }
        final capturadaEn = ubicacion.capturadaEn;
        if (capturadaEn == null) return;
        await _pushEvaluator.evaluateFreshLocation(
          latitude: ubicacion.latitud,
          longitude: ubicacion.longitud,
          accuracyMeters: ubicacion.precisionMetros!,
          observedAt: capturadaEn,
        );
        if (!sesionVigente()) return;
        _ultimoResultadoDiagnostico = 'evaluacion_push_solicitada';
        return;
      }
      if (!politica.activadas) return;
      if (mostrarEnRadar &&
          (usuarioAlInicio == null ||
              !_radarActivo ||
              !_radarVisible ||
              !_appEnPrimerPlano ||
              generacion != _generacionRadar)) {
        return;
      }
      if (mostrarEnRadar) {
        final permiso = await _notificaciones.tienePermisoParaNotificar();
        if (!sesionVigente()) return;
        if (!permiso) {
          _ultimoResultadoDiagnostico = 'permiso_notificaciones_pendiente';
          return;
        }
      }
      final dentroAntes = _control.promocionesDentro;
      final notificables = _control.evaluar(
        promociones,
        ahora: _ahora(),
        radioUsuarioMetros: politica.radioMetros < configuracion.radioMetros
            ? politica.radioMetros
            : configuracion.radioMetros,
        precisionUbicacionMetros: ubicacion.precisionMetros!,
        maximoPorDia: politica.frecuencia.maximoPorDia,
        horarioDescanso: politica.horarioDescanso,
      );
      var huboCambios = !_mismosElementos(
        dentroAntes,
        _control.promocionesDentro,
      );

      for (final promocion in notificables) {
        if (!sesionVigente()) return;
        if (mostrarEnRadar &&
            (!_radarActivo ||
                !_radarVisible ||
                !_appEnPrimerPlano ||
                generacion != _generacionRadar)) {
          return;
        }
        // Una persona puede revocar consentimiento o permiso mientras se
        // consulta el backend. Verificar justo antes de publicar el aviso.
        final vigente = await _preferencias.cargar();
        if (!sesionVigente()) return;
        if (!vigente.activadas ||
            vigente.horarioDescanso?.contiene(_ahora()) == true ||
            _control.notificacionesRecientes.length >=
                vigente.frecuencia.maximoPorDia) {
          _ultimoResultadoDiagnostico =
              'alertas_desactivadas_o_permiso_revocado';
          return;
        }
        final permiso = await _notificaciones.tienePermisoParaNotificar();
        if (!sesionVigente()) return;
        if (!permiso) {
          _ultimoResultadoDiagnostico =
              'alertas_desactivadas_o_permiso_revocado';
          return;
        }
        final servicio = _notificaciones;
        final servidor = proximidad;
        String? reserva;
        var autorizada = false;
        if (servidor != null) {
          if (!radarVigente() ||
              !_ubicacionEsSuficientementePrecisa(ubicacion)) {
            return;
          }
          reserva = await servidor.reservarRadar(
            promocion.id,
            ubicacion,
            _ahora(),
          );
          if (reserva == null) {
            _ultimoResultadoDiagnostico = 'sin_reserva_servidor';
            continue;
          }
        }
        var mostrada = false;
        try {
          if (!radarVigente()) return;
          var contenido = promocion;
          if (servidor != null) {
            final ficha = await servidor.autorizar(reserva!);
            if (ficha == null ||
                ficha['promotion_id'] != promocion.id ||
                ficha['establishment_id'] != promocion.establecimientoId) {
              _ultimoResultadoDiagnostico = 'notificacion_bloqueada';
              continue;
            }
            autorizada = true;
            contenido = PromocionDestacadaModel(
              id: promocion.id,
              establecimientoId: promocion.establecimientoId,
              establecimientoNombre: ficha['negocio'] as String,
              titulo: ficha['titulo'] as String,
              descripcion: '',
              categoriaNombre: promocion.categoriaNombre,
              fechaInicio: promocion.fechaInicio,
              fechaFin: promocion.fechaFin,
              radioAlertaMetros: promocion.radioAlertaMetros,
              latitud: promocion.latitud,
              longitud: promocion.longitud,
            );
            if (!radarVigente() ||
                !_ubicacionEsSuficientementePrecisa(ubicacion) ||
                !(await _preferencias.cargar()).activadas ||
                !await precisionPermitida() ||
                await fuenteUbicacion.consultarEstadoPermiso() !=
                    EstadoUbicacion.disponible ||
                !radarVigente()) {
              return;
            }
          }
          mostrada = servicio is NotificacionPromocionConSesionVigente
              ? await (servicio as NotificacionPromocionConSesionVigente)
                    .mostrarPromocionSiSesionVigente(
                      contenido,
                      sesionVigente: radarVigente,
                    )
              : await servicio.mostrarPromocion(contenido);
        } finally {
          if (servidor != null &&
              reserva != null &&
              autorizada &&
              sesionVigente()) {
            try {
              await servidor.finalizar(reserva, mostrada);
            } catch (_) {
              // Un resultado de red incierto conserva la reserva y evita duplicados.
            }
          }
        }
        if (!sesionVigente()) return;
        if (!mostrada) {
          _ultimoResultadoDiagnostico = 'notificacion_bloqueada';
          continue;
        }
        _control.registrarNotificacion(
          promocion.id,
          establecimientoId: promocion.establecimientoId,
          ahora: _ahora(),
        );
        _ultimoResultadoDiagnostico = 'notificacion_enviada';
        huboCambios = true;
      }

      if (promociones.isNotEmpty && notificables.isEmpty) {
        _ultimoResultadoDiagnostico =
            politica.horarioDescanso?.contiene(_ahora()) == true
            ? 'horario_descanso'
            : 'cooldown_limite_o_misma_zona';
      }

      if (huboCambios) {
        await _guardarHistorial(usuarioAlInicio);
      }
    } catch (error, stackTrace) {
      // Una falla de red, ubicación o sistema de notificaciones no bloquea la app.
      _ultimoResultadoDiagnostico = 'error_evaluacion';
      developer.log(
        'Proximidad: evaluación fallida (tipo=${error.runtimeType}).',
        name: 'cercly.proximity',
        stackTrace: stackTrace,
      );
    } finally {
      try {
        await SharedPreferencesAsync().setInt(
          _ultimaComprobacionKey,
          _ahora().toUtc().millisecondsSinceEpoch,
        );
      } catch (_) {
        // Es un dato informativo; su fallo no afecta el envío ni el estado.
      }
      _consultando = false;
      if (_cargandoRadar) {
        _cargandoRadar = false;
        _publicarEstado();
      }
      if (mostrarEnRadar &&
          generacion != _generacionRadar &&
          !_disposed &&
          _radarActivo &&
          _radarVisible &&
          _appEnPrimerPlano) {
        unawaited(verificarAhora(mostrarEnRadar: true));
      }
    }
  }

  Future<void> reiniciarHistorialLocalDiagnostico() async {
    if (_consultando) return;
    final historial = _historial;
    if (historial is! BorradoHistorialLocalNotificaciones) {
      throw StateError('El historial no admite restablecimiento local.');
    }
    await (historial as BorradoHistorialLocalNotificaciones)
        .borrarDatosLocales();
    _control.cargarHistorial(const HistorialNotificacionesPromocionDatos());
    _historialCargado = true;
    _ultimoResultadoDiagnostico = 'historial_local_reiniciado';
  }

  @Deprecated(
    'La simulación UPEC fue retirada; valide solo transiciones GMS reales.',
  )
  Future<String> simularEntradaUpec() async => 'simulacion_no_disponible';

  bool _ubicacionEsSuficientementePrecisa(UbicacionUsuario ubicacion) {
    final precision = ubicacion.precisionMetros;
    final capturadaEn = ubicacion.capturadaEn;
    if (!ubicacion.latitud.isFinite ||
        !ubicacion.longitud.isFinite ||
        ubicacion.latitud < -90 ||
        ubicacion.latitud > 90 ||
        ubicacion.longitud < -180 ||
        ubicacion.longitud > 180 ||
        precision == null ||
        !precision.isFinite ||
        precision <= 0 ||
        precision > precisionMaximaMetros ||
        capturadaEn == null) {
      return false;
    }
    final antiguedad = _ahora().difference(capturadaEn);
    return !antiguedad.isNegative && antiguedad <= edadMaximaUbicacion;
  }

  bool _mismosElementos(Set<String> primero, Set<String> segundo) {
    if (primero.length != segundo.length) return false;
    return primero.containsAll(segundo);
  }

  Future<bool> _asegurarHistorialCargado(String? actual) async {
    if (!_sesionSigueVigente(actual)) return false;
    if (_usuarioCargado != actual) {
      _control.cargarHistorial(const HistorialNotificacionesPromocionDatos());
      _historialCargado = false;
      _usuarioCargado = actual;
    }
    if (_historialCargado) return true;
    final historial = _historial;
    if (actual != null &&
        historial is! HistorialNotificacionesPromocionPorUsuario) {
      // Un historial sin clave de propietario no se comparte entre cuentas.
      _historialCargado = true;
      return true;
    }
    try {
      final datos = historial is HistorialNotificacionesPromocionPorUsuario
          ? await (historial as HistorialNotificacionesPromocionPorUsuario)
                .cargarDe(actual)
          : await historial.cargar();
      if (!_sesionSigueVigente(actual)) return false;
      _control.cargarHistorial(datos);
      _historialCargado = true;
      return true;
    } catch (_) {
      // Si el almacenamiento local falla, el monitor continúa en memoria.
      if (!_sesionSigueVigente(actual)) return false;
      _historialCargado = true;
      return true;
    }
  }

  Future<void> _guardarHistorial(String? usuario) async {
    if (!_sesionSigueVigente(usuario)) return;
    final historial = _historial;
    if (usuario != null &&
        historial is! HistorialNotificacionesPromocionPorUsuario) {
      return;
    }
    final datos = _control.crearHistorial();
    if (historial is HistorialNotificacionesPromocionPorUsuario) {
      await (historial as HistorialNotificacionesPromocionPorUsuario).guardarDe(
        datos,
        usuario,
      );
    } else {
      await historial.guardar(datos);
    }
  }

  bool _sesionSigueSiendo(String? usuario) =>
      !_disposed && _usuarioId() == usuario;

  bool _sesionSigueVigente(String? usuario) {
    if (_sesionSigueSiendo(usuario)) return true;
    _control.cargarHistorial(const HistorialNotificacionesPromocionDatos());
    _historialCargado = false;
    _usuarioCargado = null;
    _ultimoResultadoDiagnostico = 'cambio_de_cuenta';
    return false;
  }

  void pausar() {
    _temporizador?.cancel();
    _temporizador = null;
  }

  Future<void> reanudar() async {
    if (_disposed) return;
    _appEnPrimerPlano = true;
    _generacionRadar++;
    pausar();
    await iniciar();
  }

  void suspenderPorCicloDeVida() {
    _appEnPrimerPlano = false;
    _generacionRadar++;
    pausar();
  }

  @override
  void dispose() {
    _disposed = true;
    pausar();
    unawaited(_preferenciasSuscripcion?.cancel());
    super.dispose();
  }
}
