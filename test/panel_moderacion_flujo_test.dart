import 'dart:convert';

import 'package:cercly/features/administracion/screens/panel_administrador_screen.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'establecimiento_edicion_moderacion_service_test.dart' show ficha;
import 'profile_service_test.dart' show sessionJson;

/// Listado administrativo sintético, sin identidades.
class _CalificacionesAdmin implements CalificacionesGestionRepository {
  final listados = <String>[];

  @override
  Future<EstadisticasCalificacion> estadisticas(String id) =>
      throw UnimplementedError();

  @override
  Future<List<CalificacionAdmin>> listarAdmin(
    String id, {
    int limite = 50,
    int desplazamiento = 0,
  }) async {
    listados.add(id);
    return const [
      CalificacionAdmin(
        id: 'c1',
        estrellas: 2,
        excluida: false,
        cuentaReciente: true,
        altasAutor24h: 4,
      ),
    ];
  }

  @override
  Future<void> moderar(
    String id, {
    required bool excluir,
    required String motivo,
  }) async {}
}

void main() {
  var estado = 'pendiente';
  var publicable = false;
  final requests = <http.Request>[];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      publishableKey: 'public-test',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((r) async {
        requests.add(r);
        if (r.url.path == '/rest/v1/rpc/moderar_estado_establecimiento') {
          final params = jsonDecode(r.body) as Map;
          expect(
            params.keys,
            unorderedEquals(['p_id', 'p_estado', 'p_publicable']),
          );
          estado = params['p_estado'] as String;
          publicable = params['p_publicable'] as bool;
          return http.Response('', 204, request: r);
        }
        expect(r.method, 'GET');
        final value = ficha(estado: estado, publicable: publicable);
        return http.Response(
          jsonEncode(r.url.queryParameters.containsKey('id') ? value : [value]),
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      }),
    );
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode(sessionJson()),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());

  for (final inicial in ['pendiente', 'rechazado', 'aprobado']) {
    testWidgets(
      'panel $inicial confirma republicación mediante RPC, sin UPDATE directo',
      (tester) async {
        estado = inicial;
        publicable = false;
        requests.clear();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: skyTheme(SkyPalette.forEnvironment(SkyEnvironment.noche)),
            home: const PanelAdministradorScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('administrar-denuncias-ugc')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('administrar-campanas-destacadas')),
          findsNothing,
        );
        expect(
          requests.where((r) => r.url.path.contains('destacadas')),
          isEmpty,
        );
        if (inicial != 'pendiente') {
          final filter = find
              .text(inicial == 'rechazado' ? 'Rechazados' : 'Aprobados')
              .last;
          await tester.ensureVisible(filter);
          await tester.tap(filter);
          await tester.pumpAndSettle();
        }
        final action = find.text(switch (inicial) {
          'pendiente' => 'Aprobar',
          'rechazado' => 'Cambiar a aprobado',
          _ => 'Publicar ficha aprobada',
        });
        await tester.ensureVisible(action);
        await tester.tap(action);
        // El indicador de operación permanece animado detrás del diálogo.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('confirmar-moderacion')), findsOneWidget);
        expect(requests.where((r) => r.method == 'POST'), isEmpty);
        await tester.tap(find.byKey(const Key('confirmar-moderacion')));
        await tester.pumpAndSettle();
        expect(find.text('Ficha aprobada y publicada.'), findsOneWidget);
        expect(estado, 'aprobado');
        expect(publicable, isTrue);
        expect(requests.where((r) => r.method == 'POST'), hasLength(1));
        expect(requests.where((r) => r.method == 'PATCH'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final conFlag in [false, true]) {
    testWidgets(
      'la ficha del administrador ${conFlag ? 'abre' : 'no muestra'} las calificaciones',
      (tester) async {
        estado = 'pendiente';
        publicable = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repo = _CalificacionesAdmin();
        await tester.pumpWidget(
          MaterialApp(
            theme: skyTheme(SkyPalette.forEnvironment(SkyEnvironment.dia)),
            home: PanelAdministradorScreen(
              mostrarCalificaciones: conFlag,
              calificacionesRepositorio: repo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final verDetalles = find.text('Ver detalles').first;
        await tester.ensureVisible(verDetalles);
        await tester.tap(verDetalles);
        await tester.pumpAndSettle();
        final boton = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'admin-calificaciones-',
              ),
        );
        if (!conFlag) {
          expect(boton, findsNothing);
          return;
        }
        await tester.ensureVisible(boton);
        await tester.tap(boton);
        await tester.pumpAndSettle();
        expect(repo.listados, hasLength(1));
        expect(find.text('Altas del autor en 24 h: 4'), findsOneWidget);
        expect(find.byKey(const Key('moderar-c1')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
