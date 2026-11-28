import 'package:cercly/billing_recognition.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'reconocimiento muestra un aviso sin acceso al catálogo ni pagos',
    (tester) async {
      await tester.pumpWidget(const BillingRecognitionApp());

      expect(
        find.text(
          'Las compras están deshabilitadas en esta versión de Cercly.',
        ),
        findsOneWidget,
      );
      expect(find.bySubtype<ButtonStyleButton>(), findsNothing);
      expect(find.byType(TextField), findsNothing);
    },
  );
}
