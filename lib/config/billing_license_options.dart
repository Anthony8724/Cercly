import 'package:flutter/foundation.dart';

import 'supabase_options.dart';

class BillingLicenseOptions {
  const BillingLicenseOptions._();

  static const enabled = bool.fromEnvironment(
    'CERCLY_ANDROID_BILLING_LICENSE_QA',
  );
  static const redirect = 'com.cercly.cercly.billingqa://auth-callback/';

  static bool get isValid =>
      enabled &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      (const bool.fromEnvironment('CERCLY_ANDROID_BILLING_LICENSE_RELEASE')
          ? kReleaseMode
          : kDebugMode) &&
      !const bool.fromEnvironment('CERCLY_ANDROID_LOCAL_QA') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_BILLING_QA') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_PROXIMITY_QA') &&
      !const bool.fromEnvironment('CERCLY_PRIVATE_PROXIMITY') &&
      !const bool.fromEnvironment('CERCLY_UI_EVALUATION') &&
      !const bool.fromEnvironment('CERCLY_DEMO_RELEASE') &&
      !const bool.fromEnvironment('CERCLY_STAGING') &&
      !const bool.fromEnvironment('CERCLY_OWNER_LOCAL_SIMULATION') &&
      !const bool.fromEnvironment('CERCLY_DIFUSION_PATROCINADA') &&
      isDedicatedBackend(
        ref: const String.fromEnvironment(
          'CERCLY_ANDROID_BILLING_LICENSE_PROJECT_REF',
        ),
        url: SupabaseOptions.url,
        publicKey: SupabaseOptions.publishableKey,
      );

  static bool isDedicatedBackend({
    required String ref,
    required String url,
    required String publicKey,
  }) =>
      RegExp(r'^[a-z0-9]{20}$').hasMatch(ref) &&
      ref != 'aimubazregckmjchnszf' &&
      ref != 'dlajxviqhkdcqnmczhvr' &&
      url == 'https://$ref.supabase.co' &&
      RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(publicKey);
}
