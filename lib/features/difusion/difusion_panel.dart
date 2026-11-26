import 'package:flutter/material.dart';

import '../../shared/solicitud_comercial.dart';
import '../promociones/services/patrocinio_service.dart';
import '../propietario/models/panel_propietario.dart';
import '../ugc/ugc_widgets.dart';
import 'difusion_service.dart';

typedef _Resumen = ({String modo, int cupos, List<CampanaDifusion> campanas});
typedef _Programacion = ({DateTime fecha, String? etiqueta, bool ampliada});

class DifusionPropietario extends StatefulWidget {
  const DifusionPropietario({
    required this.negocio,
    required this.patrocinios,
    this.servicio,
    super.key,
  });

  final String negocio;
  final List<Patrocinio> patrocinios;
  final DifusionService? servicio;

  @override
  State<DifusionPropietario> createState() => _DifusionPropietarioState();
}

class _DifusionPropietarioState extends State<DifusionPropietario> {
  late final _api = widget.servicio ?? DifusionService();
  late Future<_Resumen> _datos = _api.panel(widget.negocio);
  bool _ocupado = false;
  final _solicitudes = <(String, _Programacion), String>{};

  Future<void> _accion(Future<void> Function() ejecutar) async {
    setState(() => _ocupado = true);
    try {
      await ejecutar();
      if (mounted) setState(() => _datos = _api.panel(widget.negocio));
    } catch (_) {
      if (mounted) _error(context);
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _solicitar(Patrocinio promocion) async {
    final programa = await showDialog<_Programacion>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _Programar(promocion),
    );
    if (programa == null || !mounted) return;
    final referencia = (promocion.id, programa);
    await _accion(() async {
      await _api.solicitar(
        negocio: widget.negocio,
        asignacion: promocion.id,
        solicitud: _solicitudes.putIfAbsent(
          referencia,
          nuevaSolicitudComercial,
        ),
        fecha: programa.fecha,
        etiqueta: programa.etiqueta,
        ampliada: programa.ampliada,
      );
      _solicitudes.remove(referencia);
    });
  }

  Future<void> _cancelar(CampanaDifusion campana) async {
    final confirmar = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) => AlertDialog(
        title: const Text('Cancelar difusión'),
        content: const Text(
          'La campaña se retirará de la programación. Su cupo seguirá asociado a esta promoción.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancelar difusión'),
          ),
        ],
      ),
    );
    if (confirmar == true && mounted) {
      await _accion(() => _api.decidir(campana.id, 'cancelar', null));
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: FutureBuilder(
        future: _datos,
        builder: (context, estado) {
          final datos = estado.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Difusión patrocinada',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Actualizar difusión',
                    onPressed: _ocupado
                        ? null
                        : () => setState(
                            () => _datos = _api.panel(widget.negocio),
                          ),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              if (estado.connectionState != ConnectionState.done || _ocupado)
                const LinearProgressIndicator(),
              if (estado.hasError)
                const Text(
                  'No se pudo consultar la difusión. Comprueba tu sesión y conexión.',
                ),
              if (datos != null &&
                  estado.connectionState == ConnectionState.done) ...[
                if (datos.modo == 'apagado')
                  const Text('La difusión patrocinada aún no está disponible.'),
                if (datos.modo == 'simulado')
                  const Text(
                    'Entorno de prueba. Los resultados corresponden al simulador.',
                  ),
                if (datos.modo != 'apagado')
                  Text('Cupos de difusión disponibles · ${datos.cupos}'),
                if (datos.campanas.isEmpty)
                  const Text('Todavía no hay solicitudes de difusión.'),
                if (datos.modo == 'simulado' && datos.cupos > 0)
                  for (final p in widget.patrocinios.where(
                    (p) =>
                        p.estado == 'activa' &&
                        !datos.campanas.any((c) => c.asignacion == p.id),
                  ))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(p.titulo),
                      subtitle: const Text('Patrocinio aprobado'),
                      trailing: IconButton(
                        tooltip: 'Solicitar difusión de ${p.titulo}',
                        onPressed: _ocupado ? null : () => _solicitar(p),
                        icon: const Icon(Icons.campaign_outlined),
                      ),
                    ),
                for (final c in datos.campanas)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(c.titulo),
                    subtitle: Text(c.estadoVisible),
                    expandedAlignment: Alignment.centerLeft,
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Programación · ${fechaEcuador(c.fecha)}'),
                      Text('Vencimiento · ${fechaEcuador(c.vence)}'),
                      if (c.audiencia.isNotEmpty)
                        Text('Audiencia · ${c.audiencia}'),
                      if (c.motivo != null) Text('Decisión · ${c.motivo}'),
                      if (c.aceptadas == null)
                        const Text('Sin resultados todavía'),
                      if (c.aceptadas != null) ...[
                        Text(
                          '${c.modo == 'simulado' ? 'Aceptadas por el simulador' : 'Aceptadas por FCM'} · ${c.aceptadas}',
                        ),
                        Text('Fallidas · ${c.fallidas}'),
                        Text('Resultado incierto · ${c.inciertas}'),
                        if (c.abiertas != null)
                          Text('Aperturas registradas · ${c.abiertas}'),
                      ],
                      if (c.cancelable)
                        TextButton(
                          onPressed: _ocupado ? null : () => _cancelar(c),
                          child: const Text('Cancelar difusión'),
                        ),
                    ],
                  ),
              ],
            ],
          );
        },
      ),
    ),
  );
}

class _Programar extends StatefulWidget {
  const _Programar(this.promocion);
  final Patrocinio promocion;
  @override
  State<_Programar> createState() => _ProgramarState();
}

class _ProgramarState extends State<_Programar> {
  // El MVP programa en hora continental de Ecuador (UTC−5).
  late DateTime _horaEc = DateTime.now().toUtc().add(
    const Duration(hours: -5, minutes: 10),
  );
  String? _etiqueta;
  bool _ampliada = false;

  Future<void> _cambiarFecha() async {
    final inicio = DateUtils.dateOnly(
      DateTime.now().toUtc().subtract(const Duration(hours: 5)),
    );
    final dia = await showDatePicker(
      context: context,
      initialDate: _horaEc,
      firstDate: inicio,
      lastDate: inicio.add(const Duration(days: 30)),
      helpText: 'Fecha en Ecuador',
    );
    if (!mounted || dia == null) return;
    final hora = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_horaEc),
      helpText: 'Hora en Ecuador',
    );
    if (mounted && hora != null) {
      setState(
        () => _horaEc = DateTime.utc(
          dia.year,
          dia.month,
          dia.day,
          hora.hour,
          hora.minute,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fecha = _horaEc.add(const Duration(hours: 5));
    return AlertDialog(
      title: const Text('Solicitar difusión'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.promocion.titulo),
          const Text(
            'La campaña requiere aprobación y respeta las horas de descanso de la audiencia.',
          ),
          TextButton(
            onPressed: _cambiarFecha,
            child: Text(
              fechaEcuador(
                _horaEc.toIso8601String().replaceFirst(RegExp(r'Z$'), ''),
              ),
            ),
          ),
          if (widget.promocion.plan != 'impulso' && !_ampliada)
            Wrap(
              spacing: 8,
              children: [
                for (final etiqueta in etiquetasDifusion.entries)
                  FilterChip(
                    label: Text(etiqueta.value),
                    selected: _etiqueta == etiqueta.key,
                    onSelected: (si) =>
                        setState(() => _etiqueta = si ? etiqueta.key : null),
                  ),
              ],
            ),
          if (widget.promocion.plan == 'premium' && widget.promocion.principal)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Alcance ampliado en la ciudad'),
              value: _ampliada,
              onChanged: (valor) => setState(() {
                _ampliada = valor;
                if (valor) _etiqueta = null;
              }),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Volver'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            fecha: fecha,
            etiqueta: _etiqueta,
            ampliada: _ampliada,
          )),
          child: const Text('Enviar a revisión'),
        ),
      ],
    );
  }
}

class DifusionModeracion extends StatefulWidget {
  const DifusionModeracion({super.key});
  @override
  State<DifusionModeracion> createState() => _DifusionModeracionState();
}

class _DifusionModeracionState extends State<DifusionModeracion> {
  late final _api = DifusionService();
  Future<List<CampanaDifusion>>? _datos;
  bool _ocupada = false;

  void _cargar() => setState(() => _datos = _api.moderacion());

  Future<void> _decidir(
    CampanaDifusion campana,
    String accion,
    String etiqueta,
  ) async {
    final motivo = await pedirMotivoModeracion(
      context,
      titulo: '$etiqueta difusión',
    );
    if (!mounted || motivo == null) return;
    setState(() => _ocupada = true);
    try {
      await _api.decidir(campana.id, accion, motivo);
      if (mounted) _cargar();
    } catch (_) {
      if (mounted) _error(context);
    } finally {
      if (mounted) setState(() => _ocupada = false);
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: const Text('Moderación de difusión'),
    onExpansionChanged: (visible) {
      if (visible) _cargar();
    },
    children: [
      FutureBuilder(
        future: _datos,
        builder: (context, estado) {
          if (estado.hasError) {
            return TextButton(
              onPressed: _cargar,
              child: const Text('Reintentar la consulta'),
            );
          }
          if (!estado.hasData) return const LinearProgressIndicator();
          if (estado.requireData.isEmpty) {
            return const ListTile(title: Text('Sin campañas por revisar'));
          }
          return Column(
            children: [
              for (final c in estado.requireData)
                ExpansionTile(
                  title: Text(c.titulo),
                  subtitle: Text('${c.negocio} · ${c.estadoVisible}'),
                  children: [
                    Text('Programación · ${fechaEcuador(c.fecha)}'),
                    Text('Vencimiento · ${fechaEcuador(c.vence)}'),
                    if (c.audiencia.isNotEmpty)
                      Text('Audiencia · ${c.audiencia}'),
                    Wrap(
                      children: [
                        if (c.estado == 'pendiente') ...[
                          TextButton(
                            onPressed: _ocupada
                                ? null
                                : () => _decidir(c, 'aprobar', 'Aprobar'),
                            child: const Text('Aprobar'),
                          ),
                          TextButton(
                            onPressed: _ocupada
                                ? null
                                : () => _decidir(c, 'rechazar', 'Rechazar'),
                            child: const Text('Rechazar'),
                          ),
                        ],
                        TextButton(
                          onPressed: _ocupada
                              ? null
                              : () => _decidir(c, 'suspender', 'Suspender'),
                          child: const Text('Suspender'),
                        ),
                      ],
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    ],
  );
}

void _error(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text(
        'No se pudo actualizar la campaña. Consulta su estado y vuelve a intentar.',
      ),
    ),
  );
}
