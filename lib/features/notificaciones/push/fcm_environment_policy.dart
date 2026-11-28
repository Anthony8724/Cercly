import '../../../config/supabase_options.dart';
import '../../../config/actualizacion_103.dart';

/// El FCM orgánico exige el perfil oficial y disponibilidad del servicio.
class FcmEnvironmentPolicy {
  const FcmEnvironmentPolicy({
    required this.staging,
    required this.optIn,
    required this.url,
    this.productionOptIn = false,
  }) : actualizacion103 = false;

  const FcmEnvironmentPolicy.build()
    : staging = const bool.fromEnvironment('CERCLY_STAGING'),
      optIn = const bool.fromEnvironment('CERCLY_FCM_STAGING_ENABLED'),
      productionOptIn = const bool.fromEnvironment(
        'CERCLY_FCM_PRODUCTION_ENABLED',
      ),
      url = SupabaseOptions.url,
      actualizacion103 = Actualizacion103.habilitada;

  static const stagingUrl = 'https://dlajxviqhkdcqnmczhvr.supabase.co';

  static const productionUrl = 'https://aimubazregckmjchnszf.supabase.co';

  final bool staging;
  final bool optIn;
  final bool productionOptIn;
  final String url;

  final bool actualizacion103;
  bool get enabled =>
      actualizacion103 &&
      url == productionUrl &&
      Actualizacion103.actual.value.fcm;
}
