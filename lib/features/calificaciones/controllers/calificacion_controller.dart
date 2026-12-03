import 'package:flutter/foundation.dart';

import '../calificaciones_disponibilidad.dart';
import '../models/calificacion_models.dart';
import '../services/calificacion_service.dart';

/// Estado de la calificación propia y del resumen en el detalle de un
/// establecimiento. Es el único que habla con el repositorio: los widgets solo
/// leen este estado y le envían acciones.
class CalificacionController extends ChangeNotifier {
  CalificacionController({
    required this.establecimientoId,
    required this._repositorio,
    required this._estaAutenticado,
    ResumenCalificacion? resumenInicial,
    CalificacionesDisponibilidad? disponibilidad,
  }) : _resumen = resumenInicial,
       _disponibilidad =
           disponibilidad ?? CalificacionesDisponibilidad.instancia;

  final CalificacionesDisponibilidad _disponibilidad;

  final String establecimientoId;
  final CalificacionRepository _repositorio;
  final bool Function() _estaAutenticado;

  ResumenCalificacion? _resumen;
  int? _misEstrellas;
  bool _cargandoPropia = false;
  bool _propiaConsultada = false;
  bool _guardando = false;
  String? _error;
  bool _requiereSesion = false;
  String? _confirmacion;
  int _operacion = 0;
  bool _descartado = false;

  /// `null` = «Sin calificaciones».
  ResumenCalificacion? get resumen => _resumen;
  int? get misEstrellas => _misEstrellas;
  bool get cargandoPropia => _cargandoPropia;
  bool get propiaConsultada => _propiaConsultada;
  bool get guardando => _guardando;
  bool get ocupado => _guardando || _cargandoPropia;
  String? get error => _error;
  bool get requiereSesion => _requiereSesion;
  bool get autenticado => _estaAutenticado();

  /// Mensaje de confirmación pendiente de mostrar; se consume una sola vez.
  String? tomarConfirmacion() {
    final mensaje = _confirmacion;
    _confirmacion = null;
    return mensaje;
  }

  /// Consulta la calificación propia. Sin sesión no hace ninguna petición.
  Future<void> cargarPropia() async {
    if (!_estaAutenticado()) {
      _misEstrellas = null;
      _propiaConsultada = false;
      _notificar();
      return;
    }
    final operacion = ++_operacion;
    _cargandoPropia = true;
    _error = null;
    _notificar();
    try {
      final estrellas = await _repositorio.miCalificacion(establecimientoId);
      if (!_vigente(operacion)) return;
      _misEstrellas = estrellas;
      _propiaConsultada = true;
      _requiereSesion = false;
    } on CalificacionException catch (error) {
      if (!_vigente(operacion)) return;
      _aplicarError(error);
    } finally {
      if (_vigente(operacion)) {
        _cargandoPropia = false;
        _notificar();
      }
    }
  }

  Future<bool> calificar(int estrellas) async {
    if (_guardando || estrellas < 1 || estrellas > 5) return false;
    if (!_estaAutenticado()) {
      _requiereSesion = true;
      _notificar();
      return false;
    }
    final operacion = ++_operacion;
    final anteriores = _misEstrellas;
    _guardando = true;
    _cargandoPropia = false;
    _error = null;
    _notificar();
    try {
      final resultado = await _repositorio.calificar(
        establecimientoId,
        estrellas,
      );
      if (!_vigente(operacion)) return false;
      _misEstrellas = resultado.estrellas;
      _propiaConsultada = true;
      _resumen = resultado.resumen;
      _requiereSesion = false;
      _confirmacion = anteriores == null
          ? 'Gracias. Tu calificación quedó registrada.'
          : 'Tu calificación se actualizó.';
      return true;
    } on CalificacionException catch (error) {
      if (!_vigente(operacion)) return false;
      _aplicarError(error);
      return false;
    } finally {
      if (_vigente(operacion)) {
        _guardando = false;
        _notificar();
      }
    }
  }

  Future<bool> eliminar() async {
    if (_guardando || _misEstrellas == null || !_estaAutenticado()) {
      return false;
    }
    final operacion = ++_operacion;
    _guardando = true;
    _error = null;
    _notificar();
    try {
      final existia = await _repositorio.eliminar(establecimientoId);
      if (!_vigente(operacion)) return false;
      _misEstrellas = null;
      _confirmacion = existia
          ? 'Eliminaste tu calificación.'
          : 'No tenías una calificación guardada.';
      try {
        final resumen = await _repositorio.resumen(establecimientoId);
        if (_vigente(operacion)) _resumen = resumen;
      } on CalificacionException catch (error) {
        // El borrado ya se confirmó; el resumen se actualizará en la próxima
        // carga del listado. No se inventa un promedio local.
        if (error.faltaEnBackend) _aplicarError(error);
      }
      return true;
    } on CalificacionException catch (error) {
      if (!_vigente(operacion)) return false;
      _aplicarError(error);
      return false;
    } finally {
      if (_vigente(operacion)) {
        _guardando = false;
        _notificar();
      }
    }
  }

  void descartarError() {
    if (_error == null) return;
    _error = null;
    _notificar();
  }

  void _aplicarError(CalificacionException error) {
    if (error.faltaEnBackend) {
      // Backend sin la migración: se oculta la sección sin mostrar error.
      _error = null;
      _disponibilidad.marcarNoDisponible(
        'RPC de calificaciones',
        codigo: error.codigo,
      );
      return;
    }
    _error = error.mensaje;
    _requiereSesion = error.requiereSesion;
  }

  /// Solo se aplica la respuesta de la última operación iniciada: una
  /// respuesta tardía de una acción anterior no sobrescribe el estado.
  bool _vigente(int operacion) => !_descartado && operacion == _operacion;

  void _notificar() {
    if (!_descartado) notifyListeners();
  }

  @override
  void dispose() {
    _descartado = true;
    super.dispose();
  }
}
