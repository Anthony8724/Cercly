import 'package:flutter/material.dart';

import '../../difusion/difusion_panel.dart';
import '../../difusion/difusion_service.dart';

import '../../../shared/solicitud_comercial.dart';
import '../../propietario/models/panel_propietario.dart';
import '../../ugc/ugc_widgets.dart';
import '../models/promocion_model.dart';
import '../services/patrocinio_service.dart';

class PatrociniosPropietario extends StatefulWidget {
  const PatrociniosPropietario({
    required this.negocioId,
    required this.derecho,
    required this.promociones,
    required this.alCambiar,
    this.servicio,
    this.verificarNormas,
    super.key,
  });

  final String negocioId;
  final DerechoComercial? derecho;
  final Future<List<PromocionModel>> promociones;
  final VoidCallback alCambiar;
  final PatrocinioRepository? servicio;
  final Future<bool> Function(BuildContext)? verificarNormas;

  @override
  State<PatrociniosPropietario> createState() => _PatrociniosPropietarioState();
}

typedef _Inventario = ({
  Map<String, String> elegibles,
  List<Patrocinio> historial,
  List<PromocionModel> promociones,
});

class _PatrociniosPropietarioState extends State<PatrociniosPropietario> {
  late final _servicio = widget.servicio ?? PatrocinioService();
  late Future<_Inventario> _inventario;
  final _solicitudes = <String, String>{};
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _inventario = _leer();
  }

  @override
  void didUpdateWidget(covariant PatrociniosPropietario oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.promociones != widget.promociones ||
        oldWidget.derecho != widget.derecho) {
      _inventario = _leer();
    }
  }

  Future<_Inventario> _leer() async {
    final id = widget.negocioId;
    final elegibilidad = _servicio.elegibilidad(id);
    final historial = _servicio.historial(id);
    // Observar todas las lecturas desde el inicio aunque falle la primera.
    elegibilidad.ignore();
    historial.ignore();
    widget.promociones.ignore();
    return (
      elegibles: await elegibilidad,
      historial: await historial,
      promociones: await widget.promociones,
    );
  }

  Future<void> _accion(Future<void> Function() ejecutar) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await ejecutar();
      if (mounted) widget.alCambiar();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(PatrocinioService.mensaje(error))),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _inventario = _leer();
        });
      }
    }
  }

  Future<void> _reservar(PromocionModel promocion) => _accion(() async {
    if (!await (widget.verificarNormas ?? asegurarNormasPublicacion)(context) ||
        !mounted) {
      return;
    }
    final clave = _solicitudes.putIfAbsent(
      promocion.id,
      nuevaSolicitudComercial,
    );
    await _servicio.reservar(widget.negocioId, promocion.id, clave);
    _solicitudes.remove(promocion.id);
  });

  Future<void> _cancelar(Patrocinio campana) => _accion(() async {
    final confirma = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialog) => AlertDialog(
        title: const Text('Cancelar patrocinio'),
        content: Text(
          campana.consumida
              ? 'La promoción dejará las superficies patrocinadas y el cupo seguirá consumido.'
              : 'Se retirará la solicitud y quedará libre el cupo reservado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Cancelar patrocinio'),
          ),
        ],
      ),
    );
    if (confirma == true && mounted) {
      await _servicio.actuar(widget.negocioId, campana, 'cancelar');
    }
  });

  Future<void> _revisar(Patrocinio campana) => _accion(() async {
    if (await (widget.verificarNormas ?? asegurarNormasPublicacion)(context) &&
        mounted) {
      await _servicio.actuar(widget.negocioId, campana, 'solicitar_revision');
    }
  });

  @override
  Widget build(BuildContext context) {
    final derecho = widget.derecho;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Patrocinios', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              derecho == null
                  ? 'Sin plan comercial activo'
                  : '${nombrePlan(derecho.plan)} · ${derecho.disponibles} de ${derecho.cupos} cupos disponibles',
            ),
            if (_ocupado) const LinearProgressIndicator(),
            FutureBuilder(
              future: _inventario,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(PatrocinioService.mensaje(snapshot.error!)),
                      TextButton(
                        onPressed: () => setState(() {
                          _inventario = _leer();
                        }),
                        child: const Text('Volver a consultar'),
                      ),
                    ],
                  );
                }
                final datos = snapshot.requireData;
                final elegibles = datos.promociones.where(
                  (p) => datos.elegibles[p.id] == 'elegible',
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (derecho != null && elegibles.isEmpty)
                      const Text(
                        'No hay promociones disponibles para solicitar patrocinio.',
                      ),
                    for (final promocion in elegibles)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(promocion.titulo),
                        subtitle: const Text('Promoción orgánica · Elegible'),
                        trailing: IconButton(
                          tooltip:
                              'Solicitar patrocinio de ${promocion.titulo}',
                          onPressed: _ocupado
                              ? null
                              : () => _reservar(promocion),
                          icon: const Icon(Icons.campaign_outlined),
                        ),
                      ),
                    if (difusionPatrocinadaVisible)
                      DifusionPropietario(
                        key: ValueKey(widget.negocioId),
                        negocio: widget.negocioId,
                        patrocinios: datos.historial,
                      ),
                    const SizedBox(height: 12),
                    Text(
                      'Historial comercial',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (datos.historial.isEmpty)
                      const Text('Todavía no hay solicitudes patrocinadas.'),
                    for (final campana in datos.historial)
                      _Campana(
                        campana: campana,
                        elegir:
                            !_ocupado &&
                                campana.estado == 'activa' &&
                                !campana.principal &&
                                derecho?.plan == 'premium'
                            ? () => _accion(
                                () => _servicio.actuar(
                                  widget.negocioId,
                                  campana,
                                  'principal',
                                ),
                              )
                            : null,
                        revisar:
                            !_ocupado &&
                                const {
                                  'pendiente',
                                  'suspendida',
                                  'no_elegible',
                                }.contains(campana.estado)
                            ? () => _revisar(campana)
                            : null,
                        cancelar: !_ocupado && campana.modificable
                            ? () => _cancelar(campana)
                            : null,
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Campana extends StatelessWidget {
  const _Campana({
    required this.campana,
    this.elegir,
    this.revisar,
    this.cancelar,
  });
  final Patrocinio campana;
  final VoidCallback? elegir, revisar, cancelar;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    expandedAlignment: Alignment.centerLeft,
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    title: Text(campana.titulo),
    subtitle: Text(
      [campana.etiqueta, if (campana.principal) 'Principal'].join(' · '),
    ),
    children: [
      if (campana.activada != null)
        Text('Primera activación · ${fechaEcuador(campana.activada)}'),
      if (campana.vence != null)
        Text('Vencimiento previsto · ${fechaEcuador(campana.vence)}'),
      if (campana.decision != null) Text('Motivo · ${campana.decision}'),
      if (campana.consumida) const Text('Cupo consumido'),
      Wrap(
        children: [
          if (elegir != null)
            TextButton(
              onPressed: elegir,
              child: const Text('Elegir como principal'),
            ),
          if (revisar != null)
            TextButton(
              onPressed: revisar,
              child: const Text('Solicitar revisión'),
            ),
          if (cancelar != null)
            TextButton(
              onPressed: cancelar,
              child: const Text('Cancelar patrocinio'),
            ),
        ],
      ),
    ],
  );
}
