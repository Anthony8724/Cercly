import 'dart:async';

import 'package:cercly/features/calificaciones/controllers/calificacion_controller.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/calificaciones/widgets/calificar_establecimiento_card.dart';
import 'package:cercly/features/calificaciones/widgets/resumen_calificacion_view.dart';
import 'package:cercly/features/establecimientos/models/establecimiento_publico_model.dart';
import 'package:cercly/features/establecimientos/models/turno_horario.dart';
import 'package:cercly/features/explorar/screens/detalle_establecimiento_screen.dart';
import 'package:cercly/features/explorar/widgets/tarjeta_establecimiento_publico.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _negocio = 'aa000000-0000-0000-0000-000000000001';
const _propietario = 'bb000000-0000-0000-0000-000000000001';
const _cliente = 'bb000000-0000-0000-0000-000000000002';

/// Repositorio en memoria: registra cada llamada para comprobar que los
/// widgets no consultan por su cuenta y que no hay peticiones de más.
class _RepositorioFalso implements CalificacionRepository {
  final llamadas = <String>[];
  int? propias;
  ResumenCalificacion? resumenActual;
  CalificacionException? error;
  Completer<void>? pausa;

  @override
  Future<int?> miCalificacion(String id) async {
    llamadas.add('mi');
    if (error != null) throw error!;
    return propias;
  }

  @override
  Future<ResultadoCalificacion> calificar(String id, int estrellas) async {
    llamadas.add('calificar:$estrellas');
    await pausa?.future;
    if (error != null) throw error!;
    final nueva = propias == null;
    propias = estrellas;
    resumenActual = ResumenCalificacion(
      total: (resumenActual?.total ?? 0) + (nueva ? 1 : 0),
      promedio: estrellas.toDouble(),
    );
    return ResultadoCalificacion(
      estrellas: estrellas,
      nueva: nueva,
      resumen: resumenActual,
    );
  }

  @override
  Future<bool> eliminar(String id) async {
    llamadas.add('eliminar');
    if (error != null) throw error!;
    final existia = propias != null;
    propias = null;
    resumenActual = null;
    return existia;
  }

  @override
  Future<ResumenCalificacion?> resumen(String id) async {
    llamadas.add('resumen');
    return resumenActual;
  }
}

EstablecimientoPublicoModel _establecimiento({
  ResumenCalificacion? calificacion,
  String? propietario = _propietario,
}) => EstablecimientoPublicoModel(
  id: _negocio,
  nombre: 'Negocio sintético',
  descripcion: '',
  direccion: 'Dirección sintética',
  latitud: 0.81,
  longitud: -77.71,
  telefonoPublico: '',
  zonaHoraria: 'America/Guayaquil',
  categoria: const CategoriaPublicaModel(
    id: 'c1',
    nombre: 'Restaurantes',
    slug: 'restaurantes',
    icono: 'restaurant',
  ),
  promociones: const [],
  propietarioId: propietario,
  tienePropietario: propietario != null,
  calificacion: calificacion,
);

Widget _app(Widget hijo, {SkyEnvironment tema = SkyEnvironment.dia}) =>
    MaterialApp(
      theme: skyTheme(SkyPalette.forEnvironment(tema)),
      home: Scaffold(body: SingleChildScrollView(child: hijo)),
    );

CalificacionController _controlador(
  _RepositorioFalso repo, {
  bool autenticado = true,
  ResumenCalificacion? resumen,
}) => CalificacionController(
  establecimientoId: _negocio,
  repositorio: repo,
  estaAutenticado: () => autenticado,
  resumenInicial: resumen,
);

void main() {
  group('controlador', () {
    test('sin sesión no hace ninguna petición', () async {
      final repo = _RepositorioFalso();
      final c = _controlador(repo, autenticado: false);
      await c.cargarPropia();
      expect(await c.calificar(4), isFalse);
      expect(c.requiereSesion, isTrue);
      expect(repo.llamadas, isEmpty);
    });

    test('calificar, editar sin sumar y eliminar con resumen real', () async {
      final repo = _RepositorioFalso();
      final c = _controlador(repo);
      await c.cargarPropia();
      expect(c.misEstrellas, isNull);

      expect(await c.calificar(5), isTrue);
      expect(c.tomarConfirmacion(), contains('registrada'));
      expect(c.resumen?.total, 1);

      expect(await c.calificar(3), isTrue);
      expect(c.tomarConfirmacion(), contains('actualizó'));
      expect(c.resumen?.total, 1, reason: 'editar no incrementa el contador');
      expect(c.misEstrellas, 3);

      expect(await c.eliminar(), isTrue);
      expect(c.misEstrellas, isNull);
      expect(c.resumen, isNull, reason: 'vuelve a «Sin calificaciones»');
      expect(repo.llamadas, [
        'mi',
        'calificar:5',
        'calificar:3',
        'eliminar',
        'resumen',
      ]);
    });

    test('un error conserva el estado y muestra el mensaje', () async {
      final repo = _RepositorioFalso()
        ..error = const CalificacionException(
          CalificacionService.mensajeLimiteDiario,
          codigo: '54000',
        );
      final c = _controlador(repo);
      expect(await c.calificar(4), isFalse);
      expect(c.error, CalificacionService.mensajeLimiteDiario);
      expect(c.misEstrellas, isNull);
      expect(c.guardando, isFalse);
    });

    test('no admite dos guardados simultáneos', () async {
      final repo = _RepositorioFalso()..pausa = Completer<void>();
      final c = _controlador(repo);
      final primero = c.calificar(4);
      expect(await c.calificar(2), isFalse);
      repo.pausa!.complete();
      expect(await primero, isTrue);
      expect(repo.llamadas, ['calificar:4']);
    });

    test('una respuesta tardía tras descartar no notifica', () async {
      final repo = _RepositorioFalso()..pausa = Completer<void>();
      final c = _controlador(repo);
      var avisos = 0;
      c.addListener(() => avisos++);
      final pendiente = c.calificar(4);
      final antes = avisos;
      c.dispose();
      repo.pausa!.complete();
      expect(await pendiente, isFalse);
      expect(avisos, antes);
    });
  });

  testWidgets('título y resumen no compiten por ancho en pantalla pequeña', (
    tester,
  ) async {
    final c = _controlador(_RepositorioFalso());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 290,
            child: CalificarEstablecimientoCard(
              controller: c,
              alIniciarSesion: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final titulo = tester.getRect(find.text('Calificaciones'));
    final resumen = tester.getRect(find.byKey(const Key('resumen-calificacion')));
    expect(titulo.bottom, lessThan(resumen.top));
  });

  group('resumen', () {
    testWidgets('«Sin calificaciones» sin fila; nunca cero estrellas', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const ResumenCalificacionView(resumen: null)),
      );
      expect(find.text('Sin calificaciones'), findsOneWidget);
      expect(find.textContaining('0'), findsNothing);
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
    });

    testWidgets('formato «★ 4,6 (28 calificaciones)» accesible', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(
          const ResumenCalificacionView(
            resumen: ResumenCalificacion(total: 28, promedio: 4.6),
          ),
        ),
      );
      expect(find.text('4,6 (28 calificaciones)'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(
        find.bySemanticsLabel('Calificación 4,6 de 5, 28 calificaciones'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('tarjeta: resumen embebido solo con el flag', (tester) async {
      final modelo = _establecimiento(
        calificacion: const ResumenCalificacion(total: 3, promedio: 4.33),
      );
      await tester.pumpWidget(
        _app(
          TarjetaEstablecimientoPublico(
            establecimiento: modelo,
            onTap: () {},
            mostrarCalificacion: true,
          ),
        ),
      );
      expect(find.text('4,3 (3)'), findsOneWidget);

      await tester.pumpWidget(
        _app(
          TarjetaEstablecimientoPublico(establecimiento: modelo, onTap: () {}),
        ),
      );
      expect(find.byKey(const Key('resumen-calificacion')), findsNothing);
    });

    testWidgets('tarjeta sin calificaciones con el flag', (tester) async {
      await tester.pumpWidget(
        _app(
          TarjetaEstablecimientoPublico(
            establecimiento: _establecimiento(),
            onTap: () {},
            mostrarCalificacion: true,
          ),
        ),
      );
      expect(find.text('Sin calificaciones'), findsOneWidget);
    });
  });

  group('sección para calificar', () {
    Future<_RepositorioFalso> montar(
      WidgetTester tester, {
      bool autenticado = true,
      bool esPropietario = false,
      int? propias,
      SkyEnvironment tema = SkyEnvironment.dia,
      VoidCallback? alIniciarSesion,
    }) async {
      final repo = _RepositorioFalso()..propias = propias;
      final c = _controlador(repo, autenticado: autenticado);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        _app(
          CalificarEstablecimientoCard(
            controller: c,
            esPropietario: esPropietario,
            alIniciarSesion: alIniciarSesion ?? () {},
          ),
          tema: tema,
        ),
      );
      await c.cargarPropia();
      await tester.pump();
      return repo;
    }

    testWidgets('cinco estrellas con su significado y Semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await montar(tester);
      for (final entrada in etiquetasEstrellas.entries) {
        expect(find.byKey(Key('estrella-${entrada.key}')), findsOneWidget);
        final unidad = entrada.key == 1 ? 'estrella' : 'estrellas';
        expect(
          find.bySemanticsLabel('${entrada.key} $unidad: ${entrada.value}'),
          findsOneWidget,
        );
      }
      expect(find.text('Toca una estrella para calificar'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('calificar muestra carga y después el significado', (
      tester,
    ) async {
      final repo = await montar(tester);
      repo.pausa = Completer<void>();
      await tester.tap(find.byKey(const Key('estrella-4')));
      await tester.pump();
      expect(find.text('Guardando…'), findsOneWidget);
      repo.pausa!.complete();
      await tester.pumpAndSettle();
      expect(find.text('4 estrellas: Buena'), findsOneWidget);
      expect(find.text('4,0 (1 calificación)'), findsOneWidget);
      expect(find.byKey(const Key('eliminar-calificacion')), findsOneWidget);
    });

    testWidgets('editar y eliminar con confirmación', (tester) async {
      final repo = await montar(tester, propias: 2);
      expect(find.text('Tu calificación'), findsOneWidget);
      expect(find.text('2 estrellas: Mala'), findsOneWidget);

      await tester.tap(find.byKey(const Key('estrella-5')));
      await tester.pumpAndSettle();
      expect(find.text('5 estrellas: Excelente'), findsOneWidget);

      await tester.tap(find.byKey(const Key('eliminar-calificacion')));
      await tester.pumpAndSettle();
      expect(find.text('¿Eliminar tu calificación?'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('confirmar-eliminar-calificacion')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Toca una estrella para calificar'), findsOneWidget);
      expect(repo.llamadas, contains('eliminar'));
    });

    testWidgets('cancelar la eliminación no llama al servidor', (tester) async {
      final repo = await montar(tester, propias: 3);
      await tester.tap(find.byKey(const Key('eliminar-calificacion')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(repo.llamadas, isNot(contains('eliminar')));
    });

    testWidgets('muestra el error del servidor ya traducido', (tester) async {
      final repo = await montar(tester);
      repo.error = const CalificacionException(
        CalificacionService.mensajeNoDisponible,
        codigo: 'P0002',
      );
      await tester.tap(find.byKey(const Key('estrella-3')));
      await tester.pumpAndSettle();
      expect(
        find.text(CalificacionService.mensajeNoDisponible),
        findsOneWidget,
      );
    });

    testWidgets('sin sesión ofrece iniciar sesión y no consulta', (
      tester,
    ) async {
      var abrioAcceso = false;
      final repo = await montar(
        tester,
        autenticado: false,
        alIniciarSesion: () => abrioAcceso = true,
      );
      expect(find.byKey(const Key('estrella-1')), findsNothing);
      await tester.tap(find.byKey(const Key('calificar-iniciar-sesion')));
      expect(abrioAcceso, isTrue);
      expect(repo.llamadas, isEmpty);
    });

    testWidgets('el propietario no ve el control para calificar', (
      tester,
    ) async {
      await montar(tester, esPropietario: true);
      expect(find.byKey(const Key('estrella-1')), findsNothing);
      expect(
        find.text('No puedes calificar un establecimiento que administras.'),
        findsOneWidget,
      );
    });

    testWidgets('se ve con el tema de noche', (tester) async {
      await montar(tester, tema: SkyEnvironment.noche, propias: 4);
      expect(find.text('4 estrellas: Buena'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('detalle del establecimiento', () {
    Future<_RepositorioFalso> abrir(
      WidgetTester tester, {
      required bool mostrar,
      String usuario = _cliente,
    }) async {
      final repo = _RepositorioFalso();
      await tester.pumpWidget(
        MaterialApp(
          theme: skyTheme(SkyPalette.forEnvironment(SkyEnvironment.dia)),
          home: DetalleEstablecimientoScreen(
            establecimiento: _establecimiento(
              calificacion: const ResumenCalificacion(total: 28, promedio: 4.6),
            ),
            mostrarTilesRuta: false,
            cargarHorario: (_) async => <String, List<TurnoHorario>>{},
            estaAutenticado: () => true,
            usuarioActualId: () => usuario,
            mostrarCalificaciones: mostrar,
            calificacionRepository: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('con el flag apagado no aparece ni consulta', (tester) async {
      final repo = await abrir(tester, mostrar: false);
      expect(find.byKey(const Key('seccion-calificaciones')), findsNothing);
      expect(repo.llamadas, isEmpty);
    });

    testWidgets('con el flag: resumen embebido y una sola consulta propia', (
      tester,
    ) async {
      final repo = await abrir(tester, mostrar: true);
      await tester.scrollUntilVisible(
        find.byKey(const Key('seccion-calificaciones')),
        200,
      );
      expect(find.text('4,6 (28 calificaciones)'), findsOneWidget);
      expect(repo.llamadas, ['mi']);

      final estrella = find.byKey(const Key('estrella-5'));
      await tester.ensureVisible(estrella);
      await tester.pumpAndSettle();
      await tester.tap(estrella.hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.text('Gracias. Tu calificación quedó registrada.'),
        findsOneWidget,
      );
    });

    testWidgets('el propietario no ve las estrellas en su negocio', (
      tester,
    ) async {
      await abrir(tester, mostrar: true, usuario: _propietario);
      await tester.scrollUntilVisible(
        find.byKey(const Key('seccion-calificaciones')),
        200,
      );
      expect(find.byKey(const Key('estrella-1')), findsNothing);
    });
  });
}
