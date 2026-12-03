import 'package:cercly/config/actualizacion_103.dart';
import 'package:cercly/config/alpha_supabase_client.dart';
import 'package:cercly/config/billing_functional_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'operación ordinaria independiente y módulos limitados por el backend',
    () async {
      final capacidades = Actualizacion103();
      var disponible = false;
      final transporte = AlphaSupabaseClient(
        MockClient((r) async {
          if (r.url.path.endsWith('/${Actualizacion103.rpc}')) {
            return http.Response(
              disponible
                  ? '{"comercial":true,"radar":true,"fcm":true}'
                  : '{"code":"PGRST202"}',
              disponible ? 200 : 404,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200, request: r);
        }),
        capacidades,
      );
      final cliente = SupabaseClient(
        BillingFunctionalOptions.origin,
        'sb_publishable_sintetica',
        httpClient: transporte,
      );
      addTearDown(() async {
        await cliente.dispose();
        capacidades.dispose();
      });
      Future<http.StreamedResponse> enviar(
        String ruta, [
        String metodo = 'POST',
      ]) => transporte.send(
        http.Request(
          metodo,
          Uri.parse('${BillingFunctionalOptions.origin}$ruta'),
        ),
      );
      Future<void> bloquear(String ruta) async =>
          expect(() => enviar(ruta), throwsA(isA<http.ClientException>()));

      await capacidades.actualizar(cliente);
      expect(capacidades.value.consultado, isFalse);
      expect(
        (await enviar('/rest/v1/establecimientos', 'GET')).statusCode,
        200,
      );
      await bloquear('/rest/v1/rpc/monetizacion_planes');
      await bloquear('/functions/v1/evaluar-promocion-push');

      disponible = true;
      await capacidades.actualizar(cliente);
      expect(capacidades.value.comercial, isTrue);
      expect(capacidades.value.radar, isTrue);
      expect(capacidades.value.geofencing, isFalse);
      expect(
        (await enviar('/rest/v1/rpc/monetizacion_planes')).statusCode,
        200,
      );
      expect(
        (await enviar('/rest/v1/rpc/proximidad_reservar_radar')).statusCode,
        200,
      );
      expect(
        (await enviar('/functions/v1/evaluar-promocion-push')).statusCode,
        200,
      );
      await bloquear('/functions/v1/play-billing/recibir');
      await bloquear('/rest/v1/rpc/monetizacion_crear_intencion');
      await bloquear('/functions/v1/procesar-difusion-patrocinada');
      await bloquear('/rest/v1/rpc/difusion_registrar_instalacion');

      disponible = false;
      await capacidades.actualizar(cliente);
      await bloquear('/rest/v1/rpc/patrocinio_catalogo');
      expect(
        (await enviar('/rest/v1/rpc/retirar_mi_instalacion_fcm')).statusCode,
        200,
      );
    },
    skip: !Actualizacion103.habilitada,
  );
}
