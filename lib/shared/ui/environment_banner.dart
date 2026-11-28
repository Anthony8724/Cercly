import 'package:flutter/material.dart';

import '../../config/actualizacion_103.dart';
import '../../config/billing_functional_options.dart';
import '../../config/billing_license_options.dart';
import '../../config/billing_usb_options.dart';

class EnvironmentBanner extends StatelessWidget {
  const EnvironmentBanner({super.key, required this.child, this.staging});

  final Widget child;
  final bool? staging;

  @override
  Widget build(BuildContext context) {
    if (Actualizacion103.habilitada) return child;
    final showStaging = staging ?? const bool.fromEnvironment('CERCLY_STAGING');
    if (!showStaging &&
        !BillingFunctionalOptions.enabled &&
        !BillingLicenseOptions.enabled &&
        !BillingUsbOptions.enabled) {
      return child;
    }
    return Banner(
      message: BillingFunctionalOptions.enabled
          ? 'PRUEBA INTERNA'
          : BillingUsbOptions.enabled
          ? 'BILLING USB QA'
          : BillingLicenseOptions.enabled
          ? 'LICENCIA QA'
          : 'STAGING',
      location: BannerLocation.topEnd,
      color: const Color(0xffa83a18),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w800,
      ),
      child: child,
    );
  }
}
