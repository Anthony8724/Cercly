import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:cercly/features/difusion/difusion_panel.dart';
import 'package:cercly/features/difusion/difusion_service.dart';
import 'package:cercly/features/promociones/services/patrocinio_service.dart';

class _Api extends DifusionService {
  _Api(this.modo)
    : super(
        supabase: SupabaseClient(
          'http://127.0.0.1:54321',
          'sintetica',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  final String modo;
  CampanaDifusion? campana;
  DateTime? programada;
  bool? ampliada;
  String? cancelada;

  @override
  Future<({String modo, int cupos, List<CampanaDifusion> campanas})> panel(
    String negocio,
  ) async => (modo: modo, cupos: 1, campanas: [?campana]);

  @override
  Future<void> solicitar({
    required String negocio,
    required String asignacion,
    required String solicitud,
    required DateTime fecha,
    required String? etiqueta,
    required bool ampliada,
  }) async {
    expect(negocio, 'negocio');
    expect(asignacion, 'asignacion');
    expect(solicitud, isNotEmpty);
    expect(etiqueta, isNull);
    programada = fecha;
    this.ampliada = ampliada;
    campana = _campana();
  }

  @override
  Future<void> decidir(String id, String accion, String? motivo) async {
    expect(accion, 'cancelar');
    cancelada = id;
    campana = _campana(estado: 'cancelada');
  }
}

CampanaDifusion _campana({
  String estado = 'pendiente',
  int? aceptadas,
  int? abiertas,
}) => CampanaDifusion({
  'id': 'campana',
  'asignacion': 'asignacion',
  'titulo': 'Oferta local',
  'estado': estado,
  'modo': 'simulado',
  'aceptadas': aceptadas,
  'fallidas': aceptadas == null ? null : 0,
  'inciertas': aceptadas == null ? null : 0,
  'abiertas': abiertas,
  'programada_ec': '2026-11-26T11:00:00',
  'vence_ec': '2026-11-27T11:00:00',
});

Patrocinio _patrocinio(String plan) => Patrocinio.fromJson({
  'id': 'asignacion',
  'revision_id': 'revision',
  'estado': 'activa',
  'plan': plan,
  'titulo': 'Oferta local',
  'principal': plan == 'premium',
  'consumida': true,
});

Future<void> _abrir(
  WidgetTester tester,
  _Api api, {
  String plan = 'premium',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            DifusionPropietario(
              negocio: 'negocio',
              patrocinios: [_patrocinio(plan)],
              servicio: api,
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('modo apagado deja el beneficio sin acciones de envío', (
    tester,
  ) async {
    await _abrir(tester, _Api('apagado'));
    expect(
      find.text('La difusión patrocinada aún no está disponible.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Solicitar difusión de Oferta local'), findsNothing);
  });

  testWidgets(
    'Premium solicita revisión con alcance ampliado y permite cancelar',
    (tester) async {
      final api = _Api('simulado');
      await _abrir(tester, api);
      await tester.tap(find.byTooltip('Solicitar difusión de Oferta local'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alcance ampliado en la ciudad'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enviar a revisión'));
      await tester.pumpAndSettle();
      expect(api.ampliada, isTrue);
      expect(api.programada!.isUtc, isTrue);
      expect(find.text('Pendiente de revisión'), findsOneWidget);
      await tester.tap(find.text('Oferta local'));
      await tester.pumpAndSettle();
      expect(find.text('Sin resultados todavía'), findsOneWidget);
      await tester.tap(find.text('Cancelar difusión'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Cancelar difusión'));
      await tester.pumpAndSettle();
      expect(api.cancelada, 'campana');
      expect(find.text('Cancelada'), findsOneWidget);
    },
  );

  testWidgets('Impulso presenta solo segmentación base', (tester) async {
    await _abrir(tester, _Api('simulado'), plan: 'impulso');
    await tester.tap(find.byTooltip('Solicitar difusión de Oferta local'));
    await tester.pumpAndSettle();
    expect(find.text('Ofertas'), findsNothing);
    expect(find.text('Alcance ampliado en la ciudad'), findsNothing);
  });

  testWidgets('identifica de forma explícita las aceptaciones simuladas', (
    tester,
  ) async {
    final api = _Api('simulado')
      ..campana = _campana(estado: 'completada', aceptadas: 1, abiertas: 0);
    await _abrir(tester, api);
    await tester.tap(find.text('Oferta local'));
    await tester.pumpAndSettle();
    expect(find.text('Aceptadas por el simulador · 1'), findsOneWidget);
    expect(find.text('Aperturas registradas · 0'), findsOneWidget);
    expect(find.text('Sin resultados todavía'), findsNothing);
  });
}
