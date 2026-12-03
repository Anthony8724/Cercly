import 'package:cercly/features/calificaciones/calificaciones_disponibilidad.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/categorias/models/categoria_model.dart';
import 'package:cercly/features/categorias/models/subcategoria_model.dart';
import 'package:cercly/features/categorias/services/categoria_publica_service.dart';
import 'package:cercly/features/establecimientos/models/establecimiento_publico_model.dart';
import 'package:cercly/features/establecimientos/models/turno_horario.dart';
import 'package:cercly/features/establecimientos/services/establecimiento_publico_service.dart';
import 'package:cercly/features/explorar/controllers/explorar_controller.dart';
import 'package:cercly/features/explorar/models/ubicacion_usuario.dart';
import 'package:cercly/features/explorar/screens/detalle_establecimiento_screen.dart';
import 'package:cercly/features/explorar/screens/mapa_establecimientos_screen.dart';
import 'package:cercly/features/explorar/services/ubicacion_service.dart';
import 'package:cercly/features/explorar/widgets/tarjeta_establecimiento_publico.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _id = 'aa000000-0000-0000-0000-000000000001';

Map<String, dynamic> _fila({bool conResumen = false}) => {
  'id': _id,
  'nombre': 'Negocio sintético',
  'descripcion': '',
  'direccion': 'Dirección sintética',
  'latitud': 0.8117,
  'longitud': -77.7171,
  'categorias': {
    'id': 'c1',
    'nombre': 'Restaurantes',
    'slug': 'r',
    'icono': '',
  },
  'fotos_establecimiento': <Object>[],
  'promociones': <Object>[],
  if (conResumen) 'resumen_calificaciones': {'total': 3, 'promedio': 4.33},
};

class _RepoSinRpc implements CalificacionRepository {
  int llamadas = 0;
  Never _falla() {
    llamadas++;
    throw CalificacionService.traducirError(
      const PostgrestException(
        message: 'Could not find the function public.mi_calificacion_establecimiento',
        code: 'PGRST202',
      ),
    );
  }

  @override
  Future<int?> miCalificacion(String id) async => _falla();
  @override
  Future<ResultadoCalificacion> calificar(String id, int e) async => _falla();
  @override
  Future<bool> eliminar(String id) async => _falla();
  @override
  Future<ResumenCalificacion?> resumen(String id) async => _falla();
}

class _ListadoVacio implements EstablecimientoCercanoRepository {
  @override
  Future<List<EstablecimientoPublicoModel>> listar({
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    String? busqueda,
    int limite = 20,
    int desplazamiento = 0,
  }) async => [];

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
  }) async => [];
}

class _Categorias implements CategoriaPublicaRepository {
  @override
  Future<List<CategoriaModel>> listarCategorias() async => [];
  @override
  Future<List<SubcategoriaModel>> listarSubcategorias(
    String categoriaId,
  ) async => [];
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
  }) async => const ResultadoUbicacion(estado: EstadoUbicacion.disponible);
}

void main() {
  setUp(CalificacionesDisponibilidad.instancia.restablecer);
  tearDown(CalificacionesDisponibilidad.instancia.restablecer);

  group('interfaz cuando el backend no tiene calificaciones', () {
    final modelo = EstablecimientoPublicoModel.fromSupabase(
      _fila(conResumen: true),
    );

    testWidgets('la tarjeta oculta el resumen al marcarse no disponible', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TarjetaEstablecimientoPublico(
              establecimiento: modelo,
              onTap: () {},
              mostrarCalificacion: true,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('resumen-calificacion')), findsOneWidget);
      CalificacionesDisponibilidad.instancia.marcarNoDisponible('prueba');
      await tester.pump();
      expect(find.byKey(const Key('resumen-calificacion')), findsNothing);
      expect(find.text('Negocio sintético'), findsOneWidget);
    });

    testWidgets('la ficha del mapa no muestra calificaciones', (tester) async {
      SharedPreferences.setMockInitialValues({});
      CalificacionesDisponibilidad.instancia.marcarNoDisponible('prueba');
      final controller =
          ExplorarController(
              categoriaService: _Categorias(),
              establecimientoService: _ListadoVacio(),
              ubicacionService: _Ubicacion(),
            )
            ..estadoUbicacion = EstadoUbicacion.disponible
            ..ubicacion = const UbicacionUsuario(
              latitud: 0.8116,
              longitud: -77.7172,
            )
            ..establecimientos = [modelo];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapaEstablecimientosScreen(
              controller: controller,
              mostrarTiles: false,
              mostrarCalificaciones: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(Key('marcador-$_id')));
      await tester.pumpAndSettle();
      expect(find.text('Negocio sintético'), findsWidgets);
      expect(find.byKey(const Key('resumen-calificacion')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });

    testWidgets(
      'el detalle oculta la sección si falta la RPC y sigue funcionando',
      (tester) async {
        final repo = _RepoSinRpc();
        await tester.pumpWidget(
          MaterialApp(
            home: DetalleEstablecimientoScreen(
              establecimiento: modelo,
              mostrarTilesRuta: false,
              cargarHorario: (_) async => <String, List<TurnoHorario>>{},
              estaAutenticado: () => true,
              usuarioActualId: () => 'bb000000-0000-0000-0000-000000000002',
              mostrarCalificaciones: true,
              calificacionRepository: repo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(repo.llamadas, 1);
        expect(CalificacionesDisponibilidad.instancia.disponible, isFalse);
        expect(find.byKey(const Key('seccion-calificaciones')), findsNothing);
        expect(find.text('Negocio sintético'), findsOneWidget);
        expect(find.byKey(const Key('boton-como-llegar')), findsOneWidget);
        expect(find.textContaining('no están disponibles'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
