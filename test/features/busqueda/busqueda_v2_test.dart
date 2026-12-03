import 'dart:async';

import 'package:cercly/config/busqueda_options.dart';
import 'package:cercly/features/busqueda/models/busqueda_models.dart';
import 'package:cercly/features/busqueda/services/busqueda_v2_repository.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/categorias/models/categoria_model.dart';
import 'package:cercly/features/categorias/models/subcategoria_model.dart';
import 'package:cercly/features/categorias/services/categoria_publica_service.dart';
import 'package:cercly/features/establecimientos/models/establecimiento_publico_model.dart';
import 'package:cercly/features/establecimientos/services/establecimiento_publico_service.dart';
import 'package:cercly/features/explorar/controllers/explorar_controller.dart';
import 'package:cercly/features/explorar/models/ubicacion_usuario.dart';
import 'package:cercly/features/explorar/screens/explorar_screen.dart';
import 'package:cercly/features/explorar/services/ubicacion_service.dart';
import 'package:cercly/features/explorar/widgets/tarjeta_establecimiento_publico.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Datos SINTÉTICOS: negocios inventados.
const _categoria = CategoriaPublicaModel(
  id: 'c1',
  nombre: 'Restaurantes',
  slug: 'restaurantes',
  icono: 'restaurant',
);

EstablecimientoPublicoModel _negocio(
  String id, {
  String nombre = 'Negocio sintético',
  CoincidenciaBusqueda? coincidencia,
  double? distancia,
  ResumenCalificacion? calificacion,
}) => EstablecimientoPublicoModel(
  id: id,
  nombre: nombre,
  descripcion: '',
  direccion: 'Dirección sintética',
  latitud: 0.8117,
  longitud: -77.7171,
  telefonoPublico: '',
  zonaHoraria: 'America/Guayaquil',
  categoria: _categoria,
  promociones: const [],
  distanciaMetros: distancia,
  calificacion: calificacion,
  coincidencia: coincidencia,
);

class _Repo implements EstablecimientoCercanoRepository, BusquedaV2Repository {
  final legacy = <Map<String, Object?>>[];
  final v2 = <Map<String, Object?>>[];
  final pedidasSugerencias = <String>[];
  Object? errorV2;
  Object? errorSugerencias;
  final pendientes = <String, Completer<void>>{};
  List<EstablecimientoPublicoModel> Function(String texto, int desde)? pagina;
  List<SugerenciaBusqueda> respuestaSugerencias = const [];

  List<EstablecimientoPublicoModel> _pagina(String texto, int desde) =>
      pagina?.call(texto, desde) ??
      [
        _negocio(
          'v2-$texto-$desde',
          nombre: 'Resultado $texto',
          coincidencia: const CoincidenciaBusqueda(
            tipo: 'producto_servicio',
            texto: 'Hamburguesas',
          ),
        ),
      ];

  @override
  Future<List<EstablecimientoPublicoModel>> listar({
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    String? busqueda,
    int limite = 20,
    int desplazamiento = 0,
  }) async {
    legacy.add({'tipo': 'listar', 'busqueda': busqueda});
    return [_negocio('legado', nombre: 'Resultado anterior')];
  }

  @override
  Future<List<EstablecimientoPublicoModel>> buscarCercanos({
    required double latitud,
    required double longitud,
    int radioMetros = 5000,
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    String? busqueda,
    int limite = 20,
    int desplazamiento = 0,
  }) async {
    legacy.add({'tipo': 'cercanos', 'busqueda': busqueda});
    return [_negocio('legado', nombre: 'Resultado anterior', distancia: 300)];
  }

  @override
  Future<List<EstablecimientoPublicoModel>> buscarV2({
    required String texto,
    double? latitud,
    double? longitud,
    int? radioMetros,
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    int limite = 20,
    int desplazamiento = 0,
  }) async {
    v2.add({
      'texto': texto,
      'latitud': latitud,
      'radio': radioMetros,
      'categoria': categoriaId,
      'subcategorias': subcategoriaIds,
      'promos': soloPromociones,
      'desde': desplazamiento,
    });
    if (pendientes[texto] case final espera?) await espera.future;
    if (errorV2 case final error?) throw error;
    return _pagina(texto, desplazamiento);
  }

  @override
  Future<List<SugerenciaBusqueda>> sugerencias(String prefijo) async {
    pedidasSugerencias.add(prefijo);
    if (errorSugerencias case final error?) throw error;
    return respuestaSugerencias;
  }
}

class _Categorias implements CategoriaPublicaRepository {
  @override
  Future<List<CategoriaModel>> listarCategorias() async => [];
  @override
  Future<List<SubcategoriaModel>> listarSubcategorias(String id) async => [];
}

class _Ubicacion implements UbicacionService {
  @override
  Future<EstadoUbicacion> consultarEstadoPermiso({
    bool solicitarPermiso = false,
  }) async => EstadoUbicacion.disponible;
  @override
  Future<bool> abrirAjustesAplicacion() async => true;
  @override
  Future<bool> abrirAjustesUbicacion() async => true;
  @override
  Future<ResultadoUbicacion> obtenerUbicacion({
    bool solicitarPermiso = false,
  }) async => const ResultadoUbicacion(estado: EstadoUbicacion.error);
}

ExplorarController _controller(_Repo repo, {bool v2 = true}) =>
    ExplorarController(
      establecimientoService: repo,
      categoriaService: _Categorias(),
      ubicacionService: _Ubicacion(),
      busquedaV2: repo,
      usarBusquedaV2: v2,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BusquedaV2Disponibilidad.instancia.restablecer();
  });
  tearDown(BusquedaV2Disponibilidad.instancia.restablecer);

  test('el flag del buscador v2 está apagado por defecto', () {
    expect(BusquedaOptions.v2Habilitada, isFalse);
  });

  group('modelos', () {
    test('la coincidencia por categoría no afirma que vende un producto', () {
      expect(
        const CoincidenciaBusqueda(
          tipo: 'categoria_relacionada',
          texto: 'Comida rápida',
        ).linea,
        'Categoría relacionada: Comida rápida',
      );
      expect(
        const CoincidenciaBusqueda(
          tipo: 'subcategoria',
          texto: 'Barberías',
        ).linea,
        'Coincide por categoría: Barberías',
      );
      expect(
        const CoincidenciaBusqueda(
          tipo: 'descripcion',
          texto: 'hamburguesas artesanales',
        ).linea,
        'Coincidencia: hamburguesas artesanales',
      );
      expect(
        const CoincidenciaBusqueda(tipo: 'promocion', texto: '2x1').linea,
        'Coincidencia: promoción «2x1»',
      );
      expect(const CoincidenciaBusqueda(tipo: 'nombre').linea, isNull);
      expect(const CoincidenciaBusqueda(tipo: 'descripcion').linea, isNull);
      expect(
        const CoincidenciaBusqueda(tipo: 'desconocido', texto: 'x').linea,
        isNull,
      );
    });

    test('distancia: metros, kilómetros con coma y nada si no es válida', () {
      expect(formatearDistanciaBusqueda(450.4), '450 m');
      expect(formatearDistanciaBusqueda(1250), '1,3 km');
      expect(formatearDistanciaBusqueda(null), isNull);
      expect(formatearDistanciaBusqueda(double.nan), isNull);
      expect(formatearDistanciaBusqueda(-1), isNull);
    });
  });

  group('servicio', () {
    late List<(String, Map<String, dynamic>)> rpc;
    late Object? error;
    late List<Map<String, dynamic>> filas;

    EstablecimientoPublicoService servicio() => EstablecimientoPublicoService(
      supabase: SupabaseClient('http://127.0.0.1:1', 'clave-publica-local'),
      ejecutarRpcBusqueda: (funcion, parametros) async {
        rpc.add((funcion, parametros));
        if (error != null) throw error!;
        return filas;
      },
      cargarDetallesPublicos: (ids) async => [
        for (final id in ids)
          if (id != 'oculto')
            {
              'id': id,
              'nombre': 'Ficha $id',
              'descripcion': '',
              'direccion': 'Dirección sintética',
              'latitud': 0.81,
              'longitud': -77.71,
              'categorias': {
                'id': 'c1',
                'nombre': 'Restaurantes',
                'slug': 'r',
                'icono': '',
              },
              'fotos_establecimiento': <Object>[],
              'promociones': <Object>[],
            },
      ],
      cargarHorariosPublicos: (_) async => [],
    );

    setUp(() {
      rpc = [];
      error = null;
      filas = [];
    });

    test(
      'envía la búsqueda, filtros y sin radio cuando no hay ubicación',
      () async {
        await servicio().buscarV2(
          texto: '  hamburguesas ',
          radioMetros: 5000,
          categoriaId: 'c1',
          subcategoriaIds: ['s1'],
          soloPromociones: true,
          desplazamiento: 20,
        );
        expect(rpc.single.$1, 'buscar_establecimientos_v2');
        expect(rpc.single.$2, {
          'p_busqueda': 'hamburguesas',
          'p_latitud': null,
          'p_longitud': null,
          'p_radio_metros': null,
          'p_categoria_id': 'c1',
          'p_subcategoria_ids': ['s1'],
          'p_solo_promociones': true,
          'p_limite': 20,
          'p_desplazamiento': 20,
        });
      },
    );

    test(
      'conserva el orden y combina distancia, calificación y coincidencia',
      () async {
        filas = [
          {
            'id': 'b',
            'distancia_metros': 450.0,
            'tiene_promociones': true,
            'calificacion_total': 28,
            'calificacion_promedio': 4.5,
            'coincidencia_tipo': 'descripcion',
            'coincidencia_texto': 'hamburguesas artesanales',
          },
          {'id': 'oculto', 'coincidencia_tipo': 'nombre'},
          {
            'id': 'a',
            'distancia_metros': 900.0,
            'coincidencia_tipo': 'categoria_relacionada',
            'coincidencia_texto': 'Comida rápida',
          },
        ];
        final r = await servicio().buscarV2(
          texto: 'hamburguesas',
          latitud: 0.81,
          longitud: -77.71,
          radioMetros: 5000,
        );
        expect(rpc.single.$2['p_radio_metros'], 5000);
        expect(r.map((e) => e.id), [
          'b',
          'a',
        ], reason: 'una ficha sin detalle visible se descarta');
        expect(r.first.distanciaMetros, 450);
        expect(r.first.calificacion?.total, 28);
        expect(r.first.tienePromociones, isTrue);
        expect(
          r.first.coincidencia?.linea,
          'Coincidencia: hamburguesas artesanales',
        );
        expect(r.last.calificacion, isNull);
      },
    );

    test(
      'nunca hay distancia sin ubicación aunque el servidor la enviara',
      () async {
        filas = [
          {'id': 'a', 'distancia_metros': 450.0, 'coincidencia_tipo': 'nombre'},
        ];
        final r = await servicio().buscarV2(texto: 'ficha');
        expect(r.single.distanciaMetros, isNull);
      },
    );

    test('texto vacío no consulta', () async {
      expect(await servicio().buscarV2(texto: '   '), isEmpty);
      expect(rpc, isEmpty);
    });

    test(
      'sin la RPC (PGRST202 o 42883) avisa para volver al buscador anterior',
      () async {
        for (final codigo in ['PGRST202', '42883']) {
          error = PostgrestException(message: 'Could not find', code: codigo);
          await expectLater(
            servicio().buscarV2(texto: 'pizza'),
            throwsA(isA<BusquedaV2NoDisponible>()),
          );
        }
      },
    );

    test('otro error del servidor se propaga sin ocultarlo', () async {
      error = const PostgrestException(message: 'x', code: '22023');
      await expectLater(
        servicio().buscarV2(texto: 'pizza'),
        throwsA(isA<PostgrestException>()),
      );
    });

    test('sugerencias: mínimo 2 caracteres y filas válidas', () async {
      expect(await servicio().sugerencias('h'), isEmpty);
      expect(rpc, isEmpty);
      filas = [
        {'sugerencia': 'hamburguesa', 'tipo': 'termino'},
        {'sugerencia': ''},
      ];
      final s = await servicio().sugerencias('hambur');
      expect(rpc.single.$1, 'sugerencias_busqueda');
      expect(rpc.single.$2, {'p_prefijo': 'hambur', 'p_limite': 6});
      expect(s.single.texto, 'hamburguesa');
    });
  });

  group('controlador', () {
    test(
      'con el flag apagado la búsqueda es exactamente la anterior',
      () async {
        final repo = _Repo();
        final c = _controller(repo, v2: false);
        addTearDown(c.dispose);
        c.busqueda = 'hamburguesas';
        await c.buscar();
        expect(repo.v2, isEmpty);
        expect(repo.legacy.single['busqueda'], 'hamburguesas');
        expect(c.busquedaV2Activa, isFalse);
        expect(c.establecimientos.single.coincidencia, isNull);
      },
    );

    test('con texto usa v2; sin texto el listado sigue igual', () async {
      final repo = _Repo();
      final c = _controller(repo);
      addTearDown(c.dispose);
      await c.buscar();
      expect(repo.legacy.single['tipo'], 'listar');
      expect(repo.v2, isEmpty);
      c.busqueda = 'hamburguesas';
      await c.buscar();
      expect(repo.v2.single['texto'], 'hamburguesas');
      expect(repo.v2.single['latitud'], isNull);
      expect(repo.v2.single['radio'], isNull);
      expect(c.establecimientos.single.coincidencia?.tipo, 'producto_servicio');
    });

    test(
      'con ubicación envía radio y conserva los filtros existentes',
      () async {
        final repo = _Repo();
        final c = _controller(repo)
          ..ubicacion = const UbicacionUsuario(latitud: 0.81, longitud: -77.71)
          ..estadoUbicacion = EstadoUbicacion.disponible
          ..categoriaId = 'c1'
          ..subcategoriaId = 's1'
          ..soloPromociones = true
          ..radioMetros = 2000;
        addTearDown(c.dispose);
        c.busqueda = 'pizza';
        await c.buscar();
        expect(repo.v2.single, {
          'texto': 'pizza',
          'latitud': 0.81,
          'radio': 2000,
          'categoria': 'c1',
          'subcategorias': ['s1'],
          'promos': true,
          'desde': 0,
        });
      },
    );

    test('paginación: cargar más pide la siguiente página', () async {
      final repo = _Repo()
        ..pagina = (texto, desde) => [
          for (var i = 0; i < 20; i++)
            _negocio(
              '$desde-$i',
              coincidencia: const CoincidenciaBusqueda(tipo: 'nombre'),
            ),
        ];
      final c = _controller(repo);
      addTearDown(c.dispose);
      c.busqueda = 'pan';
      await c.buscar();
      expect(c.hayMasResultados, isTrue);
      await c.cargarMas();
      expect(repo.v2.last['desde'], 20);
      expect(c.establecimientos, hasLength(40));
    });

    test('una respuesta obsoleta no pisa a la más reciente', () async {
      final repo = _Repo();
      final lenta = repo.pendientes['pizza'] = Completer<void>();
      final c = _controller(repo);
      addTearDown(c.dispose);
      c.busqueda = 'pizza';
      final primera = c.buscar();
      c.busqueda = 'pan';
      await c.buscar();
      lenta.complete();
      await primera;
      expect(c.establecimientos.single.nombre, 'Resultado pan');
      expect(c.cargandoResultados, isFalse);
    });

    testWidgets('debounce: varias teclas rápidas hacen una sola consulta', (
      tester,
    ) async {
      final repo = _Repo();
      final c = _controller(repo);
      c.cambiarBusqueda('h');
      await tester.pump(const Duration(milliseconds: 100));
      c.cambiarBusqueda('ha');
      await tester.pump(const Duration(milliseconds: 100));
      c.cambiarBusqueda('ham');
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.v2.map((l) => l['texto']), ['ham']);
      c.dispose();
    });

    test('sin la RPC v2 vuelve al buscador anterior en la misma consulta y en la sesión', () async {
      final repo = _Repo()..errorV2 = const BusquedaV2NoDisponible('PGRST202');
      final c = _controller(repo);
      addTearDown(c.dispose);
      c.busqueda = 'pizza';
      await c.buscar();
      expect(c.establecimientos.single.nombre, 'Resultado anterior');
      expect(c.errorResultados, isNull);
      expect(c.busquedaV2Activa, isFalse);
      await c.buscar();
      expect(repo.v2, hasLength(1), reason: 'no se reintenta en la sesión');
      expect(repo.legacy, hasLength(2));
    });

    test(
      'un error de red en v2 se muestra, sin volver al buscador anterior',
      () async {
        final repo = _Repo()..errorV2 = Exception('sin red');
        final c = _controller(repo);
        addTearDown(c.dispose);
        c.busqueda = 'pizza';
        await c.buscar();
        expect(c.errorResultados, contains('Revisa tu conexión'));
        expect(repo.legacy, isEmpty);
        expect(c.busquedaV2Activa, isTrue);
      },
    );

    testWidgets(
      'sugerencias con espera propia, descartadas al limpiar y aplicables',
      (tester) async {
        final repo = _Repo()
          ..respuestaSugerencias = const [
            SugerenciaBusqueda(texto: 'hamburguesa', tipo: 'termino'),
          ];
        final c = _controller(repo);
        c.cambiarBusqueda('h');
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          repo.pedidasSugerencias,
          isEmpty,
          reason: 'menos de 2 caracteres',
        );
        c.cambiarBusqueda('hambur');
        await tester.pump(const Duration(milliseconds: 300));
        expect(c.sugerencias.single.texto, 'hamburguesa');
        unawaited(c.aplicarSugerencia(c.sugerencias.single));
        await tester.pump();
        expect(c.busqueda, 'hamburguesa');
        expect(c.sugerencias, isEmpty);
        expect(repo.v2.last['texto'], 'hamburguesa');
        await tester.pump(const Duration(seconds: 1));
        c.dispose();
      },
    );

    testWidgets('un fallo de sugerencias no afecta a la búsqueda', (
      tester,
    ) async {
      final repo = _Repo()..errorSugerencias = Exception('x');
      final c = _controller(repo);
      c.cambiarBusqueda('pizza');
      await tester.pump(const Duration(seconds: 1));
      expect(c.sugerencias, isEmpty);
      expect(c.errorResultados, isNull);
      expect(repo.v2.single['texto'], 'pizza');
      c.dispose();
    });
  });

  group('tarjeta', () {
    Future<void> pintar(WidgetTester tester, EstablecimientoPublicoModel e) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TarjetaEstablecimientoPublico(
                establecimiento: e,
                onTap: () {},
                mostrarCalificacion: true,
              ),
            ),
          ),
        );

    testWidgets('resultado v2: «★ 4,5 · 450 m» y la coincidencia real', (
      tester,
    ) async {
      await pintar(
        tester,
        _negocio(
          'a',
          nombre: 'El Rincón Sintético',
          distancia: 450,
          calificacion: const ResumenCalificacion(total: 28, promedio: 4.5),
          coincidencia: const CoincidenciaBusqueda(
            tipo: 'descripcion',
            texto: 'hamburguesas artesanales',
          ),
        ),
      );
      expect(find.text('El Rincón Sintético'), findsOneWidget);
      expect(find.text('★ 4,5 · 450 m'), findsOneWidget);
      expect(
        find.text('Coincidencia: hamburguesas artesanales'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('distancia-establecimiento')), findsNothing);
    });

    testWidgets('por categoría relacionada no dice «Coincidencia»', (
      tester,
    ) async {
      await pintar(
        tester,
        _negocio(
          'a',
          coincidencia: const CoincidenciaBusqueda(
            tipo: 'categoria_relacionada',
            texto: 'Comida rápida',
          ),
        ),
      );
      expect(find.text('Categoría relacionada: Comida rápida'), findsOneWidget);
      expect(find.textContaining('Coincidencia:'), findsNothing);
    });

    testWidgets('sin ubicación ni calificaciones no hay línea de datos', (
      tester,
    ) async {
      await pintar(
        tester,
        _negocio('a', coincidencia: const CoincidenciaBusqueda(tipo: 'nombre')),
      );
      expect(find.byKey(const Key('datos-resultado-busqueda')), findsNothing);
      expect(find.byKey(const Key('coincidencia-busqueda')), findsNothing);
      expect(find.textContaining(' m'), findsNothing);
    });

    testWidgets('solo distancia cuando no hay calificaciones', (tester) async {
      await pintar(
        tester,
        _negocio(
          'a',
          distancia: 1250,
          coincidencia: const CoincidenciaBusqueda(tipo: 'nombre'),
        ),
      );
      expect(find.text('1,3 km'), findsOneWidget);
    });

    testWidgets('la tarjeta anterior no cambia fuera del buscador v2', (
      tester,
    ) async {
      await pintar(tester, _negocio('a', distancia: 450));
      expect(find.byKey(const Key('datos-resultado-busqueda')), findsNothing);
      expect(
        find.byKey(const Key('distancia-establecimiento')),
        findsOneWidget,
      );
    });
  });

  group('pantalla Explorar', () {
    Future<ExplorarController> abrir(
      WidgetTester tester,
      _Repo repo, {
      bool v2 = true,
    }) async {
      final c = _controller(repo, v2: v2);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExplorarScreen(
              controller: c,
              cargarPromociones: () async => [],
            ),
          ),
        ),
      );
      await tester.pump();
      return c;
    }

    testWidgets('escribir, ver la coincidencia y limpiar', (tester) async {
      final repo = _Repo();
      final c = await abrir(tester, repo);
      await tester.enterText(
        find.byKey(const Key('buscador-establecimientos')),
        'hamburguesas',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('Resultado hamburguesas'), findsOneWidget);
      expect(find.text('Coincidencia: Hamburguesas'), findsOneWidget);
      await tester.tap(find.byKey(const Key('limpiar-busqueda')));
      await tester.pump();
      await tester.pump();
      expect(c.busqueda, isEmpty);
      expect(find.text('Resultado anterior'), findsOneWidget);
    });

    testWidgets('las sugerencias rellenan el campo y buscan', (tester) async {
      final repo = _Repo()
        ..respuestaSugerencias = const [
          SugerenciaBusqueda(texto: 'hamburguesa', tipo: 'termino'),
        ];
      await abrir(tester, repo);
      await tester.enterText(
        find.byKey(const Key('buscador-establecimientos')),
        'hambur',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const Key('sugerencias-busqueda')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sugerencia-hamburguesa')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final campo = tester.widget<TextField>(
        find.byKey(const Key('buscador-establecimientos')),
      );
      expect(campo.controller?.text, 'hamburguesa');
      expect(find.text('Resultado hamburguesa'), findsOneWidget);
      expect(find.byKey(const Key('sugerencias-busqueda')), findsNothing);
    });

    testWidgets('sin resultados y error de red', (tester) async {
      final repo = _Repo()..pagina = (_, _) => const [];
      final c = await abrir(tester, repo);
      await tester.enterText(
        find.byKey(const Key('buscador-establecimientos')),
        'xyzzyqq',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byKey(const Key('estado-sin-resultados')), findsOneWidget);
      expect(find.text('No encontramos coincidencias'), findsOneWidget);
      repo.errorV2 = Exception('sin red');
      await c.buscar();
      await tester.pump();
      expect(find.byKey(const Key('estado-error')), findsOneWidget);
    });

    testWidgets('con el flag apagado no hay sugerencias ni datos v2', (
      tester,
    ) async {
      final repo = _Repo()
        ..respuestaSugerencias = const [
          SugerenciaBusqueda(texto: 'hamburguesa', tipo: 'termino'),
        ];
      await abrir(tester, repo, v2: false);
      await tester.enterText(
        find.byKey(const Key('buscador-establecimientos')),
        'hambur',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(repo.pedidasSugerencias, isEmpty);
      expect(find.byKey(const Key('sugerencias-busqueda')), findsNothing);
      expect(find.text('Resultado anterior'), findsOneWidget);
      expect(find.byKey(const Key('coincidencia-busqueda')), findsNothing);
    });

    testWidgets(
      'sin la RPC v2 la pantalla sigue funcionando con el buscador anterior',
      (tester) async {
        final repo = _Repo()..errorV2 = const BusquedaV2NoDisponible('42883');
        await abrir(tester, repo);
        await tester.enterText(
          find.byKey(const Key('buscador-establecimientos')),
          'pizza',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.text('Resultado anterior'), findsOneWidget);
        expect(find.byKey(const Key('estado-error')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
