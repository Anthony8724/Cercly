import 'package:cercly/features/calificaciones/calificaciones_disponibilidad.dart';
import 'package:cercly/features/calificaciones/controllers/calificaciones_gestion_controllers.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/screens/calificaciones_admin_screen.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/calificaciones/widgets/estadisticas_calificaciones_card.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _negocio = 'aa000000-0000-0000-0000-000000000001';

const _estadisticasRpc = {
  'total': 28,
  'promedio': 4.64,
  'distribucion': {'1': 0, '2': 1, '3': 2, '4': 3, '5': 22},
  'ultimos_30_dias': 5,
  'actualizado_en': '2026-12-03T10:00:00Z',
};

/// Repositorio en memoria: la moderación solo cambia `excluida`.
class _RepoGestion implements CalificacionesGestionRepository {
  _RepoGestion({this.estadisticasRpc = _estadisticasRpc});

  Map<String, Object?> estadisticasRpc;
  Object? error;
  Object? errorModerar;
  final moderaciones = <(String, bool, String)>[];
  List<CalificacionAdmin> filas = [
    CalificacionAdmin(
      id: 'c1',
      estrellas: 1,
      excluida: false,
      cuentaReciente: true,
      altasAutor24h: 9,
      creadoEn: DateTime(2026, 12, 3, 9, 5),
      actualizadoEn: DateTime(2026, 12, 3, 9, 5),
    ),
    CalificacionAdmin(
      id: 'c2',
      estrellas: 5,
      excluida: true,
      cuentaReciente: false,
      altasAutor24h: 1,
      creadoEn: DateTime(2026, 11, 20, 18, 30),
      actualizadoEn: DateTime(2026, 11, 21, 8),
    ),
  ];

  @override
  Future<EstadisticasCalificacion> estadisticas(String id) async {
    if (error case final e?) throw CalificacionService.traducirErrorGestion(e);
    return EstadisticasCalificacion.desdeRpc(estadisticasRpc);
  }

  @override
  Future<List<CalificacionAdmin>> listarAdmin(
    String id, {
    int limite = 50,
    int desplazamiento = 0,
  }) async {
    if (error case final e?) throw CalificacionService.traducirErrorGestion(e);
    return List.of(filas);
  }

  @override
  Future<void> moderar(
    String id, {
    required bool excluir,
    required String motivo,
  }) async {
    if (errorModerar case final e?) {
      throw CalificacionService.traducirErrorGestion(e);
    }
    moderaciones.add((id, excluir, motivo));
    filas = [
      for (final f in filas)
        f.id == id
            ? CalificacionAdmin(
                id: f.id,
                estrellas: f.estrellas,
                excluida: excluir,
                cuentaReciente: f.cuentaReciente,
                altasAutor24h: f.altasAutor24h,
                creadoEn: f.creadoEn,
                actualizadoEn: f.actualizadoEn,
              )
            : f,
    ];
  }
}

Widget _app(Widget hijo, {SkyEnvironment entorno = SkyEnvironment.dia}) =>
    MaterialApp(
      theme: skyTheme(SkyPalette.forEnvironment(entorno)),
      home: hijo,
    );

void main() {
  setUp(CalificacionesDisponibilidad.instancia.restablecer);
  tearDown(CalificacionesDisponibilidad.instancia.restablecer);

  group('servicio de gestión', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    late Object? respuesta;

    CalificacionService servicio({Object? error}) => CalificacionService(
      ejecutarRpc: (funcion, parametros) async {
        llamadas.add((funcion, parametros));
        if (error != null) throw error;
        return respuesta;
      },
    );

    setUp(() {
      llamadas = [];
      respuesta = null;
    });

    test('estadísticas: RPC del propietario y distribución real', () async {
      respuesta = _estadisticasRpc;
      final e = await servicio().estadisticas(' $_negocio ');
      expect(llamadas.single.$1, 'estadisticas_calificaciones_establecimiento');
      expect(llamadas.single.$2, {'p_establecimiento_id': _negocio});
      expect(e.total, 28);
      expect(e.texto, '★ 4,6 · 28 calificaciones');
      expect(e.distribucion, {1: 0, 2: 1, 3: 2, 4: 3, 5: 22});
      expect(e.ultimos30Dias, 5);
    });

    test('total 0 es «Sin calificaciones», nunca cero estrellas', () {
      final e = EstadisticasCalificacion.desdeRpc({
        'total': 0,
        'promedio': null,
        'distribucion': {'1': 0, '2': 0, '3': 0, '4': 0, '5': 0},
        'ultimos_30_dias': 0,
      });
      expect(e.sinCalificaciones, isTrue);
      expect(e.texto, 'Sin calificaciones');
    });

    test('listado administrativo sin identidades', () async {
      respuesta = [
        {
          'id': 'c1',
          'estrellas': 2,
          'excluida': false,
          'creado_en': '2026-12-03T10:00:00Z',
          'actualizado_en': '2026-12-03T10:00:00Z',
          'cuenta_reciente': true,
          'altas_autor_24h': 7,
        },
        {'id': 'malo', 'estrellas': 9},
      ];
      final filas = await servicio().listarAdmin(_negocio);
      expect(llamadas.single.$1, 'admin_calificaciones_establecimiento');
      expect(llamadas.single.$2, {
        'p_establecimiento_id': _negocio,
        'p_limite': 50,
        'p_desplazamiento': 0,
      });
      expect(filas.single.estrellas, 2);
      expect(filas.single.cuentaReciente, isTrue);
      expect(filas.single.altasAutor24h, 7);
    });

    test('moderar envía acción y motivo; nunca estrellas', () async {
      await servicio().moderar(
        'c1',
        excluir: true,
        motivo: '  Votos automatizados  ',
      );
      await servicio().moderar(
        'c1',
        excluir: false,
        motivo: 'Revisión favorable',
      );
      expect(llamadas.map((l) => l.$1).toSet(), {'admin_moderar_calificacion'});
      expect(llamadas.first.$2, {
        'p_calificacion_id': 'c1',
        'p_accion': 'excluir',
        'p_motivo': 'Votos automatizados',
      });
      expect(llamadas.last.$2['p_accion'], 'restaurar');
      expect(llamadas.expand((l) => l.$2.keys), isNot(contains('p_estrellas')));
    });

    test('motivo de menos de 10 caracteres no llega al servidor', () async {
      await expectLater(
        servicio().moderar('c1', excluir: true, motivo: 'corto'),
        throwsA(
          isA<CalificacionException>().having(
            (e) => e.mensaje,
            'mensaje',
            CalificacionService.mensajeMotivo,
          ),
        ),
      );
      expect(llamadas, isEmpty);
    });

    test('sesión no reciente se distingue de falta de permiso', () async {
      await expectLater(
        servicio(
          error: const PostgrestException(
            message: 'Administrador con sesión reciente requerido',
            code: '42501',
          ),
        ).moderar('c1', excluir: true, motivo: 'Motivo suficiente'),
        throwsA(
          isA<CalificacionException>()
              .having((e) => e.requiereSesionReciente, 'reciente', isTrue)
              .having(
                (e) => e.mensaje,
                'mensaje',
                CalificacionService.mensajeSesionReciente,
              ),
        ),
      );
      await expectLater(
        servicio(
          error: const PostgrestException(
            message: 'Acción reservada a administración.',
            code: '42501',
          ),
        ).listarAdmin(_negocio),
        throwsA(
          isA<CalificacionException>().having(
            (e) => e.mensaje,
            'mensaje',
            CalificacionService.mensajeSinPermiso,
          ),
        ),
      );
    });

    test('sin la RPC marca falta en el backend', () async {
      await expectLater(
        servicio(
          error: const PostgrestException(message: 'x', code: 'PGRST202'),
        ).estadisticas(_negocio),
        throwsA(
          isA<CalificacionException>().having(
            (e) => e.faltaEnBackend,
            'falta',
            isTrue,
          ),
        ),
      );
    });
  });

  group('controladores', () {
    test(
      'estadísticas sin la RPC ocultan las calificaciones en la sesión',
      () async {
        final repo = _RepoGestion()
          ..error = const PostgrestException(message: 'x', code: '42883');
        final c = EstadisticasCalificacionesController(
          establecimientoId: _negocio,
          repositorio: repo,
        );
        addTearDown(c.dispose);
        await c.cargar();
        expect(c.error, isNull);
        expect(CalificacionesDisponibilidad.instancia.disponible, isFalse);
      },
    );

    test('moderar alterna excluida y recarga; el error se devuelve', () async {
      final repo = _RepoGestion();
      final c = CalificacionesAdminController(
        establecimientoId: _negocio,
        repositorio: repo,
      );
      addTearDown(c.dispose);
      await c.cargar();
      expect(
        await c.moderar(c.calificaciones.first, motivo: 'Votos automatizados'),
        isNull,
      );
      expect(repo.moderaciones.single, ('c1', true, 'Votos automatizados'));
      expect(c.calificaciones.first.excluida, isTrue);
      expect(
        c.calificaciones.first.estrellas,
        1,
        reason: 'las estrellas no cambian',
      );
      repo.errorModerar = const PostgrestException(
        message: 'Administrador con sesión reciente requerido',
        code: '42501',
      );
      final error = await c.moderar(
        c.calificaciones.last,
        motivo: 'Revisión favorable',
      );
      expect(error?.requiereSesionReciente, isTrue);
      expect(c.moderando, isFalse);
    });
  });

  group('tarjeta del propietario', () {
    testWidgets('promedio, total, distribución y últimos 30 días', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              child: EstadisticasCalificacionesCard(
                establecimientoId: _negocio,
                repositorio: _RepoGestion(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('★ 4,6 · 28 calificaciones'), findsOneWidget);
      for (var e = 1; e <= 5; e++) {
        expect(find.byKey(Key('distribucion-$e')), findsOneWidget);
      }
      expect(find.bySemanticsLabel('5 estrellas: 22'), findsOneWidget);
      expect(find.text('Últimos 30 días: 5'), findsOneWidget);
      // Sin acciones que alteren calificaciones ni identidades.
      expect(find.byType(ButtonStyleButton), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('total 0: «Sin calificaciones»', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: EstadisticasCalificacionesCard(
              establecimientoId: _negocio,
              repositorio: _RepoGestion(
                estadisticasRpc: {
                  'total': 0,
                  'distribucion': <String, int>{},
                  'ultimos_30_dias': 0,
                },
              ),
            ),
          ),
          entorno: SkyEnvironment.noche,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('estadisticas-sin-calificaciones')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('distribucion-5')), findsNothing);
    });

    testWidgets('sin la RPC la tarjeta no aparece', (tester) async {
      final repo = _RepoGestion()
        ..error = const PostgrestException(message: 'x', code: 'PGRST202');
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: EstadisticasCalificacionesCard(
              establecimientoId: _negocio,
              repositorio: repo,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('estadisticas-calificaciones')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('un error de red ofrece reintentar', (tester) async {
      final repo = _RepoGestion()
        ..error = const PostgrestException(message: 'x', code: 'XX000');
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: EstadisticasCalificacionesCard(
              establecimientoId: _negocio,
              repositorio: repo,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('error-estadisticas-calificaciones')),
        findsOneWidget,
      );
      repo.error = null;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('★ 4,6 · 28 calificaciones'), findsOneWidget);
    });
  });

  group('pantalla de administración', () {
    Future<_RepoGestion> abrir(
      WidgetTester tester, [
      _RepoGestion? repo,
    ]) async {
      final r = repo ?? _RepoGestion();
      await tester.pumpWidget(
        _app(
          CalificacionesAdminScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: r,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return r;
    }

    testWidgets('listado con estrellas, fechas y señales, sin identidades', (
      tester,
    ) async {
      await abrir(tester);
      expect(find.text('★☆☆☆☆'), findsOneWidget);
      expect(find.text('Creada: 03/12/2026 09:05'), findsOneWidget);
      expect(find.text('Editada: 21/11/2026 08:00'), findsOneWidget);
      expect(find.byKey(const Key('cuenta-reciente-c1')), findsOneWidget);
      expect(find.text('Altas del autor en 24 h: 9'), findsOneWidget);
      expect(find.byKey(const Key('excluida-c2')), findsOneWidget);
      expect(find.textContaining('@'), findsNothing);
      expect(
        find.textContaining(RegExp('cambiar estrellas', caseSensitive: false)),
        findsNothing,
      );
    });

    testWidgets('excluir exige motivo de 10 a 500 caracteres', (tester) async {
      final repo = await abrir(tester);
      await tester.tap(find.byKey(const Key('moderar-c1')));
      await tester.pumpAndSettle();
      expect(find.text('Excluir calificación'), findsOneWidget);
      expect(find.textContaining('Sus estrellas no cambian'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('motivo-moderacion')),
        'corto',
      );
      await tester.tap(
        find.byKey(const Key('confirmar-moderacion-calificacion')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error-moderacion')), findsOneWidget);
      expect(repo.moderaciones, isEmpty);
      await tester.enterText(
        find.byKey(const Key('motivo-moderacion')),
        'Votos automatizados detectados',
      );
      await tester.tap(
        find.byKey(const Key('confirmar-moderacion-calificacion')),
      );
      await tester.pumpAndSettle();
      expect(repo.moderaciones.single, (
        'c1',
        true,
        'Votos automatizados detectados',
      ));
      expect(find.text('Calificación excluida del promedio'), findsOneWidget);
      expect(find.byKey(const Key('excluida-c1')), findsOneWidget);
    });

    testWidgets(
      'sesión no reciente: mensaje claro para volver a iniciar sesión',
      (tester) async {
        final repo = _RepoGestion()
          ..errorModerar = const PostgrestException(
            message: 'Administrador con sesión reciente requerido',
            code: '42501',
          );
        await abrir(tester, repo);
        await tester.tap(find.byKey(const Key('moderar-c2')));
        await tester.pumpAndSettle();
        expect(find.text('Restaurar calificación'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('motivo-moderacion')),
          'Revisión favorable del caso',
        );
        await tester.tap(
          find.byKey(const Key('confirmar-moderacion-calificacion')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('error-sesion-reciente')), findsOneWidget);
        expect(find.textContaining('vuelve a entrar'), findsOneWidget);
        expect(find.byKey(const Key('excluida-c2')), findsOneWidget);
      },
    );

    testWidgets('sin la RPC muestra que no está disponible', (tester) async {
      await abrir(
        tester,
        _RepoGestion()
          ..error = const PostgrestException(message: 'x', code: 'PGRST202'),
      );
      expect(
        find.byKey(const Key('calificaciones-admin-no-disponible')),
        findsOneWidget,
      );
    });
  });
}
