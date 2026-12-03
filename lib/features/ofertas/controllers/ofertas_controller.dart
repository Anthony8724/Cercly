import 'package:flutter/foundation.dart';

import '../models/oferta_model.dart';
import '../services/oferta_service.dart';

/// Estado de la gestión de productos, servicios y palabras clave de un
/// establecimiento. Es el único que habla con el repositorio.
class OfertasController extends ChangeNotifier {
  OfertasController({
    required this.establecimientoId,
    required this._repositorio,
  });

  final String establecimientoId;
  final OfertaRepository _repositorio;

  List<OfertaModel> _ofertas = const [];
  bool _cargando = false;
  bool _guardando = false;
  bool _noDisponible = false;
  String? _error;
  bool _destruido = false;

  List<OfertaModel> get ofertas => _ofertas;
  bool get cargando => _cargando;
  bool get guardando => _guardando;

  /// El backend no tiene la migración: la pantalla lo explica sin romperse.
  bool get noDisponible => _noDisponible;
  String? get error => _error;

  List<OfertaModel> de(TipoOferta tipo) =>
      _ofertas.where((o) => o.tipo == tipo).toList(growable: false);

  int get totalProductosYServicios =>
      _ofertas.where((o) => o.tipo != TipoOferta.palabraClave).length;
  int get totalPalabrasClave =>
      _ofertas.where((o) => o.tipo == TipoOferta.palabraClave).length;

  bool cupoLleno(TipoOferta tipo) => tipo == TipoOferta.palabraClave
      ? totalPalabrasClave >= LimitesOferta.palabrasClave
      : totalProductosYServicios >= LimitesOferta.productosYServicios;

  Future<void> cargar() async {
    _cargando = true;
    _error = null;
    _notificar();
    try {
      _ofertas = await _repositorio.listar(establecimientoId);
    } on OfertaException catch (error) {
      _aplicarError(error);
    } finally {
      _cargando = false;
      _notificar();
    }
  }

  /// Devuelve null si se guardó o el mensaje de error para el formulario.
  Future<String?> guardar({
    required TipoOferta tipo,
    required String nombre,
    String descripcion = '',
    bool publicado = true,
    String? id,
  }) async {
    if (_guardando) return null;
    _guardando = true;
    _error = null;
    _notificar();
    try {
      await _repositorio.guardar(
        establecimientoId: establecimientoId,
        tipo: tipo,
        nombre: nombre,
        descripcion: descripcion,
        publicado: publicado,
        id: id,
      );
      _ofertas = await _repositorio.listar(establecimientoId);
      return null;
    } on OfertaException catch (error) {
      _aplicarError(error, mostrarEnPantalla: false);
      return error.mensaje;
    } finally {
      _guardando = false;
      _notificar();
    }
  }

  Future<String?> alternarPublicado(OfertaModel oferta) => guardar(
    tipo: oferta.tipo,
    nombre: oferta.nombre,
    descripcion: oferta.descripcion,
    publicado: !oferta.publicado,
    id: oferta.id,
  );

  Future<bool> eliminar(OfertaModel oferta) async {
    if (_guardando) return false;
    _guardando = true;
    _error = null;
    _notificar();
    try {
      await _repositorio.eliminar(oferta.id);
      _ofertas = _ofertas.where((o) => o.id != oferta.id).toList();
      return true;
    } on OfertaException catch (error) {
      _aplicarError(error);
      return false;
    } finally {
      _guardando = false;
      _notificar();
    }
  }

  void _aplicarError(OfertaException error, {bool mostrarEnPantalla = true}) {
    if (error.faltaEnBackend) {
      _noDisponible = true;
      return;
    }
    if (mostrarEnPantalla) _error = error.mensaje;
  }

  void _notificar() {
    if (!_destruido) notifyListeners();
  }

  @override
  void dispose() {
    _destruido = true;
    super.dispose();
  }
}
