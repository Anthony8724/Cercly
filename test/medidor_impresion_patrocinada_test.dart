import 'package:cercly/features/promociones/widgets/medidor_impresion_patrocinada.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('respeta área recortada y exige un segundo continuo', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var vistas = 0;
    var reloj = Duration.zero;
    Future<void> pasar(int muestras) async {
      for (var i = 0; i < muestras; i++) {
        reloj += const Duration(milliseconds: 125);
        await tester.pump(const Duration(milliseconds: 125));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100,
            height: 120,
            child: SingleChildScrollView(
              controller: scroll,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const SizedBox(width: 150),
                  MedidorImpresionPatrocinada(
                    activo: true,
                    alVer: () => vistas++,
                    reloj: () => reloj,
                    child: const SizedBox(width: 200, height: 100),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    scroll.jumpTo(120);
    await pasar(12);
    expect(vistas, 0, reason: 'solo 35 % de la tarjeta está dentro del clip');
    scroll.jumpTo(150);
    await pasar(5);
    scroll.jumpTo(120);
    await pasar(2);
    scroll.jumpTo(150);
    await pasar(8);
    expect(vistas, 0, reason: 'salir del área visible reinicia el segundo');
    await pasar(1);
    expect(vistas, 1);
    await pasar(16);
    expect(vistas, 1, reason: 'reconstrucciones y más tiempo no duplican');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('una ruta sobre el carrusel detiene y reinicia la medición', (
    tester,
  ) async {
    var vistas = 0;
    final origen = tester.binding.clock.now();
    final nav = GlobalKey<NavigatorState>();
    Future<void> pasar(int muestras) async {
      for (var i = 0; i < muestras; i++) {
        await tester.pump(const Duration(milliseconds: 125));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: Scaffold(
          body: MedidorImpresionPatrocinada(
            activo: true,
            alVer: () => vistas++,
            reloj: () => tester.binding.clock.now().difference(origen),
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      ),
    );
    await pasar(6);
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Otra experiencia')),
      ),
    );
    await pasar(12);
    expect(vistas, 0);
    nav.currentState!.pop();
    await pasar(6);
    expect(
      vistas,
      0,
      reason: 'la transición al regresar no completa una ventana anterior',
    );
    await pasar(8);
    expect(vistas, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
