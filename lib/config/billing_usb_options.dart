import 'package:flutter/foundation.dart';

import 'supabase_options.dart';

abstract final class BillingUsbOptions {
  static const enabled = bool.fromEnvironment('CERCLY_ANDROID_BILLING_USB_QA');
  static const origin = 'https://127.0.0.1:9443';
  static const redirect = 'com.cercly.cercly.billingusbqa://auth-callback/';
  static const certificate = String.fromEnvironment(
    'CERCLY_BILLING_USB_CA_DER_BASE64',
  );

  static bool get isValid =>
      enabled &&
      kDebugMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      SupabaseOptions.url == origin &&
      RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$')
          .hasMatch(SupabaseOptions.publishableKey) &&
      RegExp(r'^[A-Za-z0-9+/]{200,8192}={0,2}$').hasMatch(certificate) &&
      !const bool.fromEnvironment('CERCLY_ANDROID_BILLING_LICENSE_QA') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_BILLING_LICENSE_RELEASE') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_LOCAL_QA') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_BILLING_QA') &&
      !const bool.fromEnvironment('CERCLY_ANDROID_PROXIMITY_QA') &&
      !const bool.fromEnvironment('CERCLY_PRIVATE_PROXIMITY') &&
      !const bool.fromEnvironment('CERCLY_STAGING') &&
      !const bool.fromEnvironment('CERCLY_UI_EVALUATION') &&
      !const bool.fromEnvironment('CERCLY_DEMO_RELEASE') &&
      !const bool.fromEnvironment('CERCLY_OWNER_LOCAL_SIMULATION') &&
      !const bool.fromEnvironment('CERCLY_DIFUSION_PATROCINADA');
}
