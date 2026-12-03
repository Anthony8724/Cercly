import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';
import '../calificaciones_disponibilidad.dart';
import '../controllers/calificaciones_gestion_controllers.dart';
import '../models/calificacion_models.dart';
import '../services/calificacion_service.dart';

/// Tarjeta de calificaciones del panel del propietario: promedio, total,
/// distribución real y últimos 30 días. Sin identidades ni acciones que
/// alteren calificaciones. Si el backend no tiene la RPC, desaparece.
class EstadisticasCalificacionesCard extends StatefulWidget {
  const EstadisticasCalificacionesCard({
    required this.establecimientoId,
    this.repositorio,
    super.key,
  });

  final String establecimientoId;
  final CalificacionesGestionRepository? repositorio;

  @override
  State<EstadisticasCalificacionesCard> createState() =>
      _EstadisticasCalificacionesCardState();
}

class _EstadisticasCalificacionesCardState
    extends State<EstadisticasCalificacionesCard> {
  late final _controller = EstadisticasCalificacionesController(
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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CalificacionesDisponibilidad.instancia,
      builder: (context, disponible, _) => !disponible
          ? const SizedBox.shrink()
          : ListenableBuilder(
              listenable: _controller,
              builder: (context, _) => _Tarjeta(controller: _controller),
            ),
    );
  }
}

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({required this.controller});

  final EstadisticasCalificacionesController controller;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final datos = controller.datos;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: const Key('estadisticas-calificaciones'),
        color: sky.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: sky.border),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.star_outline_rounded, color: sky.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Calificaciones',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (controller.cargando && datos == null)
                const LinearProgressIndicator()
              else if (controller.error case final error?)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        error,
                        key: const Key('error-estadisticas-calificaciones'),
                        style: TextStyle(color: sky.error),
                      ),
                    ),
                    TextButton(
                      onPressed: controller.cargar,
                      child: const Text('Reintentar'),
                    ),
                  ],
                )
              else if (datos != null)
                _Contenido(datos: datos),
              const SizedBox(height: 8),
              Text(
                'Las calificaciones son anónimas y solo la administración '
                'puede moderarlas.',
                style: TextStyle(color: sky.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Contenido extends StatelessWidget {
  const _Contenido({required this.datos});

  final EstadisticasCalificacion datos;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    if (datos.sinCalificaciones) {
      return Text(
        'Sin calificaciones',
        key: const Key('estadisticas-sin-calificaciones'),
        style: TextStyle(color: sky.muted, fontWeight: FontWeight.w700),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          datos.texto,
          key: const Key('estadisticas-resumen'),
          style: TextStyle(
            color: sky.text,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        for (var estrellas = 5; estrellas >= 1; estrellas--)
          _FilaDistribucion(
            estrellas: estrellas,
            cantidad: datos.distribucion[estrellas] ?? 0,
            total: datos.total,
          ),
        const SizedBox(height: 6),
        Text(
          'Últimos 30 días: ${datos.ultimos30Dias}',
          key: const Key('estadisticas-30-dias'),
          style: TextStyle(color: sky.muted),
        ),
      ],
    );
  }
}

class _FilaDistribucion extends StatelessWidget {
  const _FilaDistribucion({
    required this.estrellas,
    required this.cantidad,
    required this.total,
  });

  final int estrellas;
  final int cantidad;
  final int total;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Semantics(
      label:
          '$estrellas ${estrellas == 1 ? 'estrella' : 'estrellas'}: '
          '$cantidad',
      excludeSemantics: true,
      child: Padding(
        key: Key('distribucion-$estrellas'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(width: 26, child: Text('$estrellas★')),
            Expanded(
              child: LinearProgressIndicator(
                value: total <= 0 ? 0 : cantidad / total,
                minHeight: 6,
                color: sky.warning,
                backgroundColor: sky.soft,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            SizedBox(
              width: 36,
              child: Text('$cantidad', textAlign: TextAlign.end),
            ),
          ],
        ),
      ),
    );
  }
}
