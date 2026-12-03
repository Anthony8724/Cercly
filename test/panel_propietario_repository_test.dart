import 'dart:convert';

import 'package:cercly/features/propietario/services/panel_propietario_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(http.Request request, Object data, {int status = 200}) =>
    http.Response(
      jsonEncode(data),
      status,
      request: request,
      headers: {'content-type': 'application/json'},
    );

Future<SupabaseClient> _cliente(
  MockClient transport, {
  String host = 'localhost',
  String identidad = 'owner',
}) async {
  final client = SupabaseClient(
    'http://$host:54321',
    'publishable-para-test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: transport,
  );
  addTearDown(client.dispose);
  final expiracion =
      DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
      1000;
  final payload = base64Url.encode(
    utf8.encode(jsonEncode({'exp': expiracion})),
  );
  await client.auth.recoverSession(
    jsonEncode({
      'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.test',
      'token_type': 'bearer',
      'user': {
        'id': identidad,
        'aud': 'authenticated',
        'created_at': '2026-11-25T00:00:00Z',
      },
    }),
  );
  return client;
}

void main() {
  test('adapter interpreta catálogo, derecho, período, cupos y estado del simulador', () async {
    final llamadas = <String>[];
    final client = await _cliente(
      MockClient((request) async {
        final rpc = request.url.pathSegments.last;
        llamadas.add(rpc);
        expect(request.headers['authorization'], startsWith('Bearer '));
        final params = jsonDecode(request.body);
        return switch (rpc) {
          'monetizacion_planes' => _json(request, [
            {
              'codigo': 'impulso',
              'version': 1,
              'nombre': 'Impulso',
              'importe_centavos': 400,
              'moneda': 'USD',
              'dias': 8,
              'cupos': 1,
              'carrusel': 'rotacion',
              'estadisticas': 'basicas',
              'permite_principal': false,
              'difusion_interna_prevista': true,
            },
          ]),
          'monetizacion_play_productos' => _json(request, [
            {
              'plan': 'impulso',
              'version': 1,
              'producto': 'cercly_impulso_8d',
              'compra_habilitada': false,
            },
          ]),
          'monetizacion_panel_resumen' => () {
            expect(params, {'p_establecimiento': 'cafe'});
            return _json(request, {
              'derecho_activo': {
                'plan': 'impulso',
                'inicia_ec': '2026-11-25T17:00:00',
                'vence_ec': '2026-12-03T17:00:00',
                'disponibles': 0,
                'cupos': 1,
                'publicadas_vigentes': 1,
                'estadisticas': 'basicas',
              },
              'ultimo_periodo': {'plan': 'impulso', 'estado': 'activo'},
              'campanas': [
                {
                  'promocion_id': 'a',
                  'principal': false,
                  'carrusel': 'rotacion',
                },
              ],
              'historial_propio': [
                {
                  'id': 'i',
                  'plan': 'impulso',
                  'estado': 'pendiente',
                  'compras': [],
                },
              ],
            });
          }(),
          'monetizacion_play_estado' => () {
            expect(params, {'p_intencion': 'i'});
            return _json(request, {
              'intencion_id': 'i',
              'establecimiento_id': 'cafe',
              'estado': 'pendiente',
              'compras': [],
              'verificaciones': [],
            });
          }(),
          _ => throw StateError('RPC inesperada'),
        };
      }),
    );
    final repo = SupabasePanelPropietarioRepository(
      usuarioId: 'owner',
      client: client,
    );
    expect((await repo.planes()).single.referencia, 'USD 4');
    expect((await repo.productos()).single.producto, 'cercly_impulso_8d');
    final resumen = await repo.resumen('cafe');
    expect(resumen.derecho?.disponibles, 0);
    expect(resumen.derecho?.vencimiento, '2026-12-03T17:00:00');
    expect(resumen.ultimoPeriodo?.estado, 'activo');
    expect(resumen.campanas.single.promocionId, 'a');
    final compra = await repo.estadoCompra(resumen.compras.single, 'cafe');
    expect(compra.intencionPendiente, isTrue);
    expect(llamadas, [
      'monetizacion_planes',
      'monetizacion_play_productos',
      'monetizacion_panel_resumen',
      'monetizacion_play_estado',
    ]);
    await expectLater(
      repo.estadoCompra(resumen.compras.single, 'otro-negocio'),
      throwsA(FalloPanel.permiso),
    );
  });

  test(
    'adapter conserva contratos históricos y enmascara fallos de autorización',
    () async {
      final client = await _cliente(
        MockClient((request) async {
          final rpc = request.url.pathSegments.last;
          final params = jsonDecode(request.body);
          if (params['p_establecimiento'] == 'ajeno') {
            return _json(request, {
              'code': '42501',
              'message': 'identificador privado',
            }, status: 403);
          }
          if (rpc == 'monetizacion_panel_resumen') {
            return _json(request, {
              'code': 'PGRST202',
              'message': 'función ausente',
            }, status: 404);
          }
          expect(rpc, 'monetizacion_resumen');
          return _json(request, {
            'derecho_activo': null,
            'historial_propio': [],
          });
        }),
      );
      final repo = SupabasePanelPropietarioRepository(
        usuarioId: 'owner',
        client: client,
      );
      expect((await repo.resumen('cafe')).derecho, isNull);
      await expectLater(repo.resumen('ajeno'), throwsA(FalloPanel.permiso));
      final otro = SupabasePanelPropietarioRepository(
        usuarioId: 'otro',
        client: client,
      );
      await expectLater(otro.resumen('cafe'), throwsA(FalloPanel.sesion));
    },
  );

  test('adapter jamás prepara contra una URL ajena al loopback', () async {
    final client = await _cliente(
      MockClient((_) async => throw StateError('No se debe enviar tráfico')),
      host: 'backend-remoto.test',
    );
    final repo = SupabasePanelPropietarioRepository(
      usuarioId: 'owner',
      client: client,
    );
    expect(repo.permiteSimulacion, isFalse);
    await expectLater(
      repo.prepararPrueba('cafe', 'impulso', 'k'),
      throwsA(FalloPanel.noDisponible),
    );
  });

  test('adapter transmite una intención idempotente solo con evaluación local explícita', () async {
    var llamadas = 0;
    final client = await _cliente(
      MockClient((request) async {
        llamadas++;
        expect(request.url.pathSegments.last, 'monetizacion_play_preparar');
        expect(jsonDecode(request.body), {
          'p_establecimiento': 'cafe',
          'p_plan': 'impulso',
          'p_solicitud': 'clave-unica',
        });
        return _json(request, {'intencion_id': 'i', 'estado': 'pendiente'});
      }),
    );
    final repo = SupabasePanelPropietarioRepository(
      usuarioId: 'owner',
      client: client,
    );
    if (const bool.fromEnvironment('CERCLY_OWNER_LOCAL_SIMULATION')) {
      await repo.prepararPrueba('cafe', 'impulso', 'clave-unica');
      expect(llamadas, 1);
    } else {
      await expectLater(
        repo.prepararPrueba('cafe', 'impulso', 'clave-unica'),
        throwsA(FalloPanel.noDisponible),
      );
      expect(llamadas, 0);
    }
  });
}
