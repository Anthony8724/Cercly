import 'dart:math' as math;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../config/calificaciones_options.dart';
import '../../busqueda/models/busqueda_models.dart';
import '../../busqueda/services/busqueda_v2_repository.dart';
import '../../calificaciones/calificaciones_disponibilidad.dart';
import '../../calificaciones/models/calificacion_models.dart';
import '../models/establecimiento_publico_model.dart';
import '../models/turno_horario.dart';
import 'estado_horario_service.dart';

typedef EjecutarRpcCercanos = Future<List<Map<String, dynamic>>> Function(
  Map<String, dynamic> parametros,
);

typedef EjecutarRpcBusqueda = Future<List<Map<String, dynamic>>> Function(
  String funcion,
  Map<String, dynamic> parametros,
);

typedef CargarDetallesPublicos = Future<List<Map<String, dynamic>>> Function(
  List<String> ids,
);

typedef CargarHorariosPublicos = Future<List<Map<String, dynamic>>> Function(
  List<String> ids,
);

abstract interface class EstablecimientoCercanoRepository {
  Future<List<EstablecimientoPublicoModel>> listar({
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    String? busqueda,
    int limite = 20,
    int desplazamiento = 0,
  });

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
  });
}

class EstablecimientoPublicoService
    implements EstablecimientoCercanoRepository, BusquedaV2Repository {
  EstablecimientoPublicoService({
    SupabaseClient? supabase,
    this._ejecutarRpcCercanos,
    this._cargarDetallesPublicos,
    this._cargarHorariosPublicos,
    this._ejecutarRpcBusqueda,
    this._estadoHorarioService = const EstadoHorarioService(),
    this.incluirCalificaciones = CalificacionesOptions.habilitadas,
  }) : _supabase = supabase ?? Supabase.instance.client;

  /// Embebe el resumen de calificaciones en la misma consulta (sin N+1).
  /// Apagado mientras el backend no tenga `resumen_calificaciones`.
  final bool incluirCalificaciones;

  static const String bucketEstablecimientos = 'establecimientos-imagenes';
  static const String bucketPromociones = 'promociones-imagenes';
  static const double radioTierraMetros = 6371000;

  final SupabaseClient _supabase;
  final EjecutarRpcCercanos? _ejecutarRpcCercanos;
  final CargarDetallesPublicos? _cargarDetallesPublicos;
  final CargarHorariosPublicos? _cargarHorariosPublicos;
  final EjecutarRpcBusqueda? _ejecutarRpcBusqueda;
  final EstadoHorarioService _estadoHorarioService;

  static const String _columnasPublicas = '''
    id,
    nombre,
    descripcion,
    direccion,
    latitud,
    longitud,
    telefono_publico,
    zona_horaria,
    ciudad,
    provincia,
    pais_codigo,
    fuente,
    estado_reclamo,
    propietario_id,
    categorias!inner(
      id,
      nombre,
      slug,
      icono
    ),
    fotos_establecimiento(
      id,
      ruta_storage,
      es_portada,
      orden
    ),
    promociones(
      id,
      titulo,
      descripcion,
      imagen_ruta_storage,
      fecha_inicio,
      fecha_fin,
      radio_alerta_metros,
      activa
    )
  ''';

  /// Recurso embebido 1:1 (la clave primaria del resumen es la FK al
  /// establecimiento). Solo columnas con grant de lectura para clientes.
  static const String columnasCalificaciones =
      ',resumen_calificaciones(total,promedio)';

  /// Columnas públicas, con o sin el resumen de calificaciones.
  static String columnasPublicas({required bool incluirCalificaciones}) =>
      incluirCalificaciones
      ? '$_columnasPublicas$columnasCalificaciones'
      : _columnasPublicas;

  bool get _incluirResumen =>
      incluirCalificaciones &&
      CalificacionesDisponibilidad.instancia.disponible;

  /// Ejecuta un select de fichas públicas con el resumen embebido si procede.
  /// Si el backend no tiene la relación (sin la migración de calificaciones),
  /// repite la consulta una sola vez sin el embebido y oculta las
  /// calificaciones el resto de la sesión: el listado nunca cae por ellas.
  Future<T> _consultarFichas<T>(
    Future<T> Function(String columnas) consulta,
  ) async {
    final incluir = _incluirResumen;
    try {
      return await consulta(columnasPublicas(incluirCalificaciones: incluir));
    } on PostgrestException catch (error) {
      final codigo = CalificacionesDisponibilidad.codigoDe(
        codigo: error.code,
        mensaje: error.message,
      );
      if (!incluir || !CalificacionesDisponibilidad.esFaltaDeEsquema(codigo)) {
        rethrow;
      }
      CalificacionesDisponibilidad.instancia.marcarNoDisponible(
        'select de establecimientos',
        codigo: codigo,
      );
      return consulta(columnasPublicas(incluirCalificaciones: false));
    }
  }

  @override
  Future<List<EstablecimientoPublicoModel>> listar({
    String? categoriaId,
    List<String>? categoriasIds,
    double? latitudUsuario,
    double? longitudUsuario,
    double? radioMaximoMetros,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    String? busqueda,
    int limite = 20,
    int desplazamiento = 0,
    bool resolverImagenes = true,
  }) async {
    _validarUbicacion(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
      radioMaximoMetros: radioMaximoMetros,
    );

    if (latitudUsuario != null && longitudUsuario != null) {
      return buscarCercanos(
        latitud: latitudUsuario,
        longitud: longitudUsuario,
        radioMetros: radioMaximoMetros?.round() ?? 5000,
        categoriaId: categoriaId,
        subcategoriaIds: subcategoriaIds,
        soloPromociones: soloPromociones,
        busqueda: busqueda,
        limite: limite,
        desplazamiento: desplazamiento,
      );
    }

    final categoria = categoriaId?.trim();
    final respuesta = await _consultarFichas((columnas) {
      var consulta = _supabase
          .from('establecimientos')
          .select(columnas)
          .eq('estado', 'aprobado')
          .eq('publicable', true);

      if (categoria != null && categoria.isNotEmpty) {
        consulta = consulta.eq('categoria_id', categoria);
      }
      if (categoriasIds != null && categoriasIds.isNotEmpty) {
        consulta = consulta.inFilter('categoria_id', categoriasIds.toList());
      }

      return consulta
          .order('nombre')
          .range(desplazamiento, desplazamiento + limite - 1);
    });
    var filas = List<Map<String, dynamic>>.from(respuesta)
        .where(_tieneCoordenadasValidas)
        .toList(growable: false);
    if (subcategoriaIds != null &&
        subcategoriaIds.isNotEmpty &&
        filas.isNotEmpty) {
      final links = await _supabase
          .from('establecimiento_categorias')
          .select('establecimiento_id')
          .inFilter('subcategoria_id', subcategoriaIds);
      final ids = List<Map<String, dynamic>>.from(links)
          .map((link) => link['establecimiento_id'] as String)
          .toSet();
      filas = filas
          .where((row) => ids.contains(row['id']))
          .toList(growable: false);
    }

    final termino = _normalizarBusqueda(busqueda);
    final establecimientos = await Future.wait(
      filas.map(
        (fila) => _convertirEstablecimiento(
          fila,
          latitudUsuario: latitudUsuario,
          longitudUsuario: longitudUsuario,
          resolverImagenes: resolverImagenes,
        ),
      ),
    );

    final resultado = establecimientos.where((establecimiento) {
      if (radioMaximoMetros != null) {
        final distancia = establecimiento.distanciaMetros;
        if (distancia == null || distancia > radioMaximoMetros) {
          return false;
        }
      }

      if (termino == null) {
        return !soloPromociones || establecimiento.tienePromociones;
      }

      final coincideBusqueda =
          _normalizarTexto(establecimiento.nombre).contains(termino) ||
          _normalizarTexto(establecimiento.categoria.nombre).contains(termino);
      return coincideBusqueda &&
          (!soloPromociones || establecimiento.tienePromociones);
    }).toList();

    if (latitudUsuario != null && longitudUsuario != null) {
      resultado.sort((primero, segundo) {
        return (primero.distanciaMetros ?? double.infinity).compareTo(
          segundo.distanciaMetros ?? double.infinity,
        );
      });
    } else {
      resultado.sort((primero, segundo) {
        return primero.nombre.toLowerCase().compareTo(
          segundo.nombre.toLowerCase(),
        );
      });
    }

    return resultado;
  }

  Future<List<EstablecimientoPublicoModel>> listarCandidatosRecomendacion({
    Set<String> categoriasIds = const {},
    bool incluirPromociones = false,
  }) => listar(
    categoriasIds: incluirPromociones || categoriasIds.isEmpty
        ? null
        : categoriasIds.toList(),
    limite: 100,
    resolverImagenes: false,
  );

  static bool _tieneCoordenadasValidas(Map<String, dynamic> row) {
    final lat = row['latitud'];
    final lon = row['longitud'];
    if (lat is! num || lon is! num) return false;
    final latitude = lat.toDouble();
    final longitude = lon.toDouble();
    return latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;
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
    _validarCoordenada(latitud: latitud, longitud: longitud);

    if (radioMetros < 1 || radioMetros > 50000) {
      throw ArgumentError('El radio debe estar entre 1 y 50000 metros.');
    }
    if (limite < 1 || limite > 100) {
      throw ArgumentError('El límite debe estar entre 1 y 100.');
    }
    if (desplazamiento < 0) {
      throw ArgumentError('El desplazamiento no puede ser negativo.');
    }

    final categoria = categoriaId?.trim();
    final subcategorias = subcategoriaIds
        ?.map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    final terminoBusqueda = busqueda?.trim();

    final parametros = <String, dynamic>{
      'p_latitud': latitud,
      'p_longitud': longitud,
      'p_radio_metros': radioMetros,
      'p_categoria_id': categoria == null || categoria.isEmpty
          ? null
          : categoria,
      'p_subcategoria_ids': subcategorias == null || subcategorias.isEmpty
          ? null
          : subcategorias,
      'p_solo_promociones': soloPromociones,
      'p_busqueda': terminoBusqueda == null || terminoBusqueda.isEmpty
          ? null
          : terminoBusqueda,
      'p_limite': limite,
      'p_desplazamiento': desplazamiento,
    };

    final filasRpc = _ejecutarRpcCercanos == null
        ? List<Map<String, dynamic>>.from(
            await _supabase.rpc(
              'buscar_establecimientos_cercanos',
              params: parametros,
            ),
          )
        : await _ejecutarRpcCercanos(parametros);

    if (filasRpc.isEmpty) {
      return const <EstablecimientoPublicoModel>[];
    }

    final ids = filasRpc.map((fila) => fila['id'] as String).toList();
    final detallesPorId = await _detallesPorIds(ids);

    return filasRpc
        .map((filaRpc) {
          final id = filaRpc['id'] as String;
          final detalle = detallesPorId[id];

          if (detalle == null) return null;

          return detalle.copiarCon(
            distanciaMetros: (filaRpc['distancia_metros'] as num).toDouble(),
            tienePromocionesRpc: filaRpc['tiene_promociones'] as bool? ?? false,
          );
        })
        .whereType<EstablecimientoPublicoModel>()
        .toList(growable: false);
  }

  /// Fichas públicas completas (categoría, fotos, promociones, horario) de los
  /// ids devueltos por una RPC de búsqueda. Dos consultas por página, sin N+1.
  Future<Map<String, EstablecimientoPublicoModel>> _detallesPorIds(
    List<String> ids,
  ) async {
    final filasDetalles = _cargarDetallesPublicos == null
        ? List<Map<String, dynamic>>.from(
            await _consultarFichas(
              (columnas) => _supabase
                  .from('establecimientos')
                  .select(columnas)
                  .inFilter('id', ids)
                  .eq('estado', 'aprobado')
                  .eq('publicable', true),
            ),
          )
        : await _cargarDetallesPublicos(ids);

    final estadosHorario = await _cargarEstadosHorario(ids);
    final detallesPorId = <String, EstablecimientoPublicoModel>{};

    for (final fila in filasDetalles) {
      final detalle = await _convertirEstablecimiento(fila);
      detallesPorId[detalle.id] = detalle.copiarCon(
        estadoHorario: estadosHorario[detalle.id] ?? 'sinHorario',
      );
    }
    return detallesPorId;
  }

  // Buscador v2 ----------------------------------------------------------------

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
    final termino = texto.trim();
    if (termino.isEmpty) return const [];
    if ((latitud == null) != (longitud == null)) {
      throw ArgumentError('Latitud y longitud deben indicarse juntas.');
    }
    final conUbicacion = latitud != null && longitud != null;
    if (conUbicacion) _validarCoordenada(latitud: latitud, longitud: longitud);
    if (limite < 1 || limite > 50) {
      throw ArgumentError('El límite debe estar entre 1 y 50.');
    }
    if (desplazamiento < 0 || desplazamiento > 1000) {
      throw ArgumentError('El desplazamiento debe estar entre 0 y 1000.');
    }
    final categoria = categoriaId?.trim();
    final subcategorias = subcategoriaIds
        ?.map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);

    final filas = await _rpcBusqueda('buscar_establecimientos_v2', {
      'p_busqueda': termino,
      'p_latitud': latitud,
      'p_longitud': longitud,
      // El radio solo tiene sentido con una ubicación válida.
      'p_radio_metros': conUbicacion ? radioMetros : null,
      'p_categoria_id': categoria == null || categoria.isEmpty
          ? null
          : categoria,
      'p_subcategoria_ids': subcategorias == null || subcategorias.isEmpty
          ? null
          : subcategorias,
      'p_solo_promociones': soloPromociones,
      'p_limite': limite,
      'p_desplazamiento': desplazamiento,
    });
    if (filas.isEmpty) return const [];

    final ids = [
      for (final fila in filas)
        if (fila['id'] case final String id) id,
    ];
    final detallesPorId = await _detallesPorIds(ids);
    return [
      for (final fila in filas)
        if (detallesPorId[fila['id']] case final detalle?)
          _conDatosBusqueda(detalle, fila, conUbicacion: conUbicacion),
    ];
  }

  EstablecimientoPublicoModel _conDatosBusqueda(
    EstablecimientoPublicoModel detalle,
    Map<String, dynamic> fila, {
    required bool conUbicacion,
  }) {
    final distancia = fila['distancia_metros'];
    final valida =
        conUbicacion &&
        distancia is num &&
        distancia.isFinite &&
        distancia >= 0;
    final base = EstablecimientoPublicoModel(
      id: detalle.id,
      nombre: detalle.nombre,
      descripcion: detalle.descripcion,
      direccion: detalle.direccion,
      latitud: detalle.latitud,
      longitud: detalle.longitud,
      telefonoPublico: detalle.telefonoPublico,
      zonaHoraria: detalle.zonaHoraria,
      categoria: detalle.categoria,
      promociones: detalle.promociones,
      ciudad: detalle.ciudad,
      provincia: detalle.provincia,
      paisCodigo: detalle.paisCodigo,
      fotoPortadaId: detalle.fotoPortadaId,
      rutaFotoPortada: detalle.rutaFotoPortada,
      urlFotoPortada: detalle.urlFotoPortada,
      // Nunca una distancia sin ubicación válida.
      distanciaMetros: valida ? distancia.toDouble() : null,
      tienePromocionesRpc: fila['tiene_promociones'] as bool?,
      estadoHorario: detalle.estadoHorario,
      fuente: detalle.fuente,
      estadoReclamo: detalle.estadoReclamo,
      tienePropietario: detalle.tienePropietario,
      propietarioId: detalle.propietarioId,
      calificacion:
          ResumenCalificacion.desdeValores(
            total: fila['calificacion_total'],
            promedio: fila['calificacion_promedio'],
          ) ??
          detalle.calificacion,
      coincidencia:
          CoincidenciaBusqueda.desdeRpc(
            fila['coincidencia_tipo'],
            fila['coincidencia_texto'],
          ) ??
          const CoincidenciaBusqueda(tipo: ''),
    );
    return base;
  }

  @override
  Future<List<SugerenciaBusqueda>> sugerencias(String prefijo) async {
    final texto = prefijo.trim();
    if (texto.length < 2) return const [];
    final filas = await _rpcBusqueda('sugerencias_busqueda', {
      'p_prefijo': texto,
      'p_limite': 6,
    });
    return [for (final fila in filas) ?SugerenciaBusqueda.desdeRpc(fila)];
  }

  Future<List<Map<String, dynamic>>> _rpcBusqueda(
    String funcion,
    Map<String, dynamic> parametros,
  ) async {
    try {
      final ejecutar = _ejecutarRpcBusqueda;
      if (ejecutar != null) return await ejecutar(funcion, parametros);
      final respuesta = await _supabase.rpc<Object?>(
        funcion,
        params: parametros,
      );
      if (respuesta is! List) return const [];
      return [
        for (final fila in respuesta)
          if (fila is Map) Map<String, dynamic>.from(fila),
      ];
    } on PostgrestException catch (error) {
      final codigo = CalificacionesDisponibilidad.codigoDe(
        codigo: error.code,
        mensaje: error.message,
      );
      if (CalificacionesDisponibilidad.codigosSinRpc.contains(codigo)) {
        throw BusquedaV2NoDisponible(codigo);
      }
      rethrow;
    }
  }

  Future<Map<String, String>> _cargarEstadosHorario(List<String> ids) async {
    final filas = _cargarHorariosPublicos == null
        ? List<Map<String, dynamic>>.from(
            await _supabase
                .from('horarios_establecimiento')
                .select(
                  'establecimiento_id, dia_semana, apertura_minutos, '
                  'cierre_minutos, cierra_al_dia_siguiente',
                )
                .inFilter('establecimiento_id', ids),
          )
        : await _cargarHorariosPublicos(ids);

    final horariosPorEstablecimiento =
        <String, Map<String, List<TurnoHorario>>>{};

    const dias = [
      'lunes',
      'martes',
      'miercoles',
      'jueves',
      'viernes',
      'sabado',
      'domingo',
    ];

    for (final id in ids) {
      horariosPorEstablecimiento[id] = {
        for (final dia in dias) dia: <TurnoHorario>[],
      };
    }

    for (final fila in filas) {
      final id = fila['establecimiento_id'] as String?;
      final numeroDia = fila['dia_semana'] as int?;

      if (id == null ||
          numeroDia == null ||
          numeroDia < 1 ||
          numeroDia > 7 ||
          !horariosPorEstablecimiento.containsKey(id)) {
        continue;
      }

      horariosPorEstablecimiento[id]![dias[numeroDia - 1]]!.add(
        TurnoHorario(
          aperturaMinutos: fila['apertura_minutos'] as int,
          cierreMinutos: fila['cierre_minutos'] as int,
          cierraAlDiaSiguiente:
              fila['cierra_al_dia_siguiente'] as bool? ?? false,
        ),
      );
    }

    final ahora = DateTime.now();
    return {
      for (final entrada in horariosPorEstablecimiento.entries)
        entrada.key: _estadoHorarioService
            .calcular(ahora: ahora, horario: entrada.value)
            .name,
    };
  }

  Future<EstablecimientoPublicoModel?> obtenerPorId(
    String establecimientoId, {
    double? latitudUsuario,
    double? longitudUsuario,
  }) async {
    final id = establecimientoId.trim();

    if (id.isEmpty) {
      throw ArgumentError(
        'El identificador del establecimiento es obligatorio.',
      );
    }

    _validarUbicacion(
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
    );

    final respuesta = await _consultarFichas(
      (columnas) => _supabase
          .from('establecimientos')
          .select(columnas)
          .eq('id', id)
          .eq('estado', 'aprobado')
          .eq('publicable', true)
          .maybeSingle(),
    );

    if (respuesta == null) return null;

    return _convertirEstablecimiento(
      respuesta,
      latitudUsuario: latitudUsuario,
      longitudUsuario: longitudUsuario,
    );
  }

  Future<EstablecimientoPublicoModel> _convertirEstablecimiento(
    Map<String, dynamic> datos, {
    double? latitudUsuario,
    double? longitudUsuario,
    bool resolverImagenes = true,
  }) async {
    final establecimiento = EstablecimientoPublicoModel.fromSupabase(datos);
    final rutaPortada = establecimiento.rutaFotoPortada;

    final urlPortada = rutaPortada == null || !resolverImagenes
        ? null
        : await _crearUrlTemporal(
            bucket: bucketEstablecimientos,
            ruta: rutaPortada,
          );

    final promocionesConImagen = await Future.wait(
      establecimiento.promociones.map((promocion) async {
        final rutaImagen = promocion.imagenRutaStorage;
        if (!resolverImagenes || rutaImagen == null || rutaImagen.isEmpty) {
          return promocion;
        }

        final url = await _crearUrlTemporal(
          bucket: bucketPromociones,
          ruta: rutaImagen,
        );
        return promocion.copiarConUrl(url);
      }),
    );

    double? distancia;
    if (latitudUsuario != null && longitudUsuario != null) {
      distancia = calcularDistanciaMetros(
        latitudOrigen: latitudUsuario,
        longitudOrigen: longitudUsuario,
        latitudDestino: establecimiento.latitud,
        longitudDestino: establecimiento.longitud,
      );
    }

    return establecimiento.copiarCon(
      urlFotoPortada: urlPortada,
      promociones: promocionesConImagen,
      distanciaMetros: distancia,
    );
  }

  Future<String?> _crearUrlTemporal({
    required String bucket,
    required String ruta,
  }) async {
    try {
      return await _supabase.storage.from(bucket).createSignedUrl(ruta, 3600);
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
    if (latitud < -90 || latitud > 90) {
      throw ArgumentError('La latitud debe estar entre -90 y 90.');
    }
    if (longitud < -180 || longitud > 180) {
      throw ArgumentError('La longitud debe estar entre -180 y 180.');
    }
  }

  String? _normalizarBusqueda(String? valor) {
    final normalizado = _normalizarTexto(valor ?? '').trim();
    return normalizado.isEmpty ? null : normalizado;
  }

  String _normalizarTexto(String valor) {
    const origen = 'áéíóúüñ';
    const destino = 'aeiouun';
    var resultado = valor.toLowerCase();
    for (var i = 0; i < origen.length; i++) {
      resultado = resultado.replaceAll(origen[i], destino[i]);
    }
    return resultado;
  }

  double _gradosARadianes(double grados) {
    return grados * math.pi / 180;
  }
}
