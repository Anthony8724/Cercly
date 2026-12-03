import 'package:cercly/config/alpha_supabase_client.dart';
import 'package:cercly/config/busqueda_options.dart';
import 'package:cercly/config/calificaciones_options.dart';
import 'package:cercly/config/ofertas_options.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/ofertas/services/oferta_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const origin = 'https://aimubazregckmjchnszf.supabase.co';
  late AlphaSupabaseClient client;
  late List<http.Request> sent;

  setUp(() {
    sent = [];
    client = AlphaSupabaseClient(MockClient((request) async {
      sent.add(request);
      return http.Response('{}', 200);
    }));
  });
  tearDown(() => client.close());

  final endpoints = <String, bool>{
    'mi_calificacion_establecimiento': CalificacionesOptions.habilitadas,
    'calificar_establecimiento': CalificacionesOptions.habilitadas,
    'eliminar_mi_calificacion': CalificacionesOptions.habilitadas,
    'estadisticas_calificaciones_establecimiento': CalificacionesOptions.habilitadas,
    'admin_calificaciones_establecimiento': CalificacionesOptions.habilitadas,
    'admin_moderar_calificacion': CalificacionesOptions.habilitadas,
    'buscar_establecimientos_v2': BusquedaOptions.v2Habilitada,
    'sugerencias_busqueda': BusquedaOptions.v2Habilitada,
    'ofertas_establecimiento_gestion': OfertasOptions.habilitadas,
    'guardar_oferta_establecimiento': OfertasOptions.habilitadas,
    'eliminar_oferta_establecimiento': OfertasOptions.habilitadas,
  };

  for (final entry in endpoints.entries) {
    test('RPC ${entry.key} respeta su bandera y solo permite POST', () async {
      final uri = Uri.parse('$origin/rest/v1/rpc/${entry.key}');
      if (entry.value) {
        expect((await client.post(uri)).statusCode, 200);
        expect(sent, hasLength(1));
      } else {
        await expectLater(client.post(uri), throwsA(isA<AlphaOperationBlocked>()));
        expect(sent, isEmpty);
      }
      final count = sent.length;
      await expectLater(client.get(uri), throwsA(isA<AlphaOperationBlocked>()));
      expect(sent, hasLength(count));
    });
  }

  test('resumen solo lectura, tablas privadas y otros orígenes bloqueados', () async {
    final resumen = Uri.parse('$origin/rest/v1/resumen_calificaciones');
    if (CalificacionesOptions.habilitadas) {
      expect((await client.get(resumen)).statusCode, 200);
    } else {
      await expectLater(client.get(resumen), throwsA(isA<AlphaOperationBlocked>()));
    }
    sent.clear();
    await expectLater(client.post(resumen), throwsA(isA<AlphaOperationBlocked>()));
    await expectLater(client.delete(resumen), throwsA(isA<AlphaOperationBlocked>()));
    await expectLater(client.get(Uri.parse('$origin/rest/v1/calificaciones_establecimiento')), throwsA(isA<AlphaOperationBlocked>()));
    await expectLater(client.post(Uri.parse('$origin/rest/v1/ofertas_establecimiento')), throwsA(isA<AlphaOperationBlocked>()));
    await expectLater(client.post(Uri.parse('$origin/rest/v1/rpc/no_autorizada')), throwsA(isA<AlphaOperationBlocked>()));
    await expectLater(client.post(Uri.parse('https://dlajxviqhkdcqnmczhvr.supabase.co/rest/v1/rpc/calificar_establecimiento')), throwsA(isA<AlphaOperationBlocked>()));
    expect(sent, isEmpty);
  });

  test('rechazo local no se comunica como falta de internet', () {
    expect(CalificacionService.traducirError(AlphaOperationBlocked()).mensaje,
        isNot(contains('Sin conexión')));
    expect(OfertaService.traducirError(AlphaOperationBlocked()).mensaje,
        OfertaService.mensajeNoDisponible);
  });
}
