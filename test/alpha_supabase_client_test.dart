import 'package:cercly/config/alpha_supabase_client.dart';
import 'package:cercly/config/billing_functional_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uri alpha(String ruta) => Uri.parse('${BillingFunctionalOptions.origin}$ruta');

void main() {
  test('conserva los contratos ordinarios de Alpha y sus verbos', () async {
    final llamadas = <String>[];
    final cliente = AlphaSupabaseClient(
      MockClient((req) async {
        llamadas.add('${req.method} ${req.url.path}');
        expect(req.followRedirects, isFalse);
        return http.Response('[]', 200);
      }),
    );
    addTearDown(cliente.close);
    const operaciones = [
      ('POST', '/auth/v1/token?grant_type=password'),
      ('POST', '/auth/v1/token?grant_type=pkce'),
      ('POST', '/auth/v1/token?grant_type=refresh_token'),
      ('POST', '/auth/v1/signup'),
      ('POST', '/auth/v1/otp'),
      ('POST', '/auth/v1/verify'),
      ('POST', '/auth/v1/recover'),
      ('PUT', '/auth/v1/user'),
      ('POST', '/auth/v1/logout'),
      ('GET', '/rest/v1/usuarios?select=id,rol'),
      ('POST', '/rest/v1/rpc/mis_capacidades'),
      ('POST', '/rest/v1/rpc/recuperar_mi_perfil'),
      ('POST', '/rest/v1/rpc/admin_estadisticas_resumen'),
      ('POST', '/rest/v1/rpc/admin_estadisticas_registros'),
      ('POST', '/rest/v1/rpc/admin_usuarios_activos_detalle'),
      ('POST', '/rest/v1/rpc/buscar_establecimientos_cercanos'),
      ('PATCH', '/rest/v1/establecimientos'),
      ('POST', '/rest/v1/promociones'),
      ('POST', '/rest/v1/rpc/puede_gestionar_como_propietario'),
      ('POST', '/rest/v1/rpc/ugc_denunciar'),
      ('POST', '/rest/v1/rpc/ugc_contexto_denuncia'),
      ('POST', '/functions/v1/calcular-ruta'),
      ('POST', '/functions/v1/eliminar-cuenta'),
      ('POST', '/storage/v1/object/establecimientos-imagenes/foto.jpg'),
      ('POST', '/storage/v1/object/sign/promociones-imagenes/id/foto.jpg'),
      ('DELETE', '/storage/v1/object/promociones-imagenes'),
    ];
    for (final (metodo, ruta) in operaciones) {
      final respuesta = await cliente.send(http.Request(metodo, alpha(ruta)));
      expect(respuesta.statusCode, 200, reason: ruta);
    }
    expect(llamadas, hasLength(operaciones.length));
  });

  test(
    'descarta compras, migraciones nuevas y destinos ajenos antes de enviar',
    () async {
      final cliente = AlphaSupabaseClient(
        MockClient((_) async {
          fail('Se intentó enviar una petición fuera de Alpha.');
        }),
      );
      addTearDown(cliente.close);
      final bloqueadas = [
        ('POST', alpha('/functions/v1/play-billing/recibir')),
        ('POST', alpha('/rest/v1/rpc/monetizacion_play_preparar')),
        ('POST', alpha('/rest/v1/rpc/confirmar_pago_destacada')),
        ('POST', alpha('/rest/v1/rpc/patrocinio_catalogo')),
        ('POST', alpha('/rest/v1/rpc/proximidad_configurar_radar')),
        ('POST', alpha('/functions/v1/evaluar-promocion-push')),
        ('POST', alpha('/functions/v1/procesar-difusion-patrocinada')),
        ('POST', alpha('/rest/v1/rpc/retirar_mi_instalacion_fcm')),
        ('POST', alpha('/rest/v1/rpc/otra_operacion_no_revisada')),
        ('PATCH', alpha('/rest/v1/usuarios')),
        ('POST', alpha('/storage/v1/object/bucket-ajeno/documento')),
        ('POST', alpha('/storage/v1/object/promociones-imagenes/foo%2Fbar')),
        ('POST', alpha('/auth/v1//token')),
        ('POST', alpha('/auth/v1/admin')),
        ('POST', alpha('/auth/v1/token#extra')),
        ('POST', alpha('/auth/v1/token').replace(scheme: 'http')),
        ('POST', alpha('/auth/v1/token').replace(userInfo: 'local')),
        ('POST', alpha('/auth/v1/token').replace(port: 9443)),
        ('POST', Uri.parse('/auth/v1/token')),
        (
          'POST',
          Uri.parse('https://dlajxviqhkdcqnmczhvr.supabase.co/auth/v1/token'),
        ),
      ];
      for (final (metodo, url) in bloqueadas) {
        expect(
          () => cliente.send(http.Request(metodo, url)),
          throwsA(isA<http.ClientException>()),
          reason: url.toString(),
        );
      }
    },
  );
}
