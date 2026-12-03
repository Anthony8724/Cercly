import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';
import '../controllers/calificaciones_gestion_controllers.dart';
import '../models/calificacion_models.dart';
import '../services/calificacion_service.dart';

/// Calificaciones de un establecimiento para la administración. Se abre desde
/// la ficha del panel del administrador. Sin identidades; solo excluir o
/// restaurar con motivo. Nunca permite cambiar estrellas.
class CalificacionesAdminScreen extends StatefulWidget {
  const CalificacionesAdminScreen({
    required this.establecimientoId,
    required this.nombreEstablecimiento,
    this.repositorio,
    super.key,
  });

  final String establecimientoId;
  final String nombreEstablecimiento;
  final CalificacionesGestionRepository? repositorio;

  @override
  State<CalificacionesAdminScreen> createState() =>
      _CalificacionesAdminScreenState();
}

class _CalificacionesAdminScreenState extends State<CalificacionesAdminScreen> {
  late final _controller = CalificacionesAdminController(
    establecimientoId: widget.establecimientoId,
    repositorio: widget.repositorio ?? CalificacionService(),
  );

  @override
  void initState() {
    super.initState();
    _controller.cargar();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _moderar(CalificacionAdmin calificacion) async {
    final aplicado = await showDialog<bool>(
      context: context,
      builder: (_) => _DialogoModeracion(
        controller: _controller,
        calificacion: calificacion,
      ),
    );
    if (aplicado == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              calificacion.excluida
                  ? 'Calificación restaurada'
                  : 'Calificación excluida del promedio',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Calificaciones')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (_controller.cargando && _controller.calificaciones.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_controller.noDisponible) {
            return const Center(
              key: Key('calificaciones-admin-no-disponible'),
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Las calificaciones aún no están disponibles en este entorno.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _controller.cargar,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.nombreEstablecimiento,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Sin identidades. Excluir saca una calificación del promedio '
                  'sin cambiar sus estrellas; puedes restaurarla.',
                  style: TextStyle(color: sky.muted),
                ),
                if (_controller.error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error,
                      key: const Key('error-calificaciones-admin'),
                      style: TextStyle(color: sky.error),
                    ),
                  ),
                if (_controller.calificaciones.isEmpty &&
                    _controller.error == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text('Sin calificaciones'),
                  ),
                for (final c in _controller.calificaciones)
                  _FilaCalificacion(
                    calificacion: c,
                    habilitado: !_controller.moderando,
                    moderar: () => _moderar(c),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _fecha(DateTime? fecha) {
  if (fecha == null) return 'sin fecha';
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year} '
      '${dos(fecha.hour)}:${dos(fecha.minute)}';
}

class _FilaCalificacion extends StatelessWidget {
  const _FilaCalificacion({
    required this.calificacion,
    required this.habilitado,
    required this.moderar,
  });

  final CalificacionAdmin calificacion;
  final bool habilitado;
  final VoidCallback moderar;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final c = calificacion;
    final editada =
        c.actualizadoEn != null &&
        c.creadoEn != null &&
        c.actualizadoEn!.difference(c.creadoEn!).inMinutes >= 1;
    return Card(
      key: Key('calificacion-admin-${c.id}'),
      color: sky.surface,
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Semantics(
                  label: '${c.estrellas} de 5 estrellas',
                  excludeSemantics: true,
                  child: Text(
                    '${'★' * c.estrellas}${'☆' * (5 - c.estrellas)}',
                    style: TextStyle(color: sky.warning, fontSize: 18),
                  ),
                ),
                const Spacer(),
                if (c.excluida)
                  Chip(
                    key: Key('excluida-${c.id}'),
                    label: const Text('Excluida'),
                  ),
              ],
            ),
            Text('Creada: ${_fecha(c.creadoEn)}'),
            if (editada) Text('Editada: ${_fecha(c.actualizadoEn)}'),
            Wrap(
              spacing: 8,
              children: [
                if (c.cuentaReciente)
                  Chip(
                    key: Key('cuenta-reciente-${c.id}'),
                    avatar: Icon(Icons.fiber_new_outlined, color: sky.warning),
                    label: const Text('Cuenta reciente'),
                  ),
                Chip(
                  label: Text('Altas del autor en 24 h: ${c.altasAutor24h}'),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                key: Key('moderar-${c.id}'),
                onPressed: habilitado ? moderar : null,
                child: Text(c.excluida ? 'Restaurar' : 'Excluir'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogoModeracion extends StatefulWidget {
  const _DialogoModeracion({
    required this.controller,
    required this.calificacion,
  });

  final CalificacionesAdminController controller;
  final CalificacionAdmin calificacion;

  @override
  State<_DialogoModeracion> createState() => _DialogoModeracionState();
}

class _DialogoModeracionState extends State<_DialogoModeracion> {
  final _motivo = TextEditingController();
  String? _error;
  bool _sesionReciente = false;

  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    final texto = _motivo.text.trim();
    if (texto.length < 10 || texto.length > 500) {
      setState(() => _error = CalificacionService.mensajeMotivo);
      return;
    }
    final error = await widget.controller.moderar(
      widget.calificacion,
      motivo: texto,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _error = error.mensaje;
        _sesionReciente = error.requiereSesionReciente;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final excluir = !widget.calificacion.excluida;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ocupado = widget.controller.moderando;
        return AlertDialog(
          title: Text(
            excluir ? 'Excluir calificación' : 'Restaurar calificación',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  excluir
                      ? 'Dejará de contar en el promedio. Sus estrellas no cambian.'
                      : 'Volverá a contar en el promedio.',
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('motivo-moderacion'),
                  controller: _motivo,
                  enabled: !ocupado,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Motivo (obligatorio, mínimo 10 caracteres)',
                  ),
                ),
                if (_error case final error?)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      key: Key(
                        _sesionReciente
                            ? 'error-sesion-reciente'
                            : 'error-moderacion',
                      ),
                      style: TextStyle(color: sky.error),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: ocupado
                  ? null
                  : () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              key: const Key('confirmar-moderacion-calificacion'),
              onPressed: ocupado ? null : _confirmar,
              child: Text(excluir ? 'Excluir' : 'Restaurar'),
            ),
          ],
        );
      },
    );
  }
}
