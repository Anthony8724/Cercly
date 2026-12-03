import 'dart:math' as math;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/promocion_destacada_model.dart';

abstract interface class PromocionesCercanasRepository {
  Future<List<PromocionDestacadaModel>> listarCercanas({
    required double latitudUsuario,
    required double longitudUsuario,
    int radioUsuarioMetros = 500,
  });
}

class DiagnosticoPromocionesCercanas {
  const DiagnosticoPromocionesCercanas({
    required this.promocionesVigentes,
    required this.promocionesEnRadio,
  });

  final int promocionesVigentes;
  final List<PromocionDestacadaModel> promocionesEnRadio;
}

abstract interface class PromocionesCercanasDiagnosticoRepository {
  Future<DiagnosticoPromocionesCercanas> diagnosticarCercanas({
    required double latitudUsuario,
    required double longitudUsuario,
    required int radioUsuarioMetros,
  });
}

class PromocionPublicaService
    implements
        PromocionesCercanasRepository,
        PromocionesCercanasDiagnosticoRepository {
  PromocionPublicaService({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  static const String bucketPromociones = 'promociones-imagenes';
  static const double radioTierraMetros = 6371000;

  final SupabaseClient _supabase;

  static const String _columnasPublicas = '''
    id,
    titulo,
    descripcion,
    imagen_ruta_storage,
    fecha_inicio,
    fecha_fin,
    radio_alerta_metros,
    activa,
    establecimientos!inner(
      id,
      nombre,
      categoria_id,
      latitud,
      longitud,
      estado,
      categorias!inner(
        nombre
      )
    )
  ''';

  Future<List<PromocionDestacadaModel>> listarVigentes({
    String? categoriaId,
    String? ciudad,
    String? provincia,
    double? latitudUsuario,
    double? longitudUsuario,
    double? radioMaximoMetros,
    bool resolverImagenes = true,
  }) async {
    _validarUbicacion(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
      radioMaximoMetros: radioMaximoMetros,
    );

    final ahora = DateTime.now().toUtc().toIso8601String();

    var consulta = _supabase
        .from('promociones')
        .select(_columnasPublicas)
        .eq('activa', true)
        .lte('fecha_inicio', ahora)
        .gte('fecha_fin', ahora)
        .eq('establecimientos.estado', 'aprobado')
        .eq('establecimientos.publicable', true);

    final categoria = categoriaId?.trim();

    if (categoria != null && categoria.isNotEmpty) {
      consulta = consulta.eq('establecimientos.categoria_id', categoria);
    }

    final ciudadFiltrada = ciudad?.trim();
    if (ciudadFiltrada != null && ciudadFiltrada.isNotEmpty) {
      consulta = consulta.ilike('establecimientos.ciudad', ciudadFiltrada);
    }

    final provinciaFiltrada = provincia?.trim();
    if (provinciaFiltrada != null && provinciaFiltrada.isNotEmpty) {
      consulta = consulta.ilike(
        'establecimientos.provincia',
        provinciaFiltrada,
      );
    }

    final respuesta = await consulta.order('fecha_fin');

    final filas = List<Map<String, dynamic>>.from(respuesta)
        .where((fila) {
          final establecimiento = fila['establecimientos'];
          if (establecimiento is! Map) return false;
          final latitud = establecimiento['latitud'];
          final longitud = establecimiento['longitud'];
          if (latitud is! num || longitud is! num) return false;
          return latitud.toDouble().isFinite && longitud.toDouble().isFinite;
        })
        .toList(growable: false);

    // Descartar filas fuera del radio antes de pedir URLs firmadas a Storage.
    // Se mantiene el filtro preciso, por lo que no cambia el resultado publico.
    final filasEnRadio = radioMaximoMetros == null
        ? filas
        : filas
              .where((fila) {
                final negocio =
                    fila['establecimientos'] as Map<String, dynamic>;
                final distancia = calcularDistanciaMetros(
                  latitudOrigen: latitudUsuario!,
                  longitudOrigen: longitudUsuario!,
                  latitudDestino: (negocio['latitud'] as num).toDouble(),
                  longitudDestino: (negocio['longitud'] as num).toDouble(),
                );
                return distancia <= radioMaximoMetros;
              })
              .toList(growable: false);

    final promociones = await Future.wait(
      filasEnRadio.map(
        (fila) => _convertirPromocion(
          fila,
          latitudUsuario: latitudUsuario,
          longitudUsuario: longitudUsuario,
          resolverImagen: resolverImagenes,
        ),
      ),
    );

    final resultado = promociones;

    if (latitudUsuario != null && longitudUsuario != null) {
      resultado.sort((primera, segunda) {
        return (primera.distanciaMetros ?? double.infinity).compareTo(
          segunda.distanciaMetros ?? double.infinity,
        );
      });
    } else {
      resultado.sort((primera, segunda) {
        return primera.fechaFin.compareTo(segunda.fechaFin);
      });
    }

    return resultado;
  }

  @override
  Future<List<PromocionDestacadaModel>> listarCercanas({
    required double latitudUsuario,
    required double longitudUsuario,
    int radioUsuarioMetros = 500,
  }) async {
    final resultado = await diagnosticarCercanas(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
      radioUsuarioMetros: radioUsuarioMetros,
    );
    return resultado.promocionesEnRadio;
  }

  @override
  Future<DiagnosticoPromocionesCercanas> diagnosticarCercanas({
    required double latitudUsuario,
    required double longitudUsuario,
    required int radioUsuarioMetros,
  }) async {
    if (radioUsuarioMetros <= 0) {
      throw ArgumentError.value(radioUsuarioMetros, 'radioUsuarioMetros');
    }

    final promociones = await listarVigentes(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
      resolverImagenes: false,
    );

    final enRadio = promociones
        .where((promocion) {
          final distancia = promocion.distanciaMetros;

          final radioEfectivo = math.min(
            promocion.radioAlertaMetros,
            radioUsuarioMetros,
          );
          return distancia != null && distancia <= radioEfectivo;
        })
        .toList(growable: false);
    return DiagnosticoPromocionesCercanas(
      promocionesVigentes: promociones.length,
      promocionesEnRadio: enRadio,
    );
  }

  Future<PromocionDestacadaModel?> obtenerPorId(
    String promocionId, {
    double? latitudUsuario,
    double? longitudUsuario,
  }) async {
    final id = promocionId.trim();

    if (id.isEmpty) {
      throw ArgumentError('El identificador de la promoción es obligatorio.');
    }

    _validarUbicacion(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
    );

    final ahora = DateTime.now().toUtc().toIso8601String();

    final respuesta = await _supabase
        .from('promociones')
        .select(_columnasPublicas)
        .eq('id', id)
        .eq('activa', true)
        .lte('fecha_inicio', ahora)
        .gte('fecha_fin', ahora)
        .eq('establecimientos.estado', 'aprobado')
        .eq('establecimientos.publicable', true)
        .maybeSingle();

    if (respuesta == null) {
      return null;
    }

    return _convertirPromocion(
      respuesta,
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
    );
  }

  Future<PromocionDestacadaModel> _convertirPromocion(
    Map<String, dynamic> datos, {
    double? latitudUsuario,
    double? longitudUsuario,
    bool resolverImagen = true,
  }) async {
    final promocion = PromocionDestacadaModel.fromSupabase(datos);

    String? urlImagen;

    final ruta = promocion.imagenRutaStorage;

    if (resolverImagen && ruta != null && ruta.isNotEmpty) {
      urlImagen = await crearUrlTemporal(ruta);
    }

    double? distanciaMetros;

    if (latitudUsuario != null && longitudUsuario != null) {
      distanciaMetros = calcularDistanciaMetros(
        latitudOrigen: latitudUsuario,
        longitudOrigen: longitudUsuario,
        latitudDestino: promocion.latitud,
        longitudDestino: promocion.longitud,
      );
    }

    return promocion.copiarCon(
      urlImagen: urlImagen,
      distanciaMetros: distanciaMetros,
    );
  }

  Future<String?> crearUrlTemporal(String ruta, {int segundos = 3600}) async {
    try {
      return await _supabase.storage
          .from(bucketPromociones)
          .createSignedUrl(ruta, segundos);
    } catch (_) {
      return null;
    }
  }

  double calcularDistanciaMetros({
    required double latitudOrigen,
    required double longitudOrigen,
    required double latitudDestino,
    required double longitudDestino,
  }) {
    _validarCoordenada(latitud: latitudOrigen, longitud: longitudOrigen);

    _validarCoordenada(latitud: latitudDestino, longitud: longitudDestino);

    final latitud1 = _gradosARadianes(latitudOrigen);
    final latitud2 = _gradosARadianes(latitudDestino);

    final diferenciaLatitud = _gradosARadianes(latitudDestino - latitudOrigen);

    final diferenciaLongitud = _gradosARadianes(
      longitudDestino - longitudOrigen,
    );

    final a =
        math.sin(diferenciaLatitud / 2) * math.sin(diferenciaLatitud / 2) +
        math.cos(latitud1) *
            math.cos(latitud2) *
            math.sin(diferenciaLongitud / 2) *
            math.sin(diferenciaLongitud / 2);

    final valorSeguro = a.clamp(0.0, 1.0).toDouble();

    final angulo =
        2 * math.atan2(math.sqrt(valorSeguro), math.sqrt(1 - valorSeguro));

    return radioTierraMetros * angulo;
  }

  void _validarUbicacion({
    required double? latitudUsuario,
    required double? longitudUsuario,
    double? radioMaximoMetros,
  }) {
    final tieneLatitud = latitudUsuario != null;
    final tieneLongitud = longitudUsuario != null;

    if (tieneLatitud != tieneLongitud) {
      throw ArgumentError('La latitud y la longitud deben enviarse juntas.');
    }

    if (latitudUsuario != null && longitudUsuario != null) {
      _validarCoordenada(latitud: latitudUsuario, longitud: longitudUsuario);
    }

    if (radioMaximoMetros != null) {
      if (!tieneLatitud || !tieneLongitud) {
        throw ArgumentError(
          'Para aplicar un radio debes indicar la ubicación.',
        );
      }

      if (radioMaximoMetros <= 0) {
        throw ArgumentError('El radio máximo debe ser mayor que cero.');
      }
    }
  }

  void _validarCoordenada({required double latitud, required double longitud}) {
    if (!latitud.isFinite || latitud < -90 || latitud > 90) {
      throw ArgumentError('La latitud debe estar entre -90 y 90.');
    }

    if (!longitud.isFinite || longitud < -180 || longitud > 180) {
      throw ArgumentError('La longitud debe estar entre -180 y 180.');
    }
  }

  double _gradosARadianes(double grados) {
    return grados * math.pi / 180;
  }
}
