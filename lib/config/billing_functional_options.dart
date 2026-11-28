import 'package:flutter/foundation.dart';

import 'supabase_options.dart';

abstract final class BillingFunctionalOptions {
  static const enabled = bool.fromEnvironment(
    'CERCLY_ANDROID_BILLING_FUNCTIONAL',
  );
  static const origin = 'https://aimubazregckmjchnszf.supabase.co';

  static bool get isValid =>
      enabled &&
      kReleaseMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      SupabaseOptions.url == origin &&
      RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$')
          .hasMatch(SupabaseOptions.publishableKey);
}
