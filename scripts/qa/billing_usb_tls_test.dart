import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:cercly/config/billing_usb_http_io.dart';

void main() {
  test(
    'El cliente QA valida CA y origen antes de enviar una petición',
    () async {
      final carpeta = Platform.environment['CERCLY_USB_LAB']!;
      final ca = File('$carpeta/ca.der').readAsBytesSync();
      final cliente = billingUsbClient(base64Encode(ca));
      addTearDown(cliente.close);
      final url = Uri.parse('https://127.0.0.1:9443/healthz');
      expect((await cliente.get(url)).body.trim(), 'cercly-billing-usb-qa');
      await expectLater(
        cliente.get(url.replace(host: 'localhost')),
        throwsA(isA<http.ClientException>()),
      );
      await expectLater(
        cliente.get(url.replace(scheme: 'http')),
        throwsA(isA<http.ClientException>()),
      );
      expect(
        () => billingUsbClient(base64Encode([1, 2, 3])),
        throwsA(isA<TlsException>()),
      );
    },
  );
}
