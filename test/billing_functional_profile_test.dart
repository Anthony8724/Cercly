import 'dart:convert';

import 'package:cercly/config/alpha_supabase_client.dart';
import 'package:cercly/config/billing_functional_options.dart';
import 'package:cercly/features/administracion/screens/panel_administrador_screen.dart';
import 'package:cercly/features/auth/screens/auth_gate.dart';
import 'package:cercly/features/establecimientos/screens/panel_establecimiento_screen.dart';
import 'package:cercly/features/explorar/screens/navegacion_principal_screen.dart';
import 'package:cercly/features/propietario/billing/play_qa.dart';
import 'package:cercly/features/propietario/screens/panel_propietario_screen.dart';
import 'package:cercly/features/ugc/ugc_screen.dart';
import 'package:cercly/features/promociones/widgets/patrocinios_admin.dart';
import 'package:flutter/material.dart';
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
}
