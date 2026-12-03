import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';
import '../models/calificacion_models.dart';

/// «★ 4,6 (28 calificaciones)» o «Sin calificaciones».
///
/// Solo presenta datos ya cargados (embebidos en el listado o devueltos por el
/// controlador): nunca hace peticiones.
class ResumenCalificacionView extends StatelessWidget {
  const ResumenCalificacionView({
    required this.resumen,
    this.compacto = false,
    super.key,
  });

  final ResumenCalificacion? resumen;

  /// En tarjetas: texto más pequeño y sin la palabra «calificaciones» cuando
  /// el espacio es reducido.
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final datos = resumen;
    final tamano = compacto ? 11.5 : 14.0;
    final estilo = TextStyle(
      color: datos == null ? sky.muted : sky.text,
      fontSize: tamano,
      fontWeight: datos == null ? FontWeight.w600 : FontWeight.w700,
    );

    return Semantics(
      key: const Key('resumen-calificacion'),
      label: datos?.etiquetaAccesible ?? 'Sin calificaciones',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            datos == null ? Icons.star_outline_rounded : Icons.star_rounded,
            size: compacto ? 14 : 18,
            color: datos == null ? sky.muted : sky.warning,
          ),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              datos == null
                  ? 'Sin calificaciones'
                  : compacto
                  ? '${datos.promedioTexto} (${datos.total})'
                  : datos.texto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: estilo,
            ),
          ),
        ],
      ),
    );
  }
}
