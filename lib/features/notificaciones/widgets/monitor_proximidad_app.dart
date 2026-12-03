import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../establecimientos/models/establecimiento_publico_model.dart';
import '../../establecimientos/services/establecimiento_publico_service.dart';
import '../../explorar/screens/detalle_establecimiento_screen.dart';
import '../services/preferencias_alertas_proximidad.dart';
import '../../../config/actualizacion_103.dart';
import '../../../config/billing_functional_options.dart';
import '../../promociones/services/promocion_publica_service.dart';
import '../services/proximidad_validada_service.dart';
import '../controllers/monitor_proximidad_controller.dart';
import '../services/production_geofencing_service.dart';
import '../services/session_notification_barrier.dart';
import '../services/geofence_authorization_gate.dart';
import '../push/fcm_promotion_message.dart';
import '../push/fcm_push_service.dart';

class MonitorProximidadApp extends StatefulWidget {
  const MonitorProximidadApp({
    required this.child,
    this.controller,
    this.pushService,
    this.cargarEstablecimiento,
    super.key,
  });

  final Widget child;
  final MonitorProximidadController? controller;
  final FcmPushService? pushService;
  final Future<EstablecimientoPublicoModel?> Function(String establecimientoId)?
  cargarEstablecimiento;

  @override
  State<MonitorProximidadApp> createState() => _MonitorProximidadAppState();
}

class _MonitorProximidadAppState extends State<MonitorProximidadApp>
    with WidgetsBindingObserver {
  late final MonitorProximidadController _controller;
  late final FcmPushService _pushService =
      widget.pushService ?? FcmPushService.shared;
  StreamSubscription<AuthState>? _authSubscription;
  final _abriendo = <String>{};
  bool _observandoFcm = false;
  final _proximidad = ProximidadValidadaService();
  static const _geofenceChannel = MethodChannel(
    ProductionGeofencingService.channelName,
  );

  @override
  void initState() {
    super.initState();
    _controller =
        widget.controller ??
        MonitorProximidadController(
          alAbrirEstablecimiento: _abrirEstablecimiento,
          alAbrirPromocion: _abrirPromocionVerificada,
        );
    WidgetsBinding.instance.addObserver(this);
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      state,
    ) {
      if (state.event == AuthChangeEvent.signedIn) {
        SessionNotificationBarrier.signedIn(state.session);
      }
      if (ProductionGeofencingService.enabledBuild) {
        unawaited(_synchronizeGeofenceAccount(state.session));
      }
    });
    if (Actualizacion103.habilitada) {
      Actualizacion103.actual.addListener(_disponibilidadActualizada);
    } else if (!BillingFunctionalOptions.enabled) {
      _observarFcm();
    }
    unawaited(_start());
    if (ProductionGeofencingService.enabledBuild) {
      _geofenceChannel.setMethodCallHandler(_onNativeMethod);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_consumeNativeNotification());
      });
    }
  }

  void _observarFcm() {
    _pushService.observeAuthentication(
      openPromotion: _abrirPromocionPush,
      showForegroundMessage: _mostrarPushEnPrimerPlano,
    );
    _observandoFcm = true;
  }

  void _disponibilidadActualizada() {
    if (!Actualizacion103.actual.value.consultado) return;
    if (_observandoFcm) {
      unawaited(_reanudarFcm());
    } else {
      _observarFcm();
    }
  }

  Future<void> _synchronizeGeofenceAccount(Session? session) async {
    final service = ProductionGeofencingService();
    // Ignore an outdated queued authentication event.
    if (Supabase.instance.client.auth.currentSession?.accessToken !=
        session?.accessToken) {
      return;
    }
    if (!ProductionGeofencingService.stagingBuild) {
      try {
        await GeofenceAuthorizationGate.block().timeout(
          const Duration(seconds: 2),
        );
      } catch (_) {
        // Still attempt native cleanup when the separate persistence channel fails.
      }
    }
    if (Supabase.instance.client.auth.currentSession?.accessToken !=
        session?.accessToken) {
      return;
    }
    await service.accountChanged(session?.user.id);
    if (session != null &&
        Supabase.instance.client.auth.currentSession?.accessToken ==
            session.accessToken) {
      await service.updateSession(session);
      await service.prepareHistory();
    }
  }

  Future<void> _start() async {
    if (ProductionGeofencingService.enabledBuild) {
      try {
        await _synchronizeGeofenceAccount(
          Supabase.instance.client.auth.currentSession,
        );
      } catch (_) {
        /* Native delivery fails closed until imported. */
      }
    }
    if (!mounted) return;
    unawaited(PreferenciasAlertasProximidadLocal().sincronizarBajaPendiente());
    await _controller.iniciar();
    if (ProductionGeofencingService.enabledBuild) {
      await ProductionGeofencingService().synchronize(automatic: true);
    }
  }

  Future<void> _onNativeMethod(MethodCall call) async {
    if (call.method != 'notificationOpened') return;
    final args = call.arguments;
    if (args is Map) {
      final promotionId = args['promotionId'];
      final establishmentId = args['establishmentId'];
      final sesionId = args['sessionId'];
      if (promotionId is String &&
          establishmentId is String &&
          sesionId is String) {
        await _abrirPromocionVerificada(promotionId, establishmentId, sesionId);
      }
    } else if (args is String) {
      await _abrirEstablecimiento(args);
    }
  }

  Future<void> _consumeNativeNotification() async {
    try {
      final payload = await _geofenceChannel.invokeMethod<Object?>(
        'consumePendingNotification',
      );
      if (payload is Map || payload is String) {
        await _onNativeMethod(MethodCall('notificationOpened', payload));
      }
    } on PlatformException {
      // El canal solo existe en Android y el build experimental de Staging.
    } on MissingPluginException {
      // Facilita pruebas Flutter y otras plataformas.
    }
  }

  Future<void> _abrirEstablecimiento(
    String id, {
    String? promocion,
    bool Function()? vigente,
  }) async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || vigente?.call() == false) return;
      final cargar =
          widget.cargarEstablecimiento ??
          EstablecimientoPublicoService().obtenerPorId;
      final establecimiento = await cargar(id);
      if (!mounted || vigente?.call() == false) return;
      if (establecimiento == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Este establecimiento ya no está disponible.'),
          ),
        );
        return;
      }
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => DetalleEstablecimientoScreen(
            establecimiento: establecimiento,
            promocionInicialId: promocion,
          ),
        ),
      );
    } catch (_) {
      if (!mounted || vigente?.call() == false) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos abrir el establecimiento. Inténtalo de nuevo.',
          ),
        ),
      );
    }
  }

  Future<void> _abrirPromocionPush(FcmPromotionMessage aviso) async {
    final sesion = SessionNotificationBarrier.sessionId(
      Supabase.instance.client.auth.currentSession,
    );
    if (sesion != null && await _avisoFcmVigente(aviso)) {
      await _abrirPromocionVerificada(
        aviso.promotionId,
        aviso.establishmentId,
        sesion,
      );
    }
  }

  Future<void> _abrirPromocionVerificada(
    String promocion,
    String negocio,
    String sesion,
  ) async {
    final auth = Supabase.instance.client.auth;
    bool vigente() =>
        !SessionNotificationBarrier.blocked &&
        SessionNotificationBarrier.sessionId(auth.currentSession) == sesion;
    final clave = '$sesion|$promocion';
    if (!vigente() || !_abriendo.add(clave)) return;
    try {
      final autorizada =
          !BillingFunctionalOptions.radarValidado &&
              !Actualizacion103.actual.value.geofencing
          ? await _promocionAlphaVigente(promocion, negocio)
          : await _proximidad.puedeAbrir(promocion, negocio);
      if (!autorizada) {
        if (mounted && vigente()) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Esta promoción ya no está disponible.'),
            ),
          );
        }
        return;
      }
      if (mounted && vigente()) {
        await _abrirEstablecimiento(
          negocio,
          promocion: promocion,
          vigente: vigente,
        );
      }
    } catch (_) {
      if (mounted && vigente()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No pudimos validar esta promoción.')),
        );
      }
    } finally {
      _abriendo.remove(clave);
    }
  }

  Future<bool> _promocionAlphaVigente(String id, String negocio) async {
    final oferta = await PromocionPublicaService().obtenerPorId(id);
    return oferta != null &&
        oferta.establecimientoId == negocio &&
        oferta.activa &&
        oferta.estaVigenteEn(DateTime.now());
  }

  Future<bool> _avisoFcmVigente(FcmPromotionMessage aviso) async {
    if (!Actualizacion103.habilitada) return true;
    try {
      return await Supabase.instance.client
          .rpc<bool>(
            'proximidad_abrir_aviso_fcm',
            params: {
              'p_evento': aviso.eventId,
              'p_promocion': aviso.promotionId,
              'p_establecimiento': aviso.establishmentId,
            },
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return false;
    }
  }

  void _mostrarPushEnPrimerPlano(FcmPromotionMessage mensaje) {
    unawaited(_validarPushEnPrimerPlano(mensaje));
  }

  Future<void> _validarPushEnPrimerPlano(FcmPromotionMessage mensaje) async {
    try {
      final vigente = Actualizacion103.habilitada
          ? await _avisoFcmVigente(mensaje)
          : await _proximidad.puedeAbrir(
              mensaje.promotionId,
              mensaje.establishmentId,
            );
      if (!vigente || !mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Tienes una promoción cercana disponible.'),
          action: SnackBarAction(
            label: 'Ver promoción',
            onPressed: () => unawaited(_abrirPromocionPush(mensaje)),
          ),
        ),
      );
    } catch (_) {
      // Ante falta de autorización o red no se presenta contenido.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reanudarServicios());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _controller.suspenderPorCicloDeVida();
    }
  }

  Future<void> _reanudarFcm() async {
    try {
      if (!BillingFunctionalOptions.enabled ||
          (Actualizacion103.habilitada &&
              Actualizacion103.actual.value.consultado)) {
        await _pushService.reconcileAfterResume();
      }
    } catch (_) {
      // Push registration must not keep the foreground Radar paused.
    }
  }

  Future<void> _reanudarServicios() async {
    unawaited(PreferenciasAlertasProximidadLocal().sincronizarBajaPendiente());
    unawaited(_reanudarFcm());
    if (!mounted) return;
    await _controller.reanudar();
    if (ProductionGeofencingService.enabledBuild) {
      await ProductionGeofencingService().synchronize(automatic: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Actualizacion103.habilitada) {
      Actualizacion103.actual.removeListener(_disponibilidadActualizada);
    }
    unawaited(_authSubscription?.cancel());
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MonitorProximidadScope(controller: _controller, child: widget.child);
}

class MonitorProximidadScope extends InheritedWidget {
  const MonitorProximidadScope({
    required this.controller,
    required super.child,
    super.key,
  });

  final MonitorProximidadController controller;

  static MonitorProximidadController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MonitorProximidadScope>()
      ?.controller;

  static Widget wrapRouteIfAvailable({
    required BuildContext context,
    required Widget child,
  }) {
    final controller = maybeOf(context);
    if (controller == null) return child;
    return MonitorProximidadScope(controller: controller, child: child);
  }

  @override
  bool updateShouldNotify(MonitorProximidadScope oldWidget) =>
      controller != oldWidget.controller;
}
