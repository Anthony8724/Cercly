import 'dart:convert';

import 'package:cercly/config/actualizacion_103.dart';
import 'package:cercly/config/alpha_supabase_client.dart';
import 'package:cercly/config/billing_functional_options.dart';
import 'package:cercly/features/administracion/screens/panel_administrador_screen.dart';
import 'package:cercly/features/auth/screens/auth_gate.dart';
import 'package:cercly/features/establecimientos/screens/panel_establecimiento_screen.dart';
import 'package:cercly/features/explorar/screens/navegacion_principal_screen.dart';
import 'package:cercly/features/notificaciones/services/production_geofencing_service.dart';
import 'package:cercly/features/notificaciones/widgets/production_proximity_section.dart';
import 'package:cercly/features/propietario/billing/play_qa.dart';
import 'package:cercly/features/propietario/screens/panel_propietario_screen.dart';
import 'package:cercly/features/ugc/ugc_screen.dart';
import 'package:cercly/features/promociones/widgets/patrocinios_admin.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final llamadas = <String>[];
  const nombre = 'cuenta-sintetica';
  setUpAll(() async {
    if (!BillingFunctionalOptions.enabled) return;
    SharedPreferences.setMockInitialValues({});
    final usuario = {
      'id': nombre,
      'aud': 'authenticated',
      'created_at': '2026-01-01',
      'app_metadata': {},
      'user_metadata': {},
    };
    final expiracion = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final token = base64Url
        .encode(utf8.encode(jsonEncode({'exp': expiracion})))
        .replaceAll('=', '');
    await Supabase.initialize(
      url: BillingFunctionalOptions.origin,
      publishableKey: 'sb_publishable_sintetica',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: AlphaSupabaseClient(
        MockClient((r) async {
          llamadas.add(r.url.path);
          final cuerpo = switch (r.url.path) {
            '/rest/v1/usuarios' => [
              {'id': nombre, 'rol': 'administrador'},
            ],
            '/rest/v1/rpc/mis_capacidades' => [
              {
                'rol': 'administrador',
                'propietario': true,
                'administrador': true,
                'superadministrador': false,
              },
            ],
            _ => [],
          };
          return http.Response(
            jsonEncode(cuerpo),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }),
      ),
    );
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'user': usuario,
        'access_token': 'e30.$token.sintetico',
        'refresh_token': 'sintetico',
        'token_type': 'bearer',
        'expires_at': expiracion,
      }),
    );
  });
  tearDownAll(() async {
    if (BillingFunctionalOptions.enabled) await Supabase.instance.dispose();
  });

  testWidgets('modos autorizados de Alpha con los módulos comerciales cerrados', (
    tester,
  ) async {
    final user = Supabase.instance.client.auth.currentUser!;
    await tester.pumpWidget(
      MaterialApp(home: AuthGate(authStateChanges: Stream.value(user))),
    );
    await tester.pumpAndSettle();
    expect(
      find.byType(PanelAdministradorScreen),
      findsOneWidget,
      reason:
          'Operaciones: $llamadas. Texto: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
    );
    expect(llamadas, contains('/rest/v1/rpc/mis_capacidades'));
    final selector = find.byKey(const Key('selector-modos-cuenta'));
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Propietario'));
    await tester.pumpAndSettle();
    final nav = tester.widget<NavegacionPrincipalScreen>(
      find.byType(NavegacionPrincipalScreen),
    );
    expect(nav.patrocinioRemoto, isFalse);
    expect(nav.terceraOpcionLabel, 'Mi negocio');
    expect(
      nav.terceraOpcionBuilder(
        tester.element(find.byType(NavegacionPrincipalScreen)),
      ),
      isA<PanelEstablecimientoScreen>(),
    );
    expect(find.byType(PanelPropietarioScreen), findsNothing);
    expect(billingQaVisible, isFalse);

    await tester.tap(find.text('Mi negocio'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelEstablecimientoScreen), findsOneWidget);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usuario'));
    await tester.pumpAndSettle();
    expect(find.text('Mi cuenta'), findsOneWidget);

    await tester.tap(find.text('Mi cuenta'));
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Administración'));
    await tester.pumpAndSettle();
    expect(find.byType(PanelAdministradorScreen), findsOneWidget);
    expect(Supabase.instance.client.auth.currentUser?.id, nombre);
  }, skip: !BillingFunctionalOptions.enabled);

  testWidgets('moderación conserva denuncias y excluye campañas', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: UgcScreen(administracion: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PatrociniosAdmin), findsNothing);
    expect(llamadas, contains('/rest/v1/rpc/ugc_denuncias_admin'));
    expect(llamadas.where((ruta) => ruta.contains('patrocin')), isEmpty);
  }, skip: !BillingFunctionalOptions.enabled);
  testWidgets(
    'release 30 monta el panel comercial y regresa a Mi negocio al retirarlo',
    (tester) async {
      final capacidades = Actualizacion103();
      final user = Supabase.instance.client.auth.currentUser!;
      SharedPreferences.setMockInitialValues({
        'cercly_modo_cuenta_$nombre': 'propietario',
      });
      await tester.pumpWidget(
        Actualizacion103Scope(
          notifier: capacidades,
          child: MaterialApp(
            home: AuthGate(authStateChanges: Stream.value(user)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mi negocio'), findsOneWidget);
      capacidades.value = (
        comercial: true,
        radar: false,
        geofencing: false,
        fcm: false,
        consultado: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(PanelPropietarioScreen), findsOneWidget);
      expect(billingQaVisible, isFalse);
      capacidades.value = (
        comercial: false,
        radar: false,
        geofencing: false,
        fcm: false,
        consultado: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(PanelPropietarioScreen), findsNothing);
      expect(find.text('Mi negocio'), findsOneWidget);
      expect(Supabase.instance.client.auth.currentUser?.id, nombre);
      await tester.pumpWidget(const SizedBox());
      capacidades.dispose();
    },
    skip: !Actualizacion103.habilitada,
  );
  testWidgets(
    'el permiso de segundo plano sigue a los permisos de ubicación y avisos',
    (tester) async {
      final visible = Actualizacion103()
        ..value = (
          comercial: false,
          radar: true,
          geofencing: true,
          fcm: false,
          consultado: true,
        );
      final canal = const MethodChannel(
        ProductionGeofencingService.channelName,
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      var permisoNotificar = false;
      messenger.setMockMethodCallHandler(canal, (llamada) async {
        if (llamada.method == 'status') {
          return {
            'consent': true,
            'precise': true,
            'notifications': permisoNotificar,
            'foregroundAlerts': true,
          };
        }
        if (llamada.method == 'requestForegroundPermissions') {
          permisoNotificar = true;
          return true;
        }
        fail('Solicitud prematura a Android: ${llamada.method}');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(canal, null));
      await tester.pumpWidget(
        Actualizacion103Scope(
          notifier: visible,
          child: const MaterialApp(
            home: Scaffold(body: ProductionProximitySection()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final siguiente = find.text('Configurar ubicación en segundo plano');
      expect(siguiente, findsNothing);
      await tester.tap(find.text('Conceder permisos de ubicación y avisos'));
      await tester.pumpAndSettle();
      expect(siguiente, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      visible.dispose();
    },
    skip: !Actualizacion103.geofencingIncluido,
  );
}
