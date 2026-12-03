import 'dart:async';

import 'package:cercly/features/explorar/widgets/promociones_explorar.dart';
import 'package:cercly/features/promociones/models/promocion_destacada_model.dart';
import 'package:cercly/features/promociones/models/promocion_model.dart';
import 'package:cercly/features/promociones/screens/promociones_screen.dart';
import 'package:cercly/features/promociones/services/patrocinio_service.dart';
import 'package:cercly/features/promociones/widgets/patrocinios_admin.dart';
import 'package:cercly/features/promociones/widgets/patrocinios_propietario.dart';
import 'package:cercly/features/propietario/models/panel_propietario.dart';
import 'package:cercly/features/ugc/ugc_service.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Patrocinio _campana(String estado) => Patrocinio.fromJson({
  'id': 'campana',
  'revision_id': 'version',
  'estado': estado,
  'plan': 'premium',
  'titulo': 'Oferta comercial',
  'negocio': 'Negocio sintético',
  'descripcion': 'Condiciones de la oferta',
  'vence_ec': '2026-12-02T08:00:00',
  'consumida': estado == 'activa',
});

class _Patrocinios implements PatrocinioRepository {
  final solicitudes = <(String, String, String)>[];
  final decisiones = <(String, String, String, String)>[];
  String? estado;

  @override
  Future<Map<String, String>> elegibilidad(String negocio) async => {
    'organica': estado ?? 'elegible',
  };

  @override
  Future<List<Patrocinio>> historial(String negocio) async => [
    if (estado != null) _campana(estado!),
  ];

  @override
  Future<void> reservar(
    String negocio,
    String promocion,
    String solicitud,
  ) async {
    solicitudes.add((negocio, promocion, solicitud));
    estado = 'pendiente';
  }

  @override
  Future<void> actuar(
    String negocio,
    Patrocinio campana,
    String accion,
  ) async {}

  @override
  Future<List<Patrocinio>> revision({
    required bool pendientes,
    required int desde,
  }) async => [if (estado == 'pendiente') _campana(estado!)];

  @override
  Future<void> decidir(Patrocinio campana, String accion, String motivo) async {
    decisiones.add((campana.id, campana.revisionId, accion, motivo));
    estado = 'activa';
  }
}

final _ahora = DateTime.now();

PromocionDestacadaModel _oferta(
  String id,
  double distancia, {
  bool comercial = false,
}) => PromocionDestacadaModel(
  id: id,
  establecimientoId: 'negocio-$id',
  establecimientoNombre: 'Negocio $id',
  categoriaNombre: 'Tiendas',
  titulo: id,
  descripcion: 'Condiciones',
  fechaInicio: _ahora.subtract(const Duration(days: 1)),
  fechaFin: _ahora.add(const Duration(days: 1)),
  radioAlertaMetros: 100,
  latitud: 0,
  longitud: 0,
  distanciaMetros: distancia,
  asignacionId: comercial ? 'campana' : null,
  vencePatrocinio: comercial ? _ahora.add(const Duration(hours: 1)) : null,
);

Widget _app(Widget child) => MaterialApp(
  theme: skyTheme(
    SkyPalette.forEnvironment(SkyEnvironment.dia)
        .copyWith(decorationsEnabled: false),
  ),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('propietario reserva su oferta y sigue pendiente sin publicar', (
    tester,
  ) async {
    final servicio = _Patrocinios();
    final oferta = PromocionModel(
      id: 'organica',
      establecimientoId: 'negocio',
      titulo: 'Oferta orgánica',
      descripcion: '',
      fechaInicio: _ahora.subtract(const Duration(hours: 1)),
      fechaFin: _ahora.add(const Duration(hours: 1)),
      radioAlertaMetros: 100,
      activa: true,
    );
    var cambios = 0;
    await tester.pumpWidget(
      _app(
        PatrociniosPropietario(
          negocioId: 'negocio',
          derecho: DerechoComercial.fromJson({
            'plan': 'impulso',
            'disponibles': 1,
            'cupos': 1,
            'publicadas_vigentes': 0,
            'estadisticas': 'basicas',
          }),
          promociones: Future.value([oferta]),
          servicio: servicio,
          verificarNormas: (_) async => true,
          alCambiar: () => cambios++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Solicitar patrocinio de Oferta orgánica'));
    await tester.pumpAndSettle();
    expect(servicio.solicitudes.single.$1, 'negocio');
    expect(servicio.solicitudes.single.$2, 'organica');
    expect(servicio.solicitudes.single.$3.length, 36);
    expect(cambios, 1);
    expect(find.text('Pendiente de revisión'), findsOneWidget);
    expect(find.text('Aprobada y activa'), findsNothing);
  });

  testWidgets(
    'moderador aprueba solamente la versión mostrada y registra motivo',
    (tester) async {
      final servicio = _Patrocinios()..estado = 'pendiente';
      await tester.pumpWidget(
        _app(ListView(children: [PatrociniosAdmin(servicio: servicio)])),
      );
      await tester.tap(find.text('Moderación de patrocinios'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Oferta comercial'));
      await tester.pumpAndSettle();
      expect(find.text('Condiciones de la oferta'), findsOneWidget);
      await tester.tap(find.text('Aprobar'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Contenido revisado de prueba',
      );
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(servicio.decisiones.single, (
        'campana',
        'version',
        'aprobar',
        'Contenido revisado de prueba',
      ));
      expect(find.text('No hay patrocinios en esta página.'), findsOneWidget);
    },
  );

  testWidgets(
    'Promociones separa patrocinados y conserva el orden orgánico y UGC',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 1250);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var disponible = true;
      var validaciones = 0;
      await tester.pumpWidget(
        _app(
          PromocionesScreen(
            patrocinioRemoto: true,
            cargarPatrocinios: () async =>
                disponible ? [_oferta('Pagada', 400, comercial: true)] : [],
            validarPatrocinio: (_) async {
              validaciones++;
              disponible = false;
              return false;
            },
            cargarPromociones: () async => [
              _oferta('Lejana', 3000),
              _oferta('Cercana', 200),
            ],
            latitudUsuario: 0,
            longitudUsuario: 0,
            radioMaximoMetros: 5000,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Promociones patrocinadas'), findsOneWidget);
      expect(find.text('Patrocinado'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Cercana')).dy,
        lessThan(tester.getTopLeft(find.text('Lejana')).dy),
      );
      await tester.tap(find.byKey(const Key('promocion-Pagada')));
      await tester.pumpAndSettle();
      expect(validaciones, 1);
      expect(find.text('Patrocinado'), findsNothing);
      expect(find.text('Cercana'), findsOneWidget);
      UgcService.cambios.value++;
      await tester.pumpAndSettle();
      expect(find.text('Pagada'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'una respuesta anterior a un retiro UGC no repuebla el carrusel',
    (tester) async {
      final respuestaAnterior = Completer<List<PromocionDestacadaModel>>();
      var lecturas = 0;
      await tester.pumpWidget(
        _app(
          PromocionesExplorar(
            establecimientos: const [],
            onEstablecimiento: (_) {},
            cargarPromociones: () async =>
                ++lecturas == 1 ? respuestaAnterior.future : [],
            validarPatrocinio: (_) async => false,
          ),
        ),
      );
      await tester.pump();
      UgcService.cambios.value++;
      await tester.pumpAndSettle();
      respuestaAnterior.complete([_oferta('Retirada', 100, comercial: true)]);
      await tester.pumpAndSettle();
      expect(lecturas, 2);
      expect(find.text('Retirada'), findsNothing);
      expect(find.text('Patrocinado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
