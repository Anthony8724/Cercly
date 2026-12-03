import 'dart:async';
import 'dart:io';

import 'package:cercly/config/ofertas_options.dart';
import 'package:cercly/features/ofertas/controllers/ofertas_controller.dart';
import 'package:cercly/features/ofertas/models/oferta_model.dart';
import 'package:cercly/features/ofertas/screens/ofertas_establecimiento_screen.dart';
import 'package:cercly/features/ofertas/services/oferta_service.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _negocio = 'aa000000-0000-0000-0000-000000000001';

/// Repositorio en memoria con las mismas reglas de duplicados que el servidor.
class _RepoMemoria implements OfertaRepository {
  _RepoMemoria([List<OfertaModel>? inicial]) : ofertas = [...?inicial];

  final List<OfertaModel> ofertas;
  Object? errorListar;
  Object? errorGuardar;
  final guardados = <Map<String, Object?>>[];
  final eliminados = <String>[];
  int _siguiente = 100;

  @override
  Future<List<OfertaModel>> listar(String establecimientoId) async {
    if (errorListar case final error?) throw OfertaService.traducirError(error);
    return List.of(ofertas);
  }

  @override
  Future<String> guardar({
    required String establecimientoId,
    required TipoOferta tipo,
    required String nombre,
    String descripcion = '',
    bool publicado = true,
    String? id,
  }) async {
    if (errorGuardar case final error?) {
      throw OfertaService.traducirError(error);
    }
    guardados.add({
      'tipo': tipo,
      'nombre': nombre,
      'descripcion': descripcion,
      'publicado': publicado,
      'id': id,
    });
    final nuevo = OfertaModel(
      id: id ?? 'o${_siguiente++}',
      tipo: tipo,
      nombre: limpiarTextoOferta(nombre),
      descripcion: limpiarTextoOferta(descripcion),
      publicado: publicado,
    );
    final i = ofertas.indexWhere((o) => o.id == nuevo.id);
    if (i >= 0) {
      ofertas[i] = nuevo;
    } else {
      ofertas.add(nuevo);
    }
    return nuevo.id;
  }

  @override
  Future<bool> eliminar(String id) async {
    eliminados.add(id);
    ofertas.removeWhere((o) => o.id == id);
    return true;
  }
}

Widget _app(Widget pantalla, {SkyEnvironment entorno = SkyEnvironment.dia}) =>
    MaterialApp(
      theme: skyTheme(SkyPalette.forEnvironment(entorno)),
      home: pantalla,
    );

void main() {
  test('el flag de ofertas está apagado por defecto', () {
    expect(OfertasOptions.habilitadas, isFalse);
  });

  group('servicio', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    late Object? Function(String) respuesta;

    OfertaService servicio({Object? error}) => OfertaService(
      ejecutarRpc: (funcion, parametros) async {
        llamadas.add((funcion, parametros));
        if (error != null) throw error;
        return respuesta(funcion);
      },
    );

    setUp(() {
      llamadas = [];
      respuesta = (_) => null;
    });

    test(
      'guardar normaliza el texto y envía los parámetros de la RPC',
      () async {
        respuesta = (_) => 'o1';
        final id = await servicio().guardar(
          establecimientoId: ' $_negocio ',
          tipo: TipoOferta.producto,
          nombre: '  Hamburguesas   dobles ',
          descripcion: 'Con   queso',
        );
        expect(id, 'o1');
        expect(llamadas.single.$1, 'guardar_oferta_establecimiento');
        expect(llamadas.single.$2, {
          'p_establecimiento_id': _negocio,
          'p_tipo': 'producto',
          'p_nombre': 'Hamburguesas dobles',
          'p_descripcion': 'Con queso',
          'p_publicado': true,
          'p_id': null,
        });
      },
    );

    test('una palabra clave nunca envía descripción', () async {
      respuesta = (_) => 'o2';
      await servicio().guardar(
        establecimientoId: _negocio,
        tipo: TipoOferta.palabraClave,
        nombre: 'comida casera',
        id: 'o2',
      );
      expect(llamadas.single.$2['p_tipo'], 'palabra_clave');
      expect(llamadas.single.$2['p_descripcion'], '');
      expect(llamadas.single.$2['p_id'], 'o2');
    });

    test('listar lee la RPC de gestión e ignora filas inválidas', () async {
      respuesta = (_) => [
        {
          'id': 'o1',
          'tipo': 'servicio',
          'nombre': 'Corte de cabello',
          'descripcion': '',
          'publicado': false,
          'retirado': true,
        },
        {'id': 'o2', 'tipo': 'desconocido', 'nombre': 'x'},
        'basura',
      ];
      final lista = await servicio().listar(_negocio);
      expect(llamadas.single.$1, 'ofertas_establecimiento_gestion');
      expect(lista, hasLength(1));
      expect(lista.single.tipo, TipoOferta.servicio);
      expect(lista.single.publicado, isFalse);
      expect(lista.single.retirado, isTrue);
    });

    test('eliminar llama a su RPC', () async {
      respuesta = (_) => true;
      expect(await servicio().eliminar('o1'), isTrue);
      expect(llamadas.single.$1, 'eliminar_oferta_establecimiento');
      expect(llamadas.single.$2, {'p_id': 'o1'});
    });

    final invalidos = <(TipoOferta, String, String)>[
      (TipoOferta.producto, 'x', ''),
      (TipoOferta.producto, '!!', ''),
      (TipoOferta.producto, 'a' * 61, ''),
      (TipoOferta.producto, 'Sopa', 'c' * 161),
      (TipoOferta.producto, 'Pedidos en www.ejemplo.com', ''),
      (TipoOferta.producto, 'Pizza', 'Llama al 0991234567'),
      (TipoOferta.producto, 'Holaaaaa', ''),
      (TipoOferta.palabraClave, 'barato bueno bonito rápido', ''),
      (TipoOferta.palabraClave, 'pizza, pollo', ''),
      (TipoOferta.palabraClave, 'a' * 41, ''),
    ];
    for (final (tipo, nombre, descripcion) in invalidos) {
      test(
        'rechaza en el cliente «${nombre.length > 20 ? '${nombre.substring(0, 20)}…' : nombre}» (${tipo.valor})',
        () async {
          await expectLater(
            servicio().guardar(
              establecimientoId: _negocio,
              tipo: tipo,
              nombre: nombre,
              descripcion: descripcion,
            ),
            throwsA(isA<OfertaException>()),
          );
          expect(llamadas, isEmpty);
        },
      );
    }

    final casos = <(String, String, String)>[
      ('28000', 'Sesión no vigente', OfertaService.mensajeSesion),
      (
        '42501',
        'Debes aceptar las normas de publicación vigentes',
        OfertaService.mensajeNormas,
      ),
      (
        '42501',
        'El establecimiento está retirado por moderación',
        OfertaService.mensajeRetirado,
      ),
      (
        '42501',
        'No administras este establecimiento',
        OfertaService.mensajePermiso,
      ),
      ('P0002', 'Elemento no encontrado', OfertaService.mensajeNoEncontrado),
      ('54000', 'máximo', OfertaService.mensajeLimite),
      ('23505', 'duplicado', OfertaService.mensajeDuplicado),
      ('22001', 'longitud', OfertaService.mensajeLongitud),
      ('22023', 'spam', OfertaService.mensajeContenido),
      ('XX000', 'relation x does not exist', OfertaService.mensajeGenerico),
    ];
    for (final (codigo, texto, mensaje) in casos) {
      test('traduce $codigo «$texto»', () async {
        await expectLater(
          servicio(
            error: PostgrestException(message: texto, code: codigo),
          ).eliminar('o1'),
          throwsA(
            isA<OfertaException>()
                .having((e) => e.mensaje, 'mensaje', mensaje)
                .having(
                  (e) => e.mensaje,
                  'sin texto técnico',
                  isNot(contains('relation')),
                ),
          ),
        );
      });
    }

    test('sin la migración (PGRST202) marca falta en el backend', () async {
      await expectLater(
        servicio(
          error: const PostgrestException(
            message: 'Could not find',
            code: 'PGRST202',
          ),
        ).listar(_negocio),
        throwsA(
          isA<OfertaException>().having(
            (e) => e.faltaEnBackend,
            'faltaEnBackend',
            isTrue,
          ),
        ),
      );
    });

    test('errores de red', () async {
      for (final error in [
        const SocketException('sin red'),
        TimeoutException('lento'),
      ]) {
        await expectLater(
          servicio(error: error).listar(_negocio),
          throwsA(
            isA<OfertaException>().having(
              (e) => e.mensaje,
              'mensaje',
              OfertaService.mensajeRed,
            ),
          ),
        );
      }
    });
  });

  group('controlador', () {
    test('carga, agrupa por tipo y cuenta los cupos por separado', () async {
      final repo = _RepoMemoria([
        const OfertaModel(
          id: 'a',
          tipo: TipoOferta.producto,
          nombre: 'Hamburguesas',
        ),
        const OfertaModel(
          id: 'b',
          tipo: TipoOferta.servicio,
          nombre: 'Domicilio',
        ),
        const OfertaModel(
          id: 'c',
          tipo: TipoOferta.palabraClave,
          nombre: 'comida casera',
        ),
      ]);
      final c = OfertasController(
        establecimientoId: _negocio,
        repositorio: repo,
      );
      addTearDown(c.dispose);
      await c.cargar();
      expect(c.de(TipoOferta.producto).single.nombre, 'Hamburguesas');
      expect(c.totalProductosYServicios, 2);
      expect(c.totalPalabrasClave, 1);
      expect(c.cupoLleno(TipoOferta.palabraClave), isFalse);
    });

    test('cupo lleno de palabras clave', () async {
      final repo = _RepoMemoria([
        for (var i = 0; i < LimitesOferta.palabrasClave; i++)
          OfertaModel(
            id: 'k$i',
            tipo: TipoOferta.palabraClave,
            nombre: 'clave $i',
          ),
      ]);
      final c = OfertasController(
        establecimientoId: _negocio,
        repositorio: repo,
      );
      addTearDown(c.dispose);
      await c.cargar();
      expect(c.cupoLleno(TipoOferta.palabraClave), isTrue);
      expect(c.cupoLleno(TipoOferta.producto), isFalse);
    });

    test(
      'guardar devuelve el error del servidor sin perder la lista',
      () async {
        final repo =
            _RepoMemoria([
                const OfertaModel(
                  id: 'a',
                  tipo: TipoOferta.producto,
                  nombre: 'Pan',
                ),
              ])
              ..errorGuardar = const PostgrestException(
                message: 'dup',
                code: '23505',
              );
        final c = OfertasController(
          establecimientoId: _negocio,
          repositorio: repo,
        );
        addTearDown(c.dispose);
        await c.cargar();
        final error = await c.guardar(tipo: TipoOferta.producto, nombre: 'PAN');
        expect(error, OfertaService.mensajeDuplicado);
        expect(c.ofertas, hasLength(1));
        expect(c.guardando, isFalse);
      },
    );

    test(
      'backend sin la migración: no disponible, sin error en pantalla',
      () async {
        final repo = _RepoMemoria()
          ..errorListar = const PostgrestException(
            message: 'x',
            code: 'PGRST202',
          );
        final c = OfertasController(
          establecimientoId: _negocio,
          repositorio: repo,
        );
        addTearDown(c.dispose);
        await c.cargar();
        expect(c.noDisponible, isTrue);
        expect(c.error, isNull);
      },
    );
  });

  group('pantalla', () {
    testWidgets('lista vacía, alta de un producto y confirmación', (
      tester,
    ) async {
      final repo = _RepoMemoria();
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Todavía no registraste productos.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('agregar-oferta')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('nombre-oferta')),
        '  Hamburguesas  ',
      );
      await tester.tap(find.byKey(const Key('guardar-oferta')));
      await tester.pumpAndSettle();
      expect(repo.guardados.single['tipo'], TipoOferta.producto);
      expect(find.text('Hamburguesas'), findsOneWidget);
      expect(find.text('Elemento agregado'), findsOneWidget);
    });

    testWidgets('la validación local se muestra sin llamar al servidor', (
      tester,
    ) async {
      final repo = _RepoMemoria();
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agregar-palabra_clave')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('descripcion-oferta')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('nombre-oferta')),
        'pizza, pollo',
      );
      await tester.tap(find.byKey(const Key('guardar-oferta')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error-formulario-oferta')), findsOneWidget);
      expect(repo.guardados, isEmpty);
    });

    testWidgets('el error del servidor aparece en el formulario', (
      tester,
    ) async {
      final repo = _RepoMemoria()
        ..errorGuardar = const PostgrestException(
          message: 'Debes aceptar las normas de publicación vigentes',
          code: '42501',
        );
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agregar-oferta')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('nombre-oferta')),
        'Salchipapas',
      );
      await tester.tap(find.byKey(const Key('guardar-oferta')));
      await tester.pumpAndSettle();
      expect(find.text(OfertaService.mensajeNormas), findsOneWidget);
    });

    testWidgets('editar, ocultar y eliminar con confirmación', (tester) async {
      final repo = _RepoMemoria([
        const OfertaModel(
          id: 'a',
          tipo: TipoOferta.servicio,
          nombre: 'Corte de cabello',
        ),
      ]);
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
          entorno: SkyEnvironment.noche,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Corte de cabello'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('nombre-oferta')),
        'Corte clásico',
      );
      await tester.tap(find.byKey(const Key('guardar-oferta')));
      await tester.pumpAndSettle();
      expect(repo.guardados.last['id'], 'a');
      expect(find.text('Corte clásico'), findsOneWidget);

      await tester.tap(find.byKey(const Key('publicar-a')));
      await tester.pumpAndSettle();
      expect(repo.guardados.last['publicado'], isFalse);
      expect(find.textContaining('Oculto'), findsOneWidget);

      await tester.tap(find.byKey(const Key('eliminar-a')));
      await tester.pumpAndSettle();
      expect(repo.eliminados, isEmpty, reason: 'pide confirmación antes');
      await tester.tap(find.byKey(const Key('confirmar-eliminar-oferta')));
      await tester.pumpAndSettle();
      expect(repo.eliminados, ['a']);
      expect(find.text('Corte clásico'), findsNothing);
    });

    testWidgets('un elemento retirado solo se puede eliminar', (tester) async {
      final repo = _RepoMemoria([
        const OfertaModel(
          id: 'r',
          tipo: TipoOferta.producto,
          nombre: 'Retirado',
          retirado: true,
        ),
      ]);
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retirado por moderación'), findsOneWidget);
      expect(find.byKey(const Key('publicar-r')), findsNothing);
      await tester.tap(find.text('Retirado'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nombre-oferta')), findsNothing);
      expect(find.byKey(const Key('eliminar-r')), findsOneWidget);
    });

    testWidgets('sin la migración muestra un aviso y no permite agregar', (
      tester,
    ) async {
      final repo = _RepoMemoria()
        ..errorListar = const PostgrestException(
          message: 'x',
          code: 'PGRST202',
        );
      await tester.pumpWidget(
        _app(
          OfertasEstablecimientoScreen(
            establecimientoId: _negocio,
            nombreEstablecimiento: 'Negocio sintético',
            repositorio: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ofertas-no-disponible')), findsOneWidget);
      expect(find.byKey(const Key('agregar-oferta')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
