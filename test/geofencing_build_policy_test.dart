import 'package:cercly/features/notificaciones/services/production_geofencing_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const staging = bool.fromEnvironment('CERCLY_STAGING');
  const private = bool.fromEnvironment('CERCLY_PRIVATE_PROXIMITY');
  const expected = staging || private;

  test('Staging o candidato privado habilitan geofencing', () async {
    const channel = MethodChannel('test/build-geofencing-policy');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return <String, Object>{'available': true};
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    expect(ProductionGeofencingService.enabledBuild, expected);
    final service = ProductionGeofencingService(channel: channel);
    final status = await service.status();
    expect(status.isNotEmpty, expected);
    expect(calls.length, expected ? 1 : 0);
  });
}
