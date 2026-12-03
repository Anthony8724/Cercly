import 'dart:async';
import 'dart:io';

import 'package:cercly/config/calificaciones_options.dart';
import 'package:cercly/features/calificaciones/models/calificacion_models.dart';
import 'package:cercly/features/calificaciones/services/calificacion_service.dart';
import 'package:cercly/features/establecimientos/models/establecimiento_publico_model.dart';
import 'package:cercly/features/establecimientos/services/establecimiento_publico_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _id = 'aa000000-0000-0000-0000-000000000001';

void main() {
  group('flag y consulta embebida', () {
    test('el flag está apagado por defecto', () {
      expect(CalificacionesOptions.habilitadas, isFalse);
      expect(
        EstablecimientoPublicoService(
          supabase: SupabaseClient('http://127.0.0.1:1', 'clave-publica-local'),
        ).incluirCalificaciones,
        isFalse,
      );
    });

    test('con el flag apagado la consulta no menciona el resumen', () {
      final columnas = EstablecimientoPublicoService.columnasPublicas(
        incluirCalificaciones: false,
      );
      expect(columnas, isNot(contains('resumen_calificaciones')));
    });

    test('con el flag encendido embebe solo columnas públicas del resumen', () {
      final columnas = EstablecimientoPublicoService.columnasPublicas(
        incluirCalificaciones: true,
      );
      final embebido = RegExp(r'resumen_calificaciones\(([^)]*)\)')
          .firstMatch(columnas);
      expect(embebido, isNotNull);
      final pedidas = embebido!.group(1)!.split(',').map((c) => c.trim());
      const publicas = {
        'establecimiento_id',
        'total',
        'promedio',
        'actualizado_en',
      };
      expect(pedidas, everyElement(isIn(publicas)));
      expect(columnas, isNot(contains('estrellas_')));
      expect(columnas, isNot(contains('suma')));
    });
  });

  group('modelo', () {
    Map<String, dynamic> fila(Object? resumen) => {
      'id': _id,
      'nombre': 'Negocio sintético',
      'direccion': 'Dirección sintética',
      'latitud': 0.81,
      'longitud': -77.71,
      'categorias': {'id': 'c1', 'nombre': 'Restaurantes'},
      'propietario_id': 'bb000000-0000-0000-0000-000000000001',
      'resumen_calificaciones': resumen,
    };

    test('lee el resumen embebido como objeto o como lista', () {
      for (final datos in [
        {'total': 28, 'promedio': 4.64},
        [
          {'total': 28, 'promedio': '4.64'},
        ],
      ]) {
        final modelo = EstablecimientoPublicoModel.fromSupabase(fila(datos));
        expect(modelo.calificacion?.total, 28);
        expect(modelo.calificacion?.texto, '4,6 (28 calificaciones)');
      }
    });

    test(
      'sin fila, lista vacía o total cero significa «Sin calificaciones»',
      () {
        for (final datos in <Object?>[
          null,
          const <Object>[],
          {'total': 0, 'promedio': null},
        ]) {
          expect(
            EstablecimientoPublicoModel.fromSupabase(fila(datos)).calificacion,
            isNull,
          );
        }
      },
    );

    test('formato con coma decimal y singular', () {
      expect(
        const ResumenCalificacion(total: 1, promedio: 5).texto,
        '5,0 (1 calificación)',
      );
      expect(
        const ResumenCalificacion(total: 28, promedio: 4.55).etiquetaAccesible,
        contains('de 5, 28 calificaciones'),
      );
    });

    test('copiarCon conserva el resumen y el propietario', () {
      final modelo = EstablecimientoPublicoModel.fromSupabase(
        fila({'total': 3, 'promedio': 4}),
      ).copiarCon(distanciaMetros: 100);
      expect(modelo.calificacion?.total, 3);
      expect(modelo.propietarioId, 'bb000000-0000-0000-0000-000000000001');
    });
  });

  group('repositorio', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    late Object? Function(String) respuesta;

    CalificacionService servicio({Object? error}) => CalificacionService(
      ejecutarRpc: (funcion, parametros) async {
        llamadas.add((funcion, parametros));
        if (error != null) throw error;
        return respuesta(funcion);
      },
      leerResumen: (id) async => {'total': 4, 'promedio': 3.75},
    );

    setUp(() {
      llamadas = [];
      respuesta = (_) => null;
    });

    test('calificar envía la RPC con id y estrellas', () async {
      respuesta = (_) => {
        'estrellas': 4,
        'nueva': true,
        'total': 3,
        'promedio': 4.33,
      };
      final resultado = await servicio().calificar(' $_id ', 4);
      expect(llamadas.single.$1, 'calificar_establecimiento');
      expect(llamadas.single.$2, {
        'p_establecimiento_id': _id,
        'p_estrellas': 4,
      });
      expect(resultado.nueva, isTrue);
      expect(resultado.resumen?.texto, '4,3 (3 calificaciones)');
    });

    test('rechaza 0 y 6 estrellas sin llamar al servidor', () async {
      for (final valor in [0, 6]) {
        await expectLater(
          servicio().calificar(_id, valor),
          throwsA(isA<CalificacionException>()),
        );
      }
      expect(llamadas, isEmpty);
    });

    test('mi calificación, eliminación y resumen', () async {
      respuesta = (f) => f == 'mi_calificacion_establecimiento' ? 5 : true;
      final s = servicio();
      expect(await s.miCalificacion(_id), 5);
      expect(await s.eliminar(_id), isTrue);
      expect((await s.resumen(_id))?.texto, '3,8 (4 calificaciones)');
      expect(llamadas.map((l) => l.$1), [
        'mi_calificacion_establecimiento',
        'eliminar_mi_calificacion',
      ]);
    });

    test('sin calificación propia devuelve null', () async {
      expect(await servicio().miCalificacion(_id), isNull);
    });

    final casos = <String, String>{
      '42501': CalificacionService.mensajeAdministra,
      'P0002': CalificacionService.mensajeNoDisponible,
      '54000': CalificacionService.mensajeLimiteDiario,
      '28000': CalificacionService.mensajeSesion,
      '22023': CalificacionService.mensajeRango,
      '22P02': CalificacionService.mensajeRango,
    };
    for (final caso in casos.entries) {
      test('traduce el código ${caso.key} a un mensaje claro', () async {
        final error = PostgrestException(
          message: 'texto técnico interno',
          code: caso.key,
        );
        await expectLater(
          servicio(error: error).calificar(_id, 3),
          throwsA(
            isA<CalificacionException>()
                .having((e) => e.mensaje, 'mensaje', caso.value)
                .having((e) => e.codigo, 'codigo', caso.key),
          ),
        );
      });
    }

    test('un código desconocido nunca muestra el texto técnico', () async {
      await expectLater(
        servicio(
          error: const PostgrestException(message: 'relation x', code: 'XX000'),
        ).calificar(_id, 3),
        throwsA(
          isA<CalificacionException>().having(
            (e) => e.mensaje,
            'mensaje',
            isNot(contains('relation')),
          ),
        ),
      );
    });

    test('la sesión vencida se marca para volver a iniciar sesión', () async {
      await expectLater(
        servicio(
          error: const PostgrestException(message: 'x', code: '28000'),
        ).calificar(_id, 3),
        throwsA(
          isA<CalificacionException>().having(
            (e) => e.requiereSesion,
            'requiereSesion',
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
          servicio(error: error).calificar(_id, 3),
          throwsA(
            isA<CalificacionException>().having(
              (e) => e.mensaje,
              'mensaje',
              contains('conexión'),
            ),
          ),
        );
      }
    });
  });
}
