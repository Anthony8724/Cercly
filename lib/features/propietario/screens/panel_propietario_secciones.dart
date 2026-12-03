part of 'panel_propietario_screen.dart';

class _Cargando extends StatelessWidget {
  const _Cargando();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(
      child: CircularProgressIndicator(semanticsLabel: 'Cargando información'),
    ),
  );
}

class _Problema extends StatelessWidget {
  const _Problema(this.error, this.reintentar);
  final Object error;
  final VoidCallback reintentar;
  @override
  Widget build(BuildContext context) => _Tarjeta(
    icono: Icons.info_outline,
    titulo: 'Información no disponible',
    children: [
      Text(FalloPanel.from(error).mensaje),
      TextButton.icon(
        onPressed: reintentar,
        icon: const Icon(Icons.refresh),
        label: const Text('Reintentar'),
      ),
    ],
  );
}

class _CabeceraNegocio extends StatelessWidget {
  const _CabeceraNegocio(this.negocio, this.onPressed);
  final EstablecimientoModel negocio;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final estado = switch (negocio.estado) {
      'pendiente' => 'Pendiente de aprobación',
      'rechazado' => 'Ficha rechazada',
      _ when !negocio.publicable => 'Ficha no publicada',
      _ when negocio.verificado => 'Ficha verificada',
      _ => 'Ficha aprobada',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: sky.headerGradient,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Establecimiento',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Semantics(
                header: true,
                child: Text(
                  negocio.nombre,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(negocio.direccion),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _EstadoChip(
                    estado,
                    icono: negocio.verificado && negocio.publicable
                        ? Icons.verified_outlined
                        : Icons.info_outline,
                  ),
                  if (onPressed != null)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.transparent,
                        side: const BorderSide(color: Colors.white70),
                      ),
                      onPressed: onPressed,
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Cambiar establecimiento'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EstadoChip extends StatelessWidget {
  const _EstadoChip(this.texto, {this.icono});
  final String texto;
  final IconData? icono;
  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: sky.soft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icono != null) ...[
              Icon(icono, color: sky.interactive, size: 16),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                texto,
                style: TextStyle(
                  color: sky.text,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TituloSeccion extends StatelessWidget {
  const _TituloSeccion(this.titulo, this.descripcion);
  final String titulo, descripcion;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            titulo,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          descripcion,
          style: TextStyle(color: SkyPalette.of(context).muted),
        ),
      ],
    ),
  );
}

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({
    required this.icono,
    required this.titulo,
    required this.children,
  });
  final IconData icono;
  final String titulo;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: sky.surface,
        clipBehavior: Clip.antiAlias,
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
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: sky.soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Icon(icono, color: sky.interactive, size: 22),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        titulo,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
              for (final child in children) ...[
                const SizedBox(height: 10),
                child,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Resumen extends StatelessWidget {
  const _Resumen({
    required this.resumen,
    required this.promociones,
    required this.verPlanes,
    required this.verPromociones,
  });
  final ResumenComercial resumen;
  final Future<List<PromocionModel>> promociones;
  final VoidCallback verPlanes, verPromociones;

  @override
  Widget build(BuildContext context) {
    final derecho = resumen.derecho;
    final periodo = resumen.ultimoPeriodo;
    final estado = switch (periodo?.estado) {
      'vencido' => 'Plan ${nombrePlan(periodo!.plan)} vencido',
      'revocada' => 'Plan ${nombrePlan(periodo!.plan)} revocado',
      'reembolsada' => 'Plan ${nombrePlan(periodo!.plan)} reembolsado',
      _ => 'Plan gratuito',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Tarjeta(
          icono: Icons.account_balance_wallet_outlined,
          titulo: 'Resumen comercial',
          children: [
            _EstadoChip(
              derecho != null ? '${nombrePlan(derecho.plan)} activo' : estado,
            ),
            if (derecho != null) ...[
              Text('Inicio · ${fechaEcuador(derecho.inicio)}'),
              Text('Vencimiento · ${fechaEcuador(derecho.vencimiento)}'),
              Text(
                '${derecho.disponibles} de ${derecho.cupos} cupos disponibles',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ] else ...[
              if (periodo?.estado == 'vencido')
                Text('Venció el ${fechaEcuador(periodo!.vencimiento)}'),
              const Text('Las promociones orgánicas siguen disponibles.'),
            ],
            FutureBuilder(
              future: promociones,
              builder: (context, snapshot) {
                final lista = snapshot.data;
                if (lista == null) {
                  return snapshot.hasError
                      ? const Text('Promociones activas · No pudimos consultar')
                      : const Text('Consultando promociones…');
                }
                final activas = lista
                    .where((promocion) => promocion.estaVigente)
                    .length;
                return Text('Promociones activas · $activas');
              },
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: verPromociones,
                  child: const Text('Ver promociones'),
                ),
                TextButton(
                  onPressed: verPlanes,
                  child: const Text('Ver planes'),
                ),
              ],
            ),
          ],
        ),
        _Campanas(resumen, promociones),
      ],
    );
  }
}

class _Campanas extends StatelessWidget {
  const _Campanas(this.resumen, this.promociones);
  final ResumenComercial resumen;
  final Future<List<PromocionModel>> promociones;

  @override
  Widget build(BuildContext context) => _Tarjeta(
    icono: Icons.campaign_outlined,
    titulo: 'Campañas patrocinadas',
    children: [
      if (resumen.campanas.isEmpty)
        const Text('Aún no hay campañas patrocinadas vigentes.'),
      if (resumen.campanas.isNotEmpty)
        FutureBuilder(
          future: promociones,
          builder: (context, snapshot) {
            final titulos = {
              for (final item in snapshot.data ?? <PromocionModel>[])
                item.id: item.titulo,
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final campana in resumen.campanas)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(
                      [
                        titulos[campana.promocionId] ?? 'Promoción patrocinada',
                        if (campana.principal) 'Principal',
                        'Vigente',
                      ].join(' · '),
                    ),
                  ),
              ],
            );
          },
        ),
    ],
  );
}

class _Estadisticas extends StatelessWidget {
  const _Estadisticas({
    required this.nivel,
    required this.nivelConfirmado,
    required this.metricas,
    required this.rendimiento,
    required this.reintentar,
  });
  final String? nivel;
  final bool nivelConfirmado;
  final Future<MetricasNegocio> metricas;
  final Future<EstadisticasPatrocinio?> rendimiento;
  final VoidCallback reintentar;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _TituloSeccion(
        'Estadísticas del negocio',
        'Actividad registrada para este establecimiento.',
      ),
      _Tarjeta(
        icono: Icons.stacked_line_chart_outlined,
        titulo: 'Cobertura de estadísticas',
        children: [
          if (nivelConfirmado)
            _EstadoChip(nivelEstadisticas(nivel ?? 'gratuitas')),
          if (!nivelConfirmado) const Text('Cobertura del plan sin confirmar.'),
          const ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text('Ver alcance por plan'),
            children: [
              Text('Gratuitas · Actividad general de la ficha.'),
              SizedBox(height: 8),
              Text('Impulso · Resumen básico de la promoción patrocinada.'),
              SizedBox(height: 8),
              Text('Estándar · Detalle por promoción patrocinada.'),
              SizedBox(height: 8),
              Text(
                'Premium · Comparativas y evolución cuando existan series suficientes.',
              ),
            ],
          ),
        ],
      ),
      if (nivelConfirmado && nivel != null)
        FutureBuilder(
          future: rendimiento,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const _Cargando();
            }
            if (snapshot.hasError) return _Problema(snapshot.error!, reintentar);
            final datos = snapshot.data;
            if (datos == null) {
              return const _Tarjeta(
                icono: Icons.campaign_outlined,
                titulo: 'Rendimiento patrocinado',
                children: [
                  Text(
                    'La medición comercial todavía no está disponible en este entorno.',
                  ),
                ],
              );
            }
            if (datos.nivel == 'gratuitas') {
              return const _Tarjeta(
                icono: Icons.storefront_outlined,
                titulo: 'Actividad operativa',
                children: [
                  Text(
                    'Consulta la ficha, las promociones y su vigencia en Inicio y Promociones.',
                  ),
                ],
              );
            }
            return _RendimientoPatrocinado(datos);
          },
        ),
      FutureBuilder(
        future: metricas,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _Cargando();
          }
          if (snapshot.hasError) return _Problema(snapshot.error!, reintentar);
          return _Tarjeta(
            icono: Icons.insights_outlined,
            titulo: 'Actividad registrada',
            children: [
              for (final metrica in MetricaNegocio.values)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metrica.nombre,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      snapshot.requireData[metrica]?.toString() ??
                          'Sin datos todavía',
                    ),
                    Text(
                      metrica.definicion,
                      style: TextStyle(color: SkyPalette.of(context).muted),
                    ),
                    const Divider(),
                  ],
                ),
              const Text(
                'Los contactos y las solicitudes de ruta cuentan acciones en Cercly.',
              ),
            ],
          );
        },
      ),
    ],
  );
}

class _RendimientoPatrocinado extends StatelessWidget {
  const _RendimientoPatrocinado(this.datos);
  final EstadisticasPatrocinio datos;

  @override
  Widget build(BuildContext context) => _Tarjeta(
    icono: Icons.campaign_outlined,
    titulo: 'Rendimiento patrocinado',
    children: [
      Text('Impresiones válidas · ${datos.impresiones ?? 'Sin datos todavía'}'),
      const Text(
        'Cuenta una tarjeta con al menos la mitad visible durante un segundo continuo.',
      ),
      Text('Aperturas de detalle · ${datos.aperturas ?? 'Sin datos todavía'}'),
      const Text('Cuenta cuando el detalle patrocinado se abre.'),
      const Text('Cada cuenta suma como máximo un evento de cada tipo por promoción, superficie y día.'),
      if (datos.promociones.isNotEmpty)
        _FilasRendimiento('Por promoción', datos.promociones),
      if (datos.superficies.isNotEmpty)
        _FilasRendimiento('Por superficie', datos.superficies),
      if (datos.dias.length >= 2)
        _FilasRendimiento('Evolución diaria · Ecuador', datos.dias),
    ],
  );
}

class _FilasRendimiento extends StatelessWidget {
  const _FilasRendimiento(this.titulo, this.filas);
  final String titulo;
  final List<FilaRendimiento> filas;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(titulo),
    children: [
      for (final fila in filas)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(switch (fila.etiqueta) {
            'inicio' => 'Inicio',
            'promociones' => 'Promociones',
            _ => fila.etiqueta,
          }),
          subtitle: Text(
            '${fila.impresiones} impresiones · ${fila.aperturas} aperturas',
          ),
        ),
    ],
  );
}

class _Plan extends StatelessWidget {
  const _Plan(this.plan, this.preparar);
  final PlanComercial plan;
  final VoidCallback? preparar;

  @override
  Widget build(BuildContext context) => _Tarjeta(
    icono: plan.principal ? Icons.stars_outlined : Icons.layers_outlined,
    titulo: plan.nombre,
    children: [
      Text(
        '${plan.referencia} · ${plan.dias} días',
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
      Text(
        plan.cupos == 1
            ? '1 promoción patrocinada'
            : 'Hasta ${plan.cupos} promociones patrocinadas',
      ),
      const Text('Visibilidad en Promociones'),
      Text(switch (plan.carrusel) {
        'prioritario' => 'Rotación prioritaria en Inicio',
        'rotacion' => 'Participación rotativa en Inicio',
        _ => 'Sin prioridad en el carrusel de Inicio',
      }),
      if (plan.principal) const Text('Una promoción principal'),
      Text(
        'Estadísticas ${nivelEstadisticas(plan.estadisticas).toLowerCase()}',
      ),
      if (plan.difusionPrevista && !Actualizacion103.habilitada)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            plan.cupos == 1
                ? '1 campaña de difusión prevista'
                : 'Hasta ${plan.cupos} campañas de difusión previstas',
          ),
          subtitle: const Text('No disponible todavía'),
          children: const [
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'La difusión mediante notificaciones del sistema sigue pendiente de revisión con Google Play.',
              ),
            ),
          ],
        ),
      if (preparar != null)
        OutlinedButton.icon(
          onPressed: preparar,
          icon: const Icon(Icons.science_outlined),
          label: const Text('Preparar compra de prueba'),
        ),
    ],
  );
}

class _Historial extends StatelessWidget {
  const _Historial(this.resumen, this.consultar);
  final ResumenComercial resumen;
  final void Function(CompraComercial) consultar;
  @override
  Widget build(BuildContext context) => _Tarjeta(
    icono: Icons.receipt_long_outlined,
    titulo: 'Compras',
    children: [
      if (resumen.compras.isEmpty)
        const Text('Aún no tienes compras ni solicitudes para este negocio.'),
      for (final compra in resumen.compras)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(nombrePlan(compra.plan)),
          subtitle: Text(
            [
              compra.etiqueta,
              if (compra.fecha != null) fechaEcuador(compra.fecha),
            ].join('\n'),
          ),
          trailing: compra.intencionPendiente
              ? IconButton(
                  tooltip: 'Consultar estado de ${nombrePlan(compra.plan)}',
                  onPressed: () => consultar(compra),
                  icon: const Icon(Icons.refresh),
                )
              : null,
        ),
    ],
  );
}
