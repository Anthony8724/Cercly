import 'dart:convert';
import 'dart:io';

import 'package:cercly/features/solicitudes_establecimientos/services/solicitud_establecimiento_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'profile_service_test.dart' show clientFor;

void main() {
  for (final tipo in ['correccion', 'reclamar', 'acceso']) {
    test(
      '$tipo conserva INSERT y payload compatibles con el servidor actual',
      () async {
        final requests = <http.Request>[];
        final client = await clientFor((r) async {
          requests.add(r);
          expect(r.method, 'POST');
          expect(r.url.path, '/rest/v1/solicitudes_establecimientos');
          return http.Response(
            jsonEncode({'id': 'solicitud'}),
            201,
            headers: {'content-type': 'application/json'},
          );
        });
        final service = SolicitudEstablecimientoService(supabase: client);
        expect(
          await service.crear(
            establecimientoId: 'negocio',
            tipo: tipo,
            mensaje: '  Revisar la información publicada  ',
          ),
          'solicitud',
        );
        expect(requests, hasLength(1));
        final payload =
            jsonDecode(requests.single.body) as Map<String, dynamic>;
        expect(payload['tipo'], tipo);
        expect(payload['solicitante_id'], 'a');
        expect(payload['establecimiento_id'], 'negocio');
        expect(payload['mensaje'], 'Revisar la información publicada');
        if (tipo == 'correccion') {
          expect(payload['datos_propuestos'], {
            'descripcion_solicitud': 'Revisar la información publicada',
          });
          expect(
            (payload['datos_propuestos'] as Map).containsKey('cambios'),
            isFalse,
          );
        } else {
          expect(payload.containsKey('datos_propuestos'), isFalse);
        }
      },
    );
  }

  test(
    'decisiones manuales usan solo la RPC existente sin actualizar la ficha',
    () async {
      final requests = <http.Request>[];
      final client = await clientFor((r) async {
        requests.add(r);
        expect(r.method, 'POST');
        expect(r.url.path, '/rest/v1/rpc/responder_solicitud_establecimiento');
        return http.Response('', 204);
      });
      final service = SolicitudEstablecimientoService(supabase: client);
      await service.responder(
        solicitudId: 's1',
        estado: 'aprobada',
        motivoRespuesta: 'Revisión manual registrada',
      );
      await service.responder(
        solicitudId: 's2',
        estado: 'rechazada',
        motivoRespuesta: 'La información no se confirma',
      );
      expect(requests, hasLength(2));
      expect(jsonDecode(requests.first.body), {
        'p_solicitud_id': 's1',
        'p_estado': 'aprobada',
        'p_motivo_respuesta': 'Revisión manual registrada',
      });
      expect(jsonDecode(requests.last.body)['p_estado'], 'rechazada');
      await expectLater(
        service.responder(solicitudId: 's3', estado: 'rechazada'),
        throwsArgumentError,
      );
      expect(requests, hasLength(2));
    },
  );

  test('crear sin sesión no envía peticiones ni concede acceso', () async {
    final requests = <http.Request>[];
    final client = SupabaseClient(
      'https://example.test',
      'public-test',
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 500);
      }),
    );
    addTearDown(client.dispose);
    final service = SolicitudEstablecimientoService(supabase: client);
    await expectLater(
      service.crear(
        establecimientoId: 'negocio',
        tipo: 'acceso',
        mensaje: 'Necesito colaborar en este negocio',
      ),
      throwsStateError,
    );
    expect(requests, isEmpty);
  });

  test('la candidata no incluye contratos estructurados sin desplegar', () {
    final source = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => f.readAsStringSync())
        .join('\n');
    for (final contract in [
      'aplicar_correccion_establecimiento',
      'correcciones_aplicadas',
      'moderar_estado_establecimiento',
      'ProponerCorreccion',
      'RevisarCorreccionDialog',
    ]) {
      expect(source.contains(contract), isFalse, reason: contract);
    }
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: 0.1.7+10'),
    );
  });
}
