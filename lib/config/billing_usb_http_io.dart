import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'billing_usb_options.dart';

http.Client billingUsbClient(String caDerBase64) {
  final base64Der = base64Encode(base64Decode(caDerBase64));
  final lineas = RegExp(r'.{1,64}')
      .allMatches(base64Der)
      .map((linea) => linea[0]);
  final pem =
      '-----BEGIN CERTIFICATE-----\n${lineas.join('\n')}\n-----END CERTIFICATE-----\n';
  final context = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(utf8.encode(pem));
  return _BillingUsbClient(IOClient(HttpClient(context: context)));
}

class _BillingUsbClient extends http.BaseClient {
  _BillingUsbClient(this._transport);

  final http.Client _transport;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.origin != BillingUsbOptions.origin ||
        request.url.userInfo.isNotEmpty) {
      throw http.ClientException('Destino fuera del laboratorio USB.');
    }
    request.followRedirects = false;
    return _transport.send(request);
  }

  @override
  void close() => _transport.close();
}
