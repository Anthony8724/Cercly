import 'package:flutter/foundation.dart';

import '../calificaciones_disponibilidad.dart';
import '../models/calificacion_models.dart';
import '../services/calificacion_service.dart';

/// Estadísticas agregadas para el panel del propietario. Solo lectura.
class EstadisticasCalificacionesController extends ChangeNotifier {
  EstadisticasCalificacionesController({
    required this.establecimientoId,
    required this._repositorio,
    CalificacionesDisponibilidad? disponibilidad,
  }) : _disponibilidad =
           disponibilidad ?? CalificacionesDisponibilidad.instancia;

  final String establecimientoId;
  final CalificacionesGestionRepository _repositorio;
  final CalificacionesDisponibilidad _disponibilidad;

  EstadisticasCalificacion? _datos;
  bool _cargando = false;
  String? _error;
  bool _destruido = false;
  int _operacion = 0;

  EstadisticasCalificacion? get datos => _datos;
  bool get cargando => _cargando;
  String? get error => _error;

  Future<void> cargar() async {
    final operacion = ++_operacion;
    _cargando = true;
    _error = null;
    _notificar();
    try {
      final datos = await _repositorio.estadisticas(establecimientoId);
      if (operacion != _operacion) return;
      _datos = datos;
    } on CalificacionException catch (error) {
      if (operacion != _operacion) return;
      if (error.faltaEnBackend) {
        // Sin la migración la tarjeta desaparece (degradación segura).
        _disponibilidad.marcarNoDisponible(
          'estadísticas del propietario',
          codigo: error.codigo,
        );
      } else {
        _error = error.mensaje;
      }
    } finally {
      if (operacion == _operacion) {
        _cargando = false;
        _notificar();
      }
    }
  }

  void _notificar() {
    if (!_destruido) notifyListeners();
  }

  @override
  void dispose() {
    _destruido = true;
    _operacion++;
    super.dispose();
  }
}

/// Listado administrativo sin identidades y moderación con motivo.
class CalificacionesAdminController extends ChangeNotifier {
  CalificacionesAdminController({
    required this.establecimientoId,
    required this._repositorio,
  });

  final String establecimientoId;
  final CalificacionesGestionRepository _repositorio;

  List<CalificacionAdmin> _calificaciones = const [];
  bool _cargando = false;
  bool _moderando = false;
  bool _noDisponible = false;
  String? _error;
  bool _destruido = false;

  List<CalificacionAdmin> get calificaciones => _calificaciones;
  bool get cargando => _cargando;
  bool get moderando => _moderando;
  bool get noDisponible => _noDisponible;
  String? get error => _error;

  Future<void> cargar() async {
    _cargando = true;
    _error = null;
    _notificar();
    try {
      _calificaciones = await _repositorio.listarAdmin(establecimientoId);
    } on CalificacionException catch (error) {
      if (error.faltaEnBackend) {
        _noDisponible = true;
      } else {
        _error = error.mensaje;
      }
    } finally {
      _cargando = false;
      _notificar();
    }
  }

  /// Excluye o restaura. Devuelve null si se aplicó, o la excepción para que
  /// el diálogo la muestre (incluida la de sesión no reciente).
  Future<CalificacionException?> moderar(
    CalificacionAdmin calificacion, {
    required String motivo,
  }) async {
    if (_moderando) return null;
    _moderando = true;
    _notificar();
    try {
      await _repositorio.moderar(
        calificacion.id,
        excluir: !calificacion.excluida,
        motivo: motivo,
      );
      _calificaciones = await _repositorio.listarAdmin(establecimientoId);
      return null;
    } on CalificacionException catch (error) {
      return error;
    } finally {
      _moderando = false;
      _notificar();
    }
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
