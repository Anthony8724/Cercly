import 'package:flutter/material.dart';

void main() => runApp(const BillingRecognitionApp());

class BillingRecognitionApp extends StatelessWidget {
  const BillingRecognitionApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
    title: 'Cercly · Catálogo',
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Las compras están deshabilitadas en esta versión de Cercly.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    ),
  );
}
