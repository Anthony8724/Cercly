import 'dart:async';
import 'dart:math' as math;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/promocion_destacada_model.dart';
import 'promocion_publica_service.dart';

/// Calcula distancia ortodrómica sobre la esfera, suficiente para radios
/// urbanos de Cercly. No ejecuta consultas a Supabase.
double distanciaDestacadaMetros(
  double latitud1,
  double longitud1,
  double latitud2,
  double longitud2,
) {
  const radioTierra = 6371000.0;
  final dLat = (latitud2 - latitud1) * math.pi / 180;
  final dLon = (longitud2 - longitud1) * math.pi / 180;
  final rLat1 = latitud1 * math.pi / 180;
  final rLat2 = latitud2 * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rLat1) *
          math.cos(rLat2) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final seguro = a.clamp(0.0, 1.0).toDouble();
  return 2 * radioTierra * math.atan2(math.sqrt(seguro), math.sqrt(1 - seguro));
}

/// Aplica el radio exacto, ordena de la más cercana a la más lejana y limita
/// las tarjetas. Sin GPS conserva el orden de entrada (más reciente primero).
List<PromocionDestacadaModel> seleccionarDestacadas({
  required Iterable<PromocionDestacadaModel> candidatas,
  required int limite,
  double? latitudUsuario,
  double? longitudUsuario,
  double? radioMaximoMetros,
}) {
  if (limite < 1) throw ArgumentError.value(limite, 'limite');
  if ((latitudUsuario == null) != (longitudUsuario == null)) {
    throw ArgumentError('Latitud y longitud deben enviarse juntas.');
  }
  if (radioMaximoMetros != null &&
      (latitudUsuario == null || longitudUsuario == null)) {
    throw ArgumentError('El radio requiere una ubicación GPS.');
  }
  if (radioMaximoMetros != null &&
      (!radioMaximoMetros.isFinite || radioMaximoMetros <= 0)) {
    throw ArgumentError('El radio debe ser positivo y finito.');
  }
  final resultado = <PromocionDestacadaModel>[];
  for (final candidata in candidatas) {
    if (latitudUsuario == null || longitudUsuario == null) {
      resultado.add(candidata);
      continue;
    }
    final distancia = distanciaDestacadaMetros(
      latitudUsuario,
      longitudUsuario,
      candidata.latitud,
      candidata.longitud,
    );
    if (radioMaximoMetros != null && distancia > radioMaximoMetros) continue;
    resultado.add(candidata.copiarCon(distanciaMetros: distancia));
  }
  if (latitudUsuario != null) {
    resultado.sort(
      (a, b) => (a.distanciaMetros ?? double.infinity).compareTo(
        b.distanciaMetros ?? double.infinity,
      ),
    );
  }
  return resultado.take(limite).toList(growable: false);
}

/// Lee exclusivamente el inventario patrocinado publicado por el servidor.
class PromocionesDestacadasPublicasService {
  PromocionesDestacadasPublicasService({SupabaseClient? supabase})
    : _supabase = supabase ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  Future<List<PromocionDestacadaModel>> listarVigentes({
    String superficie = 'inicio',
    double? latitudUsuario,
    double? longitudUsuario,
    double? radioMaximoMetros,
    String? ciudad,
    String? provincia,
    String? categoriaId,
    String? subcategoriaId,
    String? busqueda,
    int limite = 8,
  }) async {
    final usuario = _supabase.auth.currentUser?.id;
    final consulta = busqueda == null
        ? null
        : String.fromCharCodes(busqueda.runes.take(120));
    try {
      final filas = await _supabase
          .rpc<List<dynamic>>(
            'patrocinio_catalogo',
            params: {
              'p_superficie': superficie,
              'p_latitud': latitudUsuario,
              'p_longitud': longitudUsuario,
              'p_radio_metros': radioMaximoMetros,
              'p_ciudad': ciudad,
              'p_provincia': provincia,
              'p_categoria': categoriaId,
              'p_subcategoria': subcategoriaId,
              'p_busqueda': consulta,
              'p_limite': limite,
            },
          )
          .timeout(const Duration(seconds: 10));
      final publicas = PromocionPublicaService(supabase: _supabase);
      final resultado = await Future.wait(
        filas.map((fila) async {
          final promocion = PromocionDestacadaModel.fromSupabase(
            fila as Map<String, dynamic>,
          );
          final ruta = promocion.imagenRutaStorage;
          if (ruta == null || ruta.isEmpty) return promocion;
          final url = await publicas
              .crearUrlTemporal(ruta, segundos: 60)
              .timeout(const Duration(seconds: 4), onTimeout: () => null);
          return promocion.copiarCon(urlImagen: url);
        }),
      );
      if (_supabase.auth.currentUser?.id != usuario) return const [];
      return resultado;
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202' || error.code == '42883') return const [];
      rethrow;
    }
  }

  Future<bool> sigueVisible(String asignacionId) => _supabase
      .rpc<bool>(
        'patrocinio_publico_vigente',
        params: {'p_asignacion': asignacionId},
      )
      .timeout(const Duration(seconds: 8));

  Future<bool> registrarEvento(String exposicion, String tipo) async {
    final usuario = _supabase.auth.currentUser?.id;
    if (usuario == null) return false;
    for (var intento = 0; intento < 2; intento++) {
      if (_supabase.auth.currentUser?.id != usuario) return false;
      try {
        final resultado = await _supabase
            .rpc<String>(
              'patrocinio_registrar_evento',
              params: {'p_exposicion': exposicion, 'p_tipo': tipo},
            )
            .timeout(const Duration(seconds: 4));
        return resultado == 'registrado' || resultado == 'duplicado';
      } on PostgrestException {
        return false;
      } catch (_) {
        if (intento == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }
    }
    return false;
  }
}
