import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Activación de módulos con contratos desplegados, nunca una autorización de cuenta.
class Actualizacion103
    extends
        ValueNotifier<
          ({
            bool comercial,
            bool radar,
            bool geofencing,
            bool fcm,
            bool consultado,
          })
        > {
  Actualizacion103()
    : super((
        comercial: false,
        radar: false,
        geofencing: false,
        fcm: false,
        consultado: false,
      ));

  static const habilitada = bool.fromEnvironment('CERCLY_ANDROID_RELEASE_103');
  static const geofencingIncluido =
      habilitada && bool.fromEnvironment('CERCLY_103_GEOFENCING');
  static final actual = Actualizacion103();
  static const rpc = 'cercly_actualizacion_103';
  bool _consultando = false;

  Future<void> actualizar(SupabaseClient cliente) async {
    if (_consultando) return;
    _consultando = true;
    try {
      final respuesta = await cliente
          .rpc<Map<String, dynamic>>(rpc)
          .retry(enabled: false, requestTimeout: const Duration(seconds: 5));
      value = (
        comercial: respuesta['comercial'] == true,
        radar: respuesta['radar'] == true,
        geofencing: respuesta['geofencing'] == true,
        fcm: respuesta['fcm'] == true,
        consultado: true,
      );
    } on Exception {
      value = (
        comercial: false,
        radar: false,
        geofencing: false,
        fcm: false,
        consultado: false,
      );
    } finally {
      _consultando = false;
    }
  }
}

class Actualizacion103Scope extends InheritedNotifier<Actualizacion103> {
  const Actualizacion103Scope({
    required Actualizacion103 super.notifier,
    required super.child,
    super.key,
  });

  static bool comercialHabilitado(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<Actualizacion103Scope>()
          ?.notifier
          ?.value
          .comercial ??
      false;
}
