import 'dart:convert';

import 'package:cercly/features/solicitudes_establecimientos/screens/solicitudes_administrador_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <http.Request>[];
  var estado = 'pendiente';
  var tipo = 'correccion';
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
        if (r.url.path == '/rest/v1/categorias') {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        if (r.method == 'GET' &&
            r.url.path == '/rest/v1/solicitudes_establecimientos') {
          return http.Response(
            jsonEncode([
              {
                'id': 'solicitud',
                'solicitante_id': 'usuario',
                'establecimiento_id': 'negocio',
                'mensaje': 'Revisar la dirección publicada.',
                'tipo': tipo,
                'estado': estado,
                'creado_en': '2026-11-07T12:00:00Z',
                'datos_propuestos': {
                  'descripcion_solicitud': 'Revisar la dirección publicada.',
                },
                'solicitante': {'nombre': 'Solicitante de prueba'},
                'establecimiento': {
                  'nombre': 'Negocio de prueba',
                  'direccion': 'Dirección de prueba',
                },
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: r,
          );
        }
        if (r.method == 'POST' &&
            r.url.path == '/rest/v1/rpc/responder_solicitud_establecimiento') {
          estado = jsonDecode(r.body)['p_estado'] as String;
          return http.Response('', 204, request: r);
        }
        throw StateError(
          'Contrato no autorizado en la prueba: ${r.method} ${r.url.path}',
        );
      }),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());
  for (final caso in [
    ('correccion', 'aprobada'),
    ('correccion', 'rechazada'),
    ('acceso', 'aprobada'),
  ]) {
    testWidgets(
      '${caso.$1}: decisión ${caso.$2} conserva operación manual y mensajes precisos',
      (tester) async {
        requests.clear();
        estado = 'pendiente';
        tipo = caso.$1;
        await tester.pumpWidget(
          const MaterialApp(home: SolicitudesAdministradorScreen()),
        );
        await tester.pumpAndSettle();
        final label = caso.$2 == 'aprobada' ? 'Aprobar' : 'Rechazar';
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.textContaining(
            'No cambia los datos del establecimiento automáticamente.',
          ),
          tipo == 'correccion' ? findsOneWidget : findsNothing,
        );
        await tester.enterText(
          find.byType(TextFormField),
          'Revisión manual documentada',
        );
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, label),
          ),
        );
        await tester.pumpAndSettle();
        final writes = requests.where((r) => r.method != 'GET').toList();
        expect(writes, hasLength(1));
        expect(
          writes.single.url.path,
          '/rest/v1/rpc/responder_solicitud_establecimiento',
        );
        expect(jsonDecode(writes.single.body)['p_estado'], caso.$2);
        if (tipo == 'correccion' && caso.$2 == 'aprobada') {
          expect(
            find.text(
              'Revisión aprobada. La ficha no se modificó automáticamente.',
            ),
            findsOneWidget,
          );
          expect(find.text('Corrección aplicada y registrada.'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
