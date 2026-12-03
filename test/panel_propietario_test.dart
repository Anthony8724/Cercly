import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cercly/features/administracion/models/estadisticas_admin_model.dart';
import 'package:cercly/features/administracion/screens/estadisticas_administrador_screen.dart';
import 'package:cercly/features/administracion/services/estadisticas_administrador_service.dart';
import 'package:cercly/features/auth/screens/account_mode_selector.dart';
import 'package:cercly/features/auth/screens/auth_gate.dart';
import 'package:cercly/features/auth/services/account_capabilities.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/establecimientos/models/establecimiento_model.dart';
import 'package:cercly/features/promociones/models/promocion_model.dart';
import 'package:cercly/features/propietario/models/panel_propietario.dart';
import 'package:cercly/features/propietario/screens/panel_propietario_screen.dart';
import 'package:cercly/features/propietario/services/panel_propietario_repository.dart';
import 'package:cercly/sky/sky_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _cafe = _negocio('cafe', 'Café del Parque');

/// Estadísticas sintéticas de calificaciones (solo agregados).
class _Calificaciones implements CalificacionesGestionRepository {
  final pedidas = <String>[];

  @override
  Future<EstadisticasCalificacion> estadisticas(String id) async {
    pedidas.add(id);
    return EstadisticasCalificacion.desdeRpc({
      'total': 3,
      'promedio': 4.33,
      'distribucion': {'1': 0, '2': 0, '3': 0, '4': 2, '5': 1},
      'ultimos_30_dias': 1,
    });
  }

  @override
  Future<List<CalificacionAdmin>> listarAdmin(
    String id, {
    int limite = 50,
    int desplazamiento = 0,
  }) => throw StateError('el propietario no lista calificaciones individuales');

  @override
  Future<void> moderar(
    String id, {
    required bool excluir,
    required String motivo,
  }) => throw StateError('el propietario no modera');
}

final _panaderia = _negocio('pan', 'Panadería El Mirador', pendiente: true);

class _EstadisticasAdmin implements EstadisticasAdministradorService {
  final solicitudes = <(TipoIndicadorAdmin, int)>[];

  @override
  Future<EstadisticasResumenModel> obtenerResumen({
    int diasActivos = 30,
  }) async {
    const conteo = ConteoPorEstado(
      total: 1,
      pendientes: 0,
      aprobados: 1,
      rechazados: 0,
    );
    return EstadisticasResumenModel(
      generadoEn: DateTime.utc(2026, 11, 26),
      usuariosTotal: 1,
      propietariosTotal: 0,
      usuariosNormalesTotal: 0,
      usuariosActivos: 1,
      diasUsuarioActivo: diasActivos,
      establecimientos: conteo,
      solicitudes: conteo,
      promocionesTotal: 1,
      promocionesActivas: 1,
    );
  }

  @override
  Future<List<RegistroPeriodoModel>> obtenerRegistros({
    required DateTime desde,
    required DateTime hasta,
    GranularidadRegistros granularidad = GranularidadRegistros.dia,
  }) async => const [];

  @override
  Stream<List<DetalleEstadisticaItem>> streamDetalleIndicador(
    TipoIndicadorAdmin tipo, {
    int diasActivos = 30,
  }) => Stream.fromFuture(
    obtenerDetalleIndicador(tipo, diasActivos: diasActivos),
  );

  @override
  Future<List<DetalleEstadisticaItem>> obtenerDetalleIndicador(
    TipoIndicadorAdmin tipo, {
    int diasActivos = 30,
  }) async {
    solicitudes.add((tipo, diasActivos));
    return const [DetalleEstadisticaItem(titulo: 'Identidad sintética QA')];
  }
}

EstablecimientoModel _negocio(
  String id,
  String nombre, {
  bool pendiente = false,
}) => EstablecimientoModel(
  id: id,
  propietarioId: 'propietario',
  nombre: nombre,
  descripcion: '',
  categoriaId: 'comercio',
  direccion: 'Centro de Tulcán',
  latitud: 0,
  longitud: 0,
  telefonoPublico: '',
  zonaHoraria: 'America/Guayaquil',
  horario: {for (final dia in EstablecimientoModel.diasSemana) dia: []},
  publicable: !pendiente,
  verificado: !pendiente,
  estado: pendiente ? 'pendiente' : 'aprobado',
);

PlanComercial _plan(
  String codigo,
  String nombre,
  int precio,
  int dias,
  int cupos,
  String carrusel,
  String estadisticas,
) => PlanComercial.fromJson({
  'codigo': codigo,
  'nombre': nombre,
  'version': 1,
  'importe_centavos': precio,
  'moneda': 'USD',
  'dias': dias,
  'cupos': cupos,
  'carrusel': carrusel,
  'estadisticas': estadisticas,
  'permite_principal': codigo == 'premium',
  'difusion_interna_prevista': true,
});

final _catalogo = [
  _plan('impulso', 'Impulso', 400, 8, 1, 'rotacion', 'basicas'),
  _plan('estandar', 'Estándar', 800, 30, 6, 'sin_prioridad', 'por_promocion'),
  _plan('premium', 'Premium', 1500, 30, 9, 'prioritario', 'avanzadas'),
];

final _premium = ResumenComercial(
  derecho: DerechoComercial.fromJson({
    'plan': 'premium',
    'inicia_ec': '2026-11-25T17:00:00',
    'vence_ec': '2026-12-25T17:00:00',
    'disponibles': 8,
    'cupos': 9,
    'publicadas_vigentes': 1,
    'estadisticas': 'avanzadas',
  }),
  campanas: [
    CampanaVigente.fromJson({
      'promocion_id': 'cafe-sabado',
      'principal': true,
      'carrusel': 'prioritario',
    }),
  ],
);

class _Repo implements PanelPropietarioRepository {
  _Repo({this.permiteSimulacion = false, List<EstablecimientoModel>? lista})
    : lista = lista ?? [_cafe, _panaderia];

  @override
  final bool permiteSimulacion;
  final List<EstablecimientoModel> lista;
  final resumenes = <String, ResumenComercial>{};
  Object? fallo;
  final solicitudes = <(String, String, String)>[];
  final estadosConsultados = <String>[];

  @override
  Future<List<EstablecimientoModel>> negocios() async {
    if (fallo != null) throw fallo!;
    return lista;
  }

  @override
  Future<ResumenComercial> resumen(String negocioId) async =>
      resumenes[negocioId] ?? const ResumenComercial();

  @override
  Future<List<PromocionModel>> promociones(String negocioId) async =>
      negocioId == _cafe.id
      ? [
          PromocionModel(
            id: 'cafe-sabado',
            establecimientoId: negocioId,
            titulo: 'Desayuno de la casa',
            descripcion: '',
            fechaInicio: DateTime(2024),
            fechaFin: DateTime(2040),
            radioAlertaMetros: 100,
            activa: true,
          ),
        ]
      : [];

  @override
  Future<List<PlanComercial>> planes() async => _catalogo;

  @override
  Future<List<ProductoPlay>> productos() async => [
    for (final plan in _catalogo)
      ProductoPlay({
        'plan': plan.codigo,
        'version': plan.version,
        'producto': 'cercly_${plan.codigo}_${plan.dias}d',
      }),
  ];

  @override
  Future<MetricasNegocio> estadisticas(String negocioId) async => const {};

  @override
  Future<EstadisticasPatrocinio?> rendimientoPatrocinado(
    String negocioId,
  ) async => rendimiento[negocioId];

  final rendimiento = <String, EstadisticasPatrocinio>{};

  @override
  Future<void> prepararPrueba(
    String negocioId,
    String plan,
    String solicitud,
  ) async {
    solicitudes.add((negocioId, plan, solicitud));
    resumenes[negocioId] = ResumenComercial(
      compras: [
        CompraComercial.fromJson({
          'id': 'intencion-1',
          'plan': plan,
          'estado': 'pendiente',
        }),
      ],
    );
  }

  @override
  Future<CompraComercial> estadoCompra(
    CompraComercial compra,
    String negocioId,
  ) async {
    estadosConsultados.add(negocioId);
    return compra;
  }
}

Future<void> _abrir(
  WidgetTester tester,
  _Repo repo, {
  SkyEnvironment entorno = SkyEnvironment.dia,
  bool mostrarOfertas = false,
  _Calificaciones? calificaciones,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: const Key('captura-panel'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: skyTheme(SkyPalette.forEnvironment(entorno)),
        home: AccountModeScope(
          capabilities: _owner,
          selected: AccountMode.propietario,
          select: (_) async {},
          refresh: () async {},
          child: PanelPropietarioScreen(
            repository: repo,
            mostrarOfertas: mostrarOfertas,
            mostrarCalificaciones: calificaciones != null,
            calificacionesRepositorio: calificaciones,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String texto) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(texto)),
  );
  await tester.pumpAndSettle();
}

Future<void> _desplazar(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    285,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

const _owner = AccountCapabilities(
  role: 'propietario',
  owner: true,
  admin: false,
  superadmin: false,
);
const _user = AccountCapabilities(
  role: 'usuario',
  owner: false,
  admin: false,
  superadmin: false,
);
const _admin = AccountCapabilities(
  role: 'administrador',
  owner: false,
  admin: true,
  superadmin: false,
);
User _identidad(String uid) => User(
  id: uid,
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  createdAt: '2026-11-25',
);

void main() {
  test('la simulación exige una compilación local sin release', () {
    bool permiso(String url, {bool release = false, bool habilitada = true}) =>
        permiteSimulacionPropietario(
          habilitada: habilitada,
          release: release,
          backend: url,
        );
    expect(permiso('http://127.0.0.1:54321'), isTrue);
    expect(permiso('http://[::1]:54321'), isTrue);
    expect(permiso('http://localhost:54321', release: true), isFalse);
    expect(permiso('http://localhost:54321', habilitada: false), isFalse);
    expect(permiso('https://aimubazregckmjchnszf.supabase.co'), isFalse);
    expect(permiso('https://dlajxviqhkdcqnmczhvr.supabase.co'), isFalse);
    expect(permiso('https://localhost.ejemplo.invalid'), isFalse);
    expect(permiso('https://otro@localhost'), isFalse);
  });

  testWidgets('selección del negocio mantiene cupo y estado aislados', (
    tester,
  ) async {
    final repo = _Repo()..resumenes[_cafe.id] = _premium;
    await _abrir(tester, repo);
    expect(find.text('Café del Parque'), findsOneWidget);
    expect(find.text('Ficha verificada'), findsOneWidget);
    expect(find.text('Premium activo'), findsOneWidget);
    expect(find.text('8 de 9 cupos disponibles'), findsOneWidget);
    expect(
      find.text('Vencimiento · 25/12/2026, 17:00 (Ecuador)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cambiar establecimiento'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Panadería El Mirador'));
    await tester.pumpAndSettle();
    expect(find.text('Pendiente de aprobación'), findsOneWidget);
    expect(find.text('Plan gratuito'), findsOneWidget);
    expect(find.text('Premium activo'), findsNothing);
  });

  testWidgets('el período vencido muestra la fecha sin asignar cupos', (
    tester,
  ) async {
    final repo = _Repo(lista: [_cafe])
      ..resumenes[_cafe.id] = ResumenComercial(
        ultimoPeriodo: PeriodoComercial.fromJson({
          'plan': 'impulso',
          'estado': 'vencido',
          'vence_ec': '2026-11-24T17:00:00',
        }),
      );
    await _abrir(tester, repo);
    expect(find.text('Plan Impulso vencido'), findsOneWidget);
    expect(find.text('Venció el 24/11/2026, 17:00 (Ecuador)'), findsOneWidget);
    expect(find.textContaining('cupos disponibles'), findsNothing);
  });

  testWidgets('calificaciones en Estadísticas solo con su flag', (
    tester,
  ) async {
    await _abrir(tester, _Repo(lista: [_cafe]));
    await _tab(tester, 'Estadísticas');
    expect(find.byKey(const Key('estadisticas-calificaciones')), findsNothing);
    final calificaciones = _Calificaciones();
    await _abrir(tester, _Repo(lista: [_cafe]), calificaciones: calificaciones);
    await _tab(tester, 'Estadísticas');
    expect(find.text('★ 4,3 · 3 calificaciones'), findsOneWidget);
    expect(calificaciones.pedidas, [_cafe.id]);
  });

  testWidgets('productos y servicios solo aparecen con su flag', (
    tester,
  ) async {
    await _abrir(tester, _Repo(lista: [_cafe]));
    expect(find.byKey(const Key('gestionar-ofertas')), findsNothing);
    await _abrir(tester, _Repo(lista: [_cafe]), mostrarOfertas: true);
    await _desplazar(tester, find.byKey(const Key('gestionar-ofertas')));
    expect(find.text('Productos y servicios'), findsOneWidget);
  });

  testWidgets(
    'sin negocios hay acceso a la gestión existente y catálogo seguro',
    (tester) async {
      await _abrir(tester, _Repo(lista: []));
      expect(find.text('Aún no tienes establecimientos'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Mis establecimientos'),
        findsOneWidget,
      );
      await _tab(tester, 'Planes');
      expect(find.text('Planes comerciales'), findsOneWidget);
      expect(find.text('Preparar compra de prueba'), findsNothing);
    },
  );

  testWidgets(
    'los planes muestran precios y difusión prevista sin compras reales',
    (tester) async {
      await _abrir(tester, _Repo());
      await _tab(tester, 'Planes');
      await _desplazar(tester, find.text('USD 4 · 8 días'));
      expect(find.text('1 campaña de difusión prevista'), findsOneWidget);
      expect(find.text('No disponible todavía'), findsWidgets);
      await _desplazar(tester, find.text('USD 8 · 30 días'));
      expect(
        find.text('Sin prioridad en el carrusel de Inicio'),
        findsOneWidget,
      );
      await _desplazar(tester, find.text('USD 15 · 30 días'));
      expect(find.text('Hasta 9 promociones patrocinadas'), findsOneWidget);
      expect(find.text('Preparar compra de prueba'), findsNothing);
    },
  );

  testWidgets(
    'la intención de prueba se prepara, se recupera y no concede derecho',
    (tester) async {
      final repo = _Repo(permiteSimulacion: true, lista: [_cafe]);
      await _abrir(tester, repo);
      await _tab(tester, 'Planes');
      final cta = find.text('Preparar compra de prueba').first;
      await _desplazar(tester, cta);
      await tester.tap(cta);
      await tester.pumpAndSettle();
      expect(repo.solicitudes.single.$1, _cafe.id);
      expect(repo.solicitudes.single.$2, 'impulso');
      expect(repo.solicitudes.single.$3, matches(RegExp(r'^[a-f0-9-]{36}$')));
      expect(repo.resumenes[_cafe.id]!.derecho, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _abrir(tester, repo);
      await _tab(tester, 'Planes');
      await _desplazar(tester, find.text('Pendiente de verificación'));
      expect(find.text('Preparar compra de prueba'), findsNothing);
      await tester.tap(find.byTooltip('Consultar estado de Impulso'));
      await tester.pumpAndSettle();
      expect(repo.estadosConsultados, [_cafe.id]);
    },
  );

  testWidgets(
    'pérdida de conexión y sesión muestran mensajes y permiten reintentar',
    (tester) async {
      final repo = _Repo()..fallo = FalloPanel.conexion;
      await _abrir(tester, repo);
      expect(find.text(FalloPanel.conexion.mensaje), findsOneWidget);
      repo.fallo = FalloPanel.sesion;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text(FalloPanel.sesion.mensaje), findsOneWidget);
      repo.fallo = null;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Café del Parque'), findsOneWidget);
    },
  );

  testWidgets(
    'modo usuario, propietario y regreso comparten sesión; admin conserva ruta',
    (tester) async {
      final eventos = StreamController<User?>();
      addTearDown(eventos.close);
      SharedPreferences.setMockInitialValues({
        'cercly_modo_cuenta_owner': 'usuario',
      });
      final repo = _Repo();
      final consultas = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            authStateChanges: eventos.stream,
            cargarCapacidades: (id) async {
              consultas.add(id);
              return id == 'owner' ? _owner : _admin;
            },
            construirNavegacion: (_, destino) =>
                destino == DestinoCuenta.negocio
                ? PanelPropietarioScreen(repository: repo)
                : Scaffold(
                    body: Column(
                      children: [
                        Text(destino.name),
                        const AccountModeSelector(),
                      ],
                    ),
                  ),
          ),
        ),
      );
      eventos.add(_identidad('owner'));
      await tester.pumpAndSettle();
      expect(find.text('cuenta'), findsOneWidget);
      await tester.tap(find.byKey(const Key('selector-modos-cuenta')));
      await tester.pumpAndSettle();
      expect(find.text('Administración'), findsNothing);
      await tester.tap(find.text('Propietario'));
      await tester.pumpAndSettle();
      expect(find.text('Panel del propietario'), findsOneWidget);
      await _tab(tester, 'Planes');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Resumen comercial'), findsOneWidget);
      await tester.tap(find.byKey(const Key('selector-modos-cuenta')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuario'));
      await tester.pumpAndSettle();
      expect(find.text('cuenta'), findsOneWidget);
      expect(consultas.toSet(), {'owner'});
      eventos.add(_identidad('admin'));
      await tester.pumpAndSettle();
      expect(find.text('administrador'), findsOneWidget);
      expect(find.text('Café del Parque'), findsNothing);
    },
  );

  testWidgets('revocación en primer plano retira el modo y sus datos', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var actual = _owner;
    final repo = _Repo();
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          authStateChanges: Stream.value(_identidad('revocado')),
          intervaloRevalidacion: const Duration(seconds: 2),
          cargarCapacidades: (_) async => actual,
          construirNavegacion: (_, destino) => destino == DestinoCuenta.negocio
              ? PanelPropietarioScreen(repository: repo)
              : Text(destino.name),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Café del Parque'), findsOneWidget);
    await tester.tap(find.text('Cambiar establecimiento'));
    await tester.pumpAndSettle();
    expect(find.text('Selecciona un establecimiento'), findsOneWidget);
    actual = _user;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('cuenta'), findsOneWidget);
    expect(find.text('Café del Parque'), findsNothing);
    expect(find.text('Selecciona un establecimiento'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'la revocación cierra el detalle de estadísticas administrativas',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var actual = _admin;
      final estadisticas = _EstadisticasAdmin();
      await tester.pumpWidget(
        MaterialApp(
          home: AuthGate(
            authStateChanges: Stream.value(_identidad('estadisticas-admin')),
            intervaloRevalidacion: const Duration(seconds: 2),
            cargarCapacidades: (_) async => actual,
            construirNavegacion: (_, destino) =>
                destino == DestinoCuenta.administrador
                ? EstadisticasAdministradorScreen(service: estadisticas)
                : Text(destino.name),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuarios activos'));
      await tester.pumpAndSettle();
      expect(find.text('Identidad sintética QA'), findsOneWidget);
      expect(estadisticas.solicitudes, [
        (TipoIndicadorAdmin.usuariosActivos, 30),
      ]);

      actual = _user;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('cuenta'), findsOneWidget);
      expect(find.text('Identidad sintética QA'), findsNothing);
      expect(estadisticas.solicitudes, [
        (TipoIndicadorAdmin.usuariosActivos, 30),
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    '320 px, escala de texto 2, tema nocturno y etiquetas accesibles',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      try {
        final negocio = _negocio(
          'largo',
          'Cooperativa de pequeños productores del norte de Tulcán',
        );
        await _abrir(
          tester,
          _Repo(lista: [negocio, _cafe]),
          entorno: SkyEnvironment.noche,
        );
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Cambiar modo de Cercly'), findsOneWidget);
        expect(find.byTooltip('Actualizar panel'), findsOneWidget);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.context, isNotNull);
        await _tab(tester, 'Estadísticas');
        await _desplazar(tester, find.text('Visualizaciones de la ficha'));
        expect(find.text('Sin datos todavía'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'Premium presenta totales y superficies devueltos para el negocio',
    (tester) async {
      final repo = _Repo()
        ..resumenes[_cafe.id] = _premium
        ..rendimiento[_cafe.id] = EstadisticasPatrocinio.fromJson({
          'nivel': 'avanzadas',
          'impresiones': 2,
          'aperturas': 1,
          'superficies': [
            {'superficie': 'inicio', 'impresiones': 2, 'aperturas': 1},
          ],
          'dias': [
            {'dia': '2026-11-25', 'impresiones': 2, 'aperturas': 1},
          ],
        });
      await _abrir(tester, repo);
      await _tab(tester, 'Estadísticas');
      await _desplazar(tester, find.text('Por superficie'));
      expect(find.text('Impresiones válidas · 2'), findsOneWidget);
      expect(find.text('Aperturas de detalle · 1'), findsOneWidget);
      expect(find.text('Evolución diaria · Ecuador'), findsNothing);
    },
  );

  testWidgets('capturas de Inicio, estadísticas, catálogo y selector', (
    tester,
  ) async {
    final destino = Platform.environment['CERCLY_OWNER_CAPTURES'];
    if (destino == null) return;
    final font = Platform.environment['CERCLY_UI_FONT']!;
    await (FontLoader('Roboto')..addFont(
          Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
        ))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _Repo()..resumenes[_cafe.id] = _premium;
    await _abrir(tester, repo);
    await _captura(tester, destino, 'inicio');
    await tester.tap(find.byTooltip('Cambiar modo de Cercly'));
    await tester.pumpAndSettle();
    await _captura(tester, destino, 'modos');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cambiar establecimiento'));
    await tester.pumpAndSettle();
    await _captura(tester, destino, 'selector');
    await tester.tap(find.text('Café del Parque').last);
    await tester.pumpAndSettle();
    await _tab(tester, 'Promociones');
    await _captura(tester, destino, 'promociones');
    await _tab(tester, 'Estadísticas');
    await _captura(tester, destino, 'estadisticas');
    await _tab(tester, 'Planes');
    await _captura(tester, destino, 'planes');
    await _desplazar(tester, find.text('USD 15 · 30 días'));
    await _captura(tester, destino, 'planes-premium');
    await _abrir(
      tester,
      _Repo()..resumenes[_cafe.id] = _premium,
      entorno: SkyEnvironment.noche,
    );
    await _captura(tester, destino, 'inicio-noche');
  }, skip: Platform.environment['CERCLY_OWNER_CAPTURES'] == null);
}

Future<void> _captura(
  WidgetTester tester,
  String destino,
  String nombre,
) async {
  expect(tester.takeException(), isNull);
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('captura-panel')),
  );
  await tester.runAsync(() async {
    final imagen = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await imagen.toByteData(format: ui.ImageByteFormat.png);
    await Directory(destino).create(recursive: true);
    await File('$destino/$nombre.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    imagen.dispose();
  });
}
