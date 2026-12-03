import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';
import '../controllers/calificacion_controller.dart';
import '../models/calificacion_models.dart';
import 'resumen_calificacion_view.dart';

/// Sección «Calificaciones» del detalle: resumen, cinco estrellas
/// seleccionables, significado de cada puntuación, edición y eliminación.
///
/// No hace consultas: muestra el estado de [controller] y le envía acciones.
class CalificarEstablecimientoCard extends StatelessWidget {
  const CalificarEstablecimientoCard({
    required this.controller,
    required this.alIniciarSesion,
    this.esPropietario = false,
    super.key,
  });

  final CalificacionController controller;

  /// Abre el acceso; la pantalla recarga la calificación propia al volver.
  final VoidCallback alIniciarSesion;

  /// Propietario conocido en el cliente: no se ofrece calificar. El servidor lo
  /// impide igualmente (también a miembros del negocio).
  final bool esPropietario;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final sky = SkyPalette.of(context);
        return Container(
          key: const Key('seccion-calificaciones'),
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: sky.soft.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: sky.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Calificaciones',
                      style: TextStyle(
                        color: sky.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  ResumenCalificacionView(resumen: controller.resumen),
                ],
              ),
              const SizedBox(height: 12),
              ..._contenido(context, sky),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _contenido(BuildContext context, SkyPalette sky) {
    if (esPropietario) {
      return [
        Text(
          'No puedes calificar un establecimiento que administras.',
          style: TextStyle(color: sky.muted, fontSize: 13.5),
        ),
      ];
    }
    if (!controller.autenticado || controller.requiereSesion) {
      return [
        Text(
          controller.requiereSesion && controller.error != null
              ? controller.error!
              : 'Inicia sesión para calificar este establecimiento.',
          style: TextStyle(color: sky.muted, fontSize: 13.5),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('calificar-iniciar-sesion'),
          onPressed: alIniciarSesion,
          icon: const Icon(Icons.login_rounded),
          label: const Text('Iniciar sesión'),
        ),
      ];
    }
    if (controller.cargandoPropia) {
      return [
        Row(
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              'Cargando tu calificación…',
              style: TextStyle(color: sky.muted, fontSize: 13.5),
            ),
          ],
        ),
      ];
    }

    final propias = controller.misEstrellas;
    return [
      Text(
        propias == null
            ? 'Toca una estrella para calificar'
            : 'Tu calificación',
        style: TextStyle(
          color: sky.text,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 4),
      _SelectorEstrellas(
        seleccion: propias,
        habilitado: !controller.ocupado,
        alSeleccionar: controller.calificar,
      ),
      SizedBox(
        height: 22,
        child: Row(
          children: [
            if (controller.guardando) ...[
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                'Guardando…',
                style: TextStyle(color: sky.muted, fontSize: 12.5),
              ),
            ] else if (propias != null)
              Text(
                '$propias ${propias == 1 ? 'estrella' : 'estrellas'}: '
                '${etiquetasEstrellas[propias]}',
                key: const Key('significado-calificacion'),
                style: TextStyle(color: sky.muted, fontSize: 12.5),
              ),
          ],
        ),
      ),
      if (controller.error != null) ...[
        const SizedBox(height: 4),
        Semantics(
          liveRegion: true,
          child: Text(
            controller.error!,
            key: const Key('error-calificacion'),
            style: TextStyle(color: sky.error, fontSize: 13),
          ),
        ),
      ],
      if (propias != null) ...[
        const SizedBox(height: 4),
        TextButton.icon(
          key: const Key('eliminar-calificacion'),
          onPressed: controller.ocupado
              ? null
              : () => _confirmarEliminacion(context),
          icon: const Icon(Icons.delete_outline_rounded),
          label: const Text('Eliminar mi calificación'),
        ),
      ],
    ];
  }

  Future<void> _confirmarEliminacion(BuildContext context) async {
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: const Text('¿Eliminar tu calificación?'),
        content: const Text(
          'Dejará de contar en el promedio de este establecimiento. '
          'Puedes volver a calificar cuando quieras.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogo).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const Key('confirmar-eliminar-calificacion'),
            onPressed: () => Navigator.of(dialogo).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmado == true) await controller.eliminar();
  }
}

class _SelectorEstrellas extends StatelessWidget {
  const _SelectorEstrellas({
    required this.seleccion,
    required this.habilitado,
    required this.alSeleccionar,
  });

  final int? seleccion;
  final bool habilitado;
  final ValueChanged<int> alSeleccionar;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Wrap(
      children: [
        for (var valor = 1; valor <= 5; valor++)
          Semantics(
            button: true,
            selected: seleccion == valor,
            enabled: habilitado,
            label:
                '$valor ${valor == 1 ? 'estrella' : 'estrellas'}: '
                '${etiquetasEstrellas[valor]}',
            excludeSemantics: true,
            child: IconButton(
              key: Key('estrella-$valor'),
              tooltip: '$valor: ${etiquetasEstrellas[valor]}',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              onPressed: habilitado && seleccion != valor
                  ? () => alSeleccionar(valor)
                  : null,
              icon: Icon(
                (seleccion ?? 0) >= valor
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                size: 34,
                color: (seleccion ?? 0) >= valor ? sky.warning : sky.muted,
              ),
              disabledColor: (seleccion ?? 0) >= valor
                  ? sky.warning
                  : sky.muted,
            ),
          ),
      ],
    );
  }
}
