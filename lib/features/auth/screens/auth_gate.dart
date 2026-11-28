import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../config/actualizacion_103.dart';
import '../../../config/billing_functional_options.dart';
import '../../../shared/ui/cercly_ui.dart';
import '../../../sky/sky_logo.dart';

import '../../administracion/screens/panel_administrador_screen.dart';
import '../../establecimientos/screens/panel_establecimiento_screen.dart';
import '../../propietario/screens/panel_propietario_screen.dart';
import '../../explorar/controllers/explorar_controller.dart';
import '../../explorar/screens/navegacion_principal_screen.dart';
import '../../usuarios/models/usuario_model.dart';
import '../services/auth_service.dart';
import '../services/account_capabilities.dart';
import '../services/profile_service.dart';
import 'acceso_publico_screen.dart';
import 'account_mode_selector.dart';
import 'mi_cuenta_screen.dart';

typedef CargarRolUsuario = Future<String> Function(String usuarioId);
typedef CargarCapacidadesCuenta = Future<AccountCapabilities> Function(
  String usuarioId,
);
typedef ConstruirNavegacionCuenta = Widget Function(
  BuildContext context,
  DestinoCuenta destino,
);

enum DestinoCuenta { registro, cuenta, negocio, administrador }

DestinoCuenta resolverDestinoCuenta({
  required String rol,
  Map<String, dynamic>? metadatos,
}) {
  if (rol == UsuarioModel.rolAdministrador) {
    return DestinoCuenta.administrador;
  }
  if (rol == UsuarioModel.rolPropietario) {
    return DestinoCuenta.negocio;
  }
  return DestinoCuenta.cuenta;
}

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    this.authStateChanges,
    this.unauthenticatedBuilder,
    this.authenticatedBuilder,
    this.cargarRol,
    this.cargarCapacidades,
    this.construirNavegacion,
    this.explorarController,
    this.intervaloRevalidacion,
    this.service,
  });

  final AuthService? service;
  final Duration? intervaloRevalidacion;
  final Stream<User?>? authStateChanges;
  final WidgetBuilder? unauthenticatedBuilder;
  final WidgetBuilder? authenticatedBuilder;
  final CargarRolUsuario? cargarRol;
  final CargarCapacidadesCuenta? cargarCapacidades;
  final ConstruirNavegacionCuenta? construirNavegacion;
  final ExplorarController? explorarController;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late Stream<User?> _stream;
  bool _retryingSession = false;
  Object? _retryError;

  Future<void> _retrySession() async {
    if (_retryingSession) return;
    setState(() {
      _retryingSession = true;
      _retryError = null;
    });
    try {
      if (widget.authStateChanges == null) {
        await (widget.service ?? AuthService()).retrySession();
      } else {
        _subscribe();
      }
    } catch (error) {
      _retryError = error;
    } finally {
      if (mounted) setState(() => _retryingSession = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  void _subscribe() {
    final source =
        widget.authStateChanges ??
        (widget.service ?? AuthService()).authStateChanges;
    _stream = Stream<User?>.multi((controller) {
      final timer = Timer(const Duration(seconds: 15), () {
        controller.addError(TimeoutException('session'));
      });
      final subscription = source.listen(
        (user) {
          timer.cancel();
          controller.add(user);
        },
        onError: (Object error, StackTrace stack) {
          timer.cancel();
          controller.addError(error, stack);
        },
        onDone: () {
          timer.cancel();
          controller.close();
        },
      );
      controller.onCancel = () {
        timer.cancel();
        return subscription.cancel();
      };
    });
  }

  @override
  void didUpdateWidget(covariant AuthGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authStateChanges != widget.authStateChanges ||
        oldWidget.service != widget.service) {
      _subscribe();
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _stream,
      initialData: widget.authStateChanges == null
          ? (widget.service ?? AuthService()).currentUser
          : null,
      builder: (context, snapshot) {
        if (_retryingSession) {
          return const _PantallaCarga(message: 'Comprobando sesión…');
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AuthService.errorMessage(
                          _retryError ?? snapshot.error!,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      TextButton(
                        onPressed: _retrySession,
                        child: const Text('Reintentar'),
                      ),
                      TextButton(
                        onPressed: () async {
                          try {
                            await (widget.service ?? AuthService()).signOut();
                            if (mounted) setState(_subscribe);
                          } catch (_) {
                            if (mounted) setState(_subscribe);
                          }
                        },
                        child: const Text('Cerrar sesión'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            snapshot.data == null) {
          return const _PantallaCarga(message: 'Comprobando sesión…');
        }

        final usuario = snapshot.data;

        if (usuario == null) {
          return widget.unauthenticatedBuilder?.call(context) ??
              _construirNavegacionPredeterminada(
                context,
                DestinoCuenta.registro,
                controller: widget.explorarController,
              );
        }

        if (widget.authenticatedBuilder != null) {
          return widget.authenticatedBuilder!(context);
        }

        final constructor =
            widget.construirNavegacion ??
            (context, destino) => _construirNavegacionPredeterminada(
              context,
              destino,
              usuarioId: usuario.id,
              controller: widget.explorarController,
            );

        return _PantallaSegunRol(
          key: ValueKey(usuario.id),
          usuario: usuario,
          service: widget.service ?? AuthService(),
          cargarRol: widget.cargarRol,
          cargarCapacidades: widget.cargarCapacidades,
          construirNavegacion: constructor,
          intervaloRevalidacion:
              widget.intervaloRevalidacion ??
              (widget.authStateChanges == null
                  ? const Duration(seconds: 15)
                  : null),
        );
      },
    );
  }

  static Widget _construirNavegacionPredeterminada(
    BuildContext context,
    DestinoCuenta destino, {
    ExplorarController? controller,
    String? usuarioId,
  }) {
    if (destino == DestinoCuenta.administrador) {
      return const PanelAdministradorScreen();
    }

    final comercial =
        !BillingFunctionalOptions.enabled ||
        Actualizacion103Scope.comercialHabilitado(context);
    if (destino == DestinoCuenta.negocio && comercial) {
      return PanelPropietarioScreen.autenticado(usuarioId: usuarioId!);
    }

    late final WidgetBuilder terceraOpcionBuilder;
    late final String etiqueta;
    late final IconData icono;
    late final IconData iconoSeleccionado;

    switch (destino) {
      case DestinoCuenta.registro:
        terceraOpcionBuilder = (_) => const AccesoPublicoScreen();
        etiqueta = 'Regístrate';
        icono = Icons.person_add_outlined;
        iconoSeleccionado = Icons.person_add;
        break;
      case DestinoCuenta.cuenta:
        terceraOpcionBuilder = (_) => const MiCuentaScreen();
        etiqueta = 'Mi cuenta';
        icono = Icons.person_outline;
        iconoSeleccionado = Icons.person;
        break;
      case DestinoCuenta.negocio:
        terceraOpcionBuilder = (_) => const PanelEstablecimientoScreen();
        etiqueta = 'Mi negocio';
        icono = Icons.storefront_outlined;
        iconoSeleccionado = Icons.storefront;
        break;
      case DestinoCuenta.administrador:
        throw StateError('Este modo utiliza su propia navegación.');
    }

    return NavegacionPrincipalScreen(
      terceraOpcionBuilder: terceraOpcionBuilder,
      patrocinioRemoto: comercial,
      terceraOpcionLabel: etiqueta,
      terceraOpcionIcon: icono,
      terceraOpcionSelectedIcon: iconoSeleccionado,
      controller: controller,
    );
  }
}

// Las rutas de gestión se desmontan junto con el modo y la sesión.
class _NavegadorModo extends StatefulWidget {
  const _NavegadorModo({required this.child});
  final Widget child;

  @override
  State<_NavegadorModo> createState() => _NavegadorModoState();
}

class _NavegadorModoState extends State<_NavegadorModo> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    child: NavigatorPopHandler<Object?>(
      onPopWithResult: (result) => _navigator.currentState?.maybePop(result),
      child: Navigator(
        key: _navigator,
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => widget.child),
      ),
    ),
  );
}

class _PantallaSegunRol extends StatefulWidget {
  const _PantallaSegunRol({
    super.key,
    required this.service,
    required this.usuario,
    required this.cargarRol,
    required this.cargarCapacidades,
    required this.construirNavegacion,
    required this.intervaloRevalidacion,
  });

  final AuthService service;
  final User usuario;
  final CargarRolUsuario? cargarRol;
  final CargarCapacidadesCuenta? cargarCapacidades;
  final ConstruirNavegacionCuenta construirNavegacion;
  final Duration? intervaloRevalidacion;

  @override
  State<_PantallaSegunRol> createState() => _PantallaSegunRolState();
}

class _PantallaSegunRolState extends State<_PantallaSegunRol>
    with WidgetsBindingObserver {
  late Future<_EstadoModo> _estadoFuture;
  int _capabilitiesGeneration = 0;
  Timer? _timer;
  bool _revalidando = false;
  int _seleccionModo = 0;
  // Permite explorar sin asumir permisos de cuenta cuando falla la consulta.
  bool _exploracionPublicaTemporal = false;

  static String _claveModo(String id) => 'cercly_modo_cuenta_$id';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cargarCapacidades();
    _iniciarRevalidacion();
  }

  @override
  void didUpdateWidget(covariant _PantallaSegunRol oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.usuario != widget.usuario) _cargarCapacidades();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    if (state == AppLifecycleState.resumed && mounted) {
      if (!_exploracionPublicaTemporal) setState(_cargarCapacidades);
      _iniciarRevalidacion();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _iniciarRevalidacion() {
    final intervalo = widget.intervaloRevalidacion;
    if (intervalo != null) {
      _timer = Timer.periodic(intervalo, (_) => _revalidarEnPrimerPlano());
    }
  }

  Future<void> _revalidarEnPrimerPlano() async {
    if (_revalidando || _exploracionPublicaTemporal) return;
    final generation = _capabilitiesGeneration;
    final seleccion = _seleccionModo;
    _revalidando = true;
    try {
      final anterior = await _estadoFuture;
      final nuevas = await _obtenerCapacidades();
      if (!mounted ||
          generation != _capabilitiesGeneration ||
          seleccion != _seleccionModo) {
        return;
      }
      final vigentes = anterior.capabilities;
      if (nuevas.owner != vigentes.owner ||
          nuevas.admin != vigentes.admin ||
          nuevas.superadmin != vigentes.superadmin ||
          nuevas.role != vigentes.role) {
        setState(() {
          _capabilitiesGeneration++;
          _estadoFuture = Future.value(
            _EstadoModo(
              nuevas,
              nuevas.allows(anterior.mode) ? anterior.mode : nuevas.defaultMode,
            ),
          );
        });
      }
    } catch (error) {
      if (mounted &&
          generation == _capabilitiesGeneration &&
          seleccion == _seleccionModo) {
        final categoria = ProfileService.diagnosticCategory(error);
        if (categoria == ProfileDiagnosticCategory.authorization ||
            categoria == ProfileDiagnosticCategory.sessionExpired) {
          setState(_cargarCapacidades);
        }
      }
    } finally {
      _revalidando = false;
    }
  }

  void _cargarCapacidades() {
    _capabilitiesGeneration++;
    _exploracionPublicaTemporal = false;
    _estadoFuture = _obtenerEstado();
  }

  Future<AccountCapabilities> _obtenerCapacidades() async {
    if (widget.cargarCapacidades != null) {
      return widget.cargarCapacidades!(widget.usuario.id).timeout(
        const Duration(seconds: 15),
      );
    }
    if (widget.cargarRol != null) {
      final role = await widget.cargarRol!(widget.usuario.id).timeout(
        const Duration(seconds: 15),
      );
      if (!UsuarioModel.rolesPermitidos.contains(role)) {
        throw const ProfileException(ProfileFailure.inconsistent);
      }
      return AccountCapabilities.fromRole(role);
    }
    return ProfileService()
        .loadCapabilities(widget.usuario.id)
        .timeout(const Duration(seconds: 20));
  }

  Future<_EstadoModo> _obtenerEstado() async {
    final capabilities = await _obtenerCapacidades();
    String? stored;
    try {
      final prefs = await SharedPreferences.getInstance();
      stored = prefs.getString(_claveModo(widget.usuario.id));
    } catch (_) {
      // La preferencia visual no debe impedir acceder a una cuenta válida.
    }
    final chosen = AccountMode.values.where((mode) => mode.name == stored);
    final mode = chosen.isNotEmpty && capabilities.allows(chosen.first)
        ? chosen.first
        : capabilities.defaultMode;
    return _EstadoModo(capabilities, mode);
  }

  Future<void> _seleccionarModo(AccountMode mode) async {
    final generation = _capabilitiesGeneration;
    final seleccion = ++_seleccionModo;
    final userId = widget.usuario.id;
    try {
      final capabilities = await _obtenerCapacidades();
      if (!mounted ||
          generation != _capabilitiesGeneration ||
          seleccion != _seleccionModo ||
          userId != widget.usuario.id) {
        return;
      }
      if (!capabilities.allows(mode)) {
        setState(_cargarCapacidades);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Este modo ya no está disponible para tu cuenta.'),
          ),
        );
        return;
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_claveModo(widget.usuario.id), mode.name);
      } catch (_) {
        // El cambio sigue siendo válido durante esta sesión.
      }
      if (mounted &&
          generation == _capabilitiesGeneration &&
          seleccion == _seleccionModo) {
        setState(() {
          _estadoFuture = Future.value(_EstadoModo(capabilities, mode));
        });
      }
    } catch (error) {
      if (!mounted ||
          generation != _capabilitiesGeneration ||
          seleccion != _seleccionModo ||
          userId != widget.usuario.id) {
        return;
      }
      debugPrint(
        'Account mode capability check failed: '
        'category=${ProfileService.diagnosticCategory(error).name}',
      );
      setState(_cargarCapacidades);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos verificar tus permisos. Inténtalo de nuevo.',
          ),
        ),
      );
    }
  }

  Future<void> _cerrarSesion() async {
    try {
      await widget.service.signOut().timeout(const Duration(seconds: 15));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AuthService.errorMessage(error))),
        );
      }
    }
  }

  /// Solo muestra Explorar y Mapa, más un aviso de cuenta no disponible.
  /// No se utilizan capacidades guardadas para habilitar privilegios privados.
  Widget _construirExploracionPublica() {
    return Scaffold(
      backgroundColor: CerclyColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Material(
              color: CerclyColors.background,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_off_outlined),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'No pudimos verificar tu cuenta. '
                        'Puedes explorar, pero las funciones privadas '
                        'necesitan una verificación en línea.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(_cargarCapacidades),
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: NavegacionPrincipalScreen(
                terceraOpcionBuilder: (_) => Scaffold(
                  backgroundColor: CerclyColors.background,
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.person_off_outlined, size: 40),
                          const SizedBox(height: 12),
                          const Text(
                            'Cuenta temporalmente no disponible',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Cuando recuperes la conexión, pulsa Reintentar '
                            'para verificar el acceso a tu cuenta.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton(
                            onPressed: () => setState(_cargarCapacidades),
                            child: const Text('Reintentar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                terceraOpcionLabel: 'Mi cuenta',
                terceraOpcionIcon: Icons.person_outline,
                terceraOpcionSelectedIcon: Icons.person,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_EstadoModo>(
      future: _estadoFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _PantallaCarga();
        }

        if (snapshot.hasError) {
          if (_exploracionPublicaTemporal) {
            return _construirExploracionPublica();
          }
          return Scaffold(
            backgroundColor: CerclyColors.background,
            body: Column(
              children: [
                const CerclyPageHeader(
                  title: 'Cercly',
                  subtitle: 'No pudimos cargar tu cuenta',
                  icon: Icons.person_rounded,
                ),
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: CerclySectionCard(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 70,
                                  height: 70,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFFEEEE),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.error_outline_rounded,
                                    size: 38,
                                    color: Colors.redAccent,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'No pudimos cargar tu perfil.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: CerclyColors.text,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  AuthService.errorMessage(snapshot.error!),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: CerclyColors.muted,
                                    height: 1.35,
                                  ),
                                ),
                                const SizedBox(height: 22),
                                SizedBox(
                                  width: double.infinity,
                                  height: 50,
                                  child: FilledButton.icon(
                                    onPressed: () {
                                      setState(_cargarCapacidades);
                                    },
                                    style: FilledButton.styleFrom(
                                      backgroundColor: CerclyColors.blue,
                                    ),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text(
                                      'Reintentar',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: () => setState(() {
                                    _exploracionPublicaTemporal = true;
                                  }),
                                  icon: const Icon(Icons.explore_outlined),
                                  label: const Text(
                                    'Explorar sin acceder a mi cuenta',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: _cerrarSesion,
                                  icon: const Icon(Icons.logout_rounded),
                                  label: const Text('Cerrar sesión'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final estado = snapshot.requireData;
        final destino = switch (estado.mode) {
          AccountMode.usuario => DestinoCuenta.cuenta,
          AccountMode.propietario => DestinoCuenta.negocio,
          AccountMode.administracion => DestinoCuenta.administrador,
        };
        final pantalla = widget.construirNavegacion(context, destino);
        return AccountModeScope(
          capabilities: estado.capabilities,
          selected: estado.mode,
          select: _seleccionarModo,
          refresh: () async => setState(_cargarCapacidades),
          child: KeyedSubtree(
            key: ValueKey((
              estado.mode,
              estado.mode == AccountMode.propietario &&
                  Actualizacion103Scope.comercialHabilitado(context),
            )),
            child: estado.mode == AccountMode.usuario
                ? pantalla
                : _NavegadorModo(child: pantalla),
          ),
        );
      },
    );
  }
}

class _EstadoModo {
  const _EstadoModo(this.capabilities, this.mode);
  final AccountCapabilities capabilities;
  final AccountMode mode;
}

class _PantallaCarga extends StatelessWidget {
  const _PantallaCarga({this.message = 'Cargando tu perfil…'});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CerclyColors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SkyMark(size: 54),
            SizedBox(height: 14),
            SkyWordmark(size: 24),
            Text(message),
            const SizedBox(height: 16),
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: CerclyColors.blue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
