import 'features/auth/services/secure_session_storage.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/actualizacion_103.dart';
import 'config/alpha_supabase_client.dart';
import 'config/billing_functional_options.dart';
import 'config/billing_license_options.dart';
import 'config/billing_usb_options.dart';
import 'config/billing_usb_http.dart'
    if (dart.library.io) 'config/billing_usb_http_io.dart';
import 'config/supabase_options.dart';
import 'evaluation/cercly_ui_evaluation_app.dart';
import 'features/auth/screens/auth_gate.dart';
import 'features/auth/screens/auth_recovery_host.dart';
import 'features/notificaciones/widgets/monitor_proximidad_app.dart';
import 'shared/widgets/bienvenida_permisos.dart';
import 'shared/ui/environment_banner.dart';
import 'sky/sky_controller.dart';
import 'sky/sky_theme.dart';

const _qaAndroidLocal = bool.fromEnvironment('CERCLY_ANDROID_LOCAL_QA');
const _qaProximidad = bool.fromEnvironment('CERCLY_ANDROID_PROXIMITY_QA');
const _qaBilling = bool.fromEnvironment('CERCLY_ANDROID_BILLING_QA');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const uiEvaluation = bool.fromEnvironment('CERCLY_UI_EVALUATION');
  const demoRelease = bool.fromEnvironment('CERCLY_DEMO_RELEASE');
  const staging = bool.fromEnvironment('CERCLY_STAGING');
  if ((BillingLicenseOptions.enabled && !BillingLicenseOptions.isValid) ||
      (BillingFunctionalOptions.enabled && !BillingFunctionalOptions.isValid)) {
    runApp(const ConfiguracionEntornoInvalidaApp());
    return;
  }
  http.Client? clienteUsb;
  if (BillingUsbOptions.enabled) {
    try {
      if (!BillingUsbOptions.isValid) throw const FormatException();
      clienteUsb = billingUsbClient(BillingUsbOptions.certificate);
    } catch (_) {
      runApp(const ConfiguracionEntornoInvalidaApp());
      return;
    }
  }
  if (((_qaProximidad || _qaBilling) && !_qaAndroidLocal) ||
      (_qaBilling &&
          (_qaProximidad ||
              const bool.fromEnvironment('CERCLY_OWNER_LOCAL_SIMULATION') ||
              const bool.fromEnvironment('CERCLY_DIFUSION_PATROCINADA'))) ||
      (_qaAndroidLocal &&
          (!kDebugMode ||
              kIsWeb ||
              defaultTargetPlatform != TargetPlatform.android ||
              uiEvaluation ||
              demoRelease ||
              staging ||
              SupabaseOptions.url != 'http://127.0.0.1:54321' ||
              !SupabaseOptions.publishableKey.startsWith('sb_publishable_')))) {
    runApp(const ConfiguracionEntornoInvalidaApp());
    return;
  }
  if (demoRelease && !uiEvaluation) {
    runApp(const EvaluationConfigurationRejectedApp());
    return;
  }
  if (uiEvaluation) {
    if (SupabaseOptions.url.isNotEmpty ||
        SupabaseOptions.publishableKey.isNotEmpty) {
      runApp(const EvaluationConfigurationRejectedApp());
      return;
    }
    runApp(const CerclyUiEvaluationApp());
    return;
  }

  if (!SupabaseOptions.isConfigured) {
    runApp(const ConfiguracionFaltanteApp());
    return;
  }

  if (staging &&
      Uri.tryParse(SupabaseOptions.url)?.host !=
          'dlajxviqhkdcqnmczhvr.supabase.co') {
    runApp(const ConfiguracionEntornoInvalidaApp());
    return;
  }

  await Supabase.initialize(
    url: SupabaseOptions.url,
    publishableKey: SupabaseOptions.publishableKey,
    httpClient: BillingFunctionalOptions.enabled
        ? AlphaSupabaseClient(
            null,
            Actualizacion103.habilitada ? Actualizacion103.actual : null,
          )
        : clienteUsb,
    authOptions: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? FlutterAuthClientOptions(
            localStorage: SecureSessionStorage(url: SupabaseOptions.url),
            detectSessionInUri:
                !BillingLicenseOptions.enabled && !BillingUsbOptions.enabled,
          )
        : const FlutterAuthClientOptions(),
  );

  runApp(const CerclyApp());
}

class EvaluationConfigurationRejectedApp extends StatelessWidget {
  const EvaluationConfigurationRejectedApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Evaluación bloqueada: esta compilación contiene configuración de Supabase. Compila sin SUPABASE_URL ni SUPABASE_PUBLISHABLE_KEY.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    ),
  );
}

class CerclyApp extends StatefulWidget {
  const CerclyApp({super.key, this.skyController});
  final SkyController? skyController;

  @override
  State<CerclyApp> createState() => _CerclyAppState();
}

class _CerclyAppState extends State<CerclyApp> with WidgetsBindingObserver {
  late final SkyController _sky = widget.skyController ?? SkyController();

  @override
  void initState() {
    super.initState();
    unawaited(_sky.start());
    if (Actualizacion103.habilitada) {
      WidgetsBinding.instance.addObserver(this);
      _actualizarDisponibilidad();
    }
  }

  void _actualizarDisponibilidad() =>
      unawaited(Actualizacion103.actual.actualizar(Supabase.instance.client));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _actualizarDisponibilidad();
  }

  @override
  void dispose() {
    if (Actualizacion103.habilitada) {
      WidgetsBinding.instance.removeObserver(this);
    }
    if (widget.skyController == null) _sky.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _sky,
      builder: (context, _) => SkyScope(
        controller: _sky,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Cercly',
          builder: (context, child) {
            final app = EnvironmentBanner(
              child: child ?? const SizedBox.shrink(),
            );
            return Actualizacion103.habilitada
                ? Actualizacion103Scope(
                    notifier: Actualizacion103.actual,
                    child: app,
                  )
                : app;
          },
          theme: skyTheme(_sky.palette),
          themeAnimationDuration: Duration.zero,
          home: const AuthRecoveryHost(
            child:
                BillingLicenseOptions.enabled ||
                    BillingUsbOptions.enabled ||
                    (_qaAndroidLocal && !_qaProximidad)
                ? AuthGate()
                : MonitorProximidadApp(
                    child: _qaProximidad
                        ? AuthGate()
                        : BienvenidaPermisos(child: AuthGate()),
                  ),
          ),
        ),
      ),
    );
  }
}

class ConfiguracionEntornoInvalidaApp extends StatelessWidget {
  const ConfiguracionEntornoInvalidaApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              BillingUsbOptions.enabled
                  ? 'Esta compilación requiere el laboratorio HTTPS por USB.'
                  : BillingLicenseOptions.enabled
                  ? 'Esta compilación requiere el proyecto de licencia de Cercly.'
                  : 'Esta compilación requiere la configuración de su entorno.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    ),
  );
}

class ConfiguracionFaltanteApp extends StatelessWidget {
  const ConfiguracionFaltanteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 64,
                    color: Colors.orange,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Falta configurar Supabase',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Ejecuta Cercly utilizando el archivo '
                    'config/supabase.local.json.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
