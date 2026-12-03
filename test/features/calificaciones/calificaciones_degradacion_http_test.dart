import 'dart:convert';
import 'dart:io';

import 'package:cercly/features/calificaciones/calificaciones_disponibilidad.dart';
import 'package:cercly/features/establecimientos/services/establecimiento_publico_service.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// PostgREST local mínimo: responde como un backend SIN la migración de
/// calificaciones (o con ella, si [conCalificaciones]).
class _PostgrestLocal {
  _PostgrestLocal({this.conCalificaciones = false, this.errorAjeno = false});

  final bool conCalificaciones;
  final bool errorAjeno;
  final selects = <String>[];
  late final HttpServer _servidor;

  String get url => 'http://127.0.0.1:${_servidor.port}';

  Future<void> iniciar() async {
    _servidor = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _servidor.listen((peticion) async {
      final ruta = peticion.uri.path;
      final select = peticion.uri.queryParameters['select'] ?? '';
      peticion.response.headers.contentType = ContentType.json;
      Object cuerpo;
      var estado = 200;
      if (ruta.endsWith('/rpc/buscar_establecimientos_cercanos')) {
        await utf8.decoder.bind(peticion).join();
        cuerpo = [
          {'id': _id, 'distancia_metros': 120.0, 'tiene_promociones': false},
        ];
      } else if (ruta.endsWith('/horarios_establecimiento')) {
        cuerpo = <Object>[];
      } else if (ruta.endsWith('/establecimientos')) {
        selects.add(select);
        if (errorAjeno) {
          estado = 500;
          cuerpo = {
            'code': 'XX000',
            'message': 'fallo interno',
            'details': null,
            'hint': null,
          };
        } else if (select.contains('resumen_calificaciones') &&
            !conCalificaciones) {
          estado = 400;
          cuerpo = {
            'code': 'PGRST200',
            'details': "Searched for a foreign key relationship between 'establecimientos' and 'resumen_calificaciones'",
            'hint': null,
            'message': 'Could not find a relationship between establecimientos and resumen_calificaciones in the schema cache',
          };
        } else {
          final fila = _fila(
            conResumen: select.contains('resumen_calificaciones'),
          );
          final unico = (peticion.headers.value('accept') ?? '').contains(
            'vnd.pgrst.object',
          );
          cuerpo = unico ? fila : [fila];
        }
      } else {
        estado = 404;
        cuerpo = {'code': 'PGRST205', 'message': 'no encontrado'};
      }
      peticion.response.statusCode = estado;
      peticion.response.write(jsonEncode(cuerpo));
      await peticion.response.close();
    });
  }

  Future<void> cerrar() => _servidor.close(force: true);
}

void main() {
  setUp(CalificacionesDisponibilidad.instancia.restablecer);
  tearDown(CalificacionesDisponibilidad.instancia.restablecer);

  group('listado sin la migración de calificaciones', () {
    late _PostgrestLocal backend;
    late EstablecimientoPublicoService servicio;

    Future<void> preparar({
      bool conCalificaciones = false,
      bool errorAjeno = false,
    }) async {
      backend = _PostgrestLocal(
        conCalificaciones: conCalificaciones,
        errorAjeno: errorAjeno,
      );
      await backend.iniciar();
      addTearDown(backend.cerrar);
      servicio = EstablecimientoPublicoService(
        supabase: SupabaseClient(backend.url, 'clave-publica-local'),
        incluirCalificaciones: true,
      );
    }

    test('sin ubicación: reintenta una vez sin embebido y no se cae', () async {
      await preparar();
      final resultado = await servicio.listar();
      expect(resultado.single.nombre, 'Negocio sintético');
      expect(resultado.single.calificacion, isNull);
      expect(backend.selects, hasLength(2));
      expect(backend.selects.first, contains('resumen_calificaciones'));
      expect(backend.selects.last, isNot(contains('resumen_calificaciones')));
      expect(CalificacionesDisponibilidad.instancia.disponible, isFalse);

      // El resto de la sesión ya no lo intenta.
      await servicio.listar();
      expect(backend.selects, hasLength(3));
      expect(backend.selects.last, isNot(contains('resumen_calificaciones')));
    });

    test('con ubicación (listado y mapa): los detalles se recuperan', () async {
      await preparar();
      final resultado = await servicio.buscarCercanos(
        latitud: 0.8116,
        longitud: -77.7172,
      );
      expect(resultado.single.distanciaMetros, 120);
      expect(backend.selects, hasLength(2));
      expect(CalificacionesDisponibilidad.instancia.disponible, isFalse);
    });

    test('detalle por id también se recupera', () async {
      await preparar();
      final detalle = await servicio.obtenerPorId(_id);
      expect(detalle?.id, _id);
      expect(backend.selects, hasLength(2));
    });

    test(
      'con la migración, el resumen embebido llega en una sola consulta',
      () async {
        await preparar(conCalificaciones: true);
        final resultado = await servicio.listar();
        expect(resultado.single.calificacion?.texto, '4,3 (3 calificaciones)');
        expect(backend.selects, hasLength(1));
        expect(CalificacionesDisponibilidad.instancia.disponible, isTrue);
      },
    );

    test(
      'un error ajeno a calificaciones no se oculta ni se reintenta',
      () async {
        await preparar(errorAjeno: true);
        await expectLater(
          servicio.listar(),
          throwsA(isA<PostgrestException>()),
        );
        expect(backend.selects, hasLength(1));
        expect(CalificacionesDisponibilidad.instancia.disponible, isTrue);
      },
    );
  });
}
