import 'package:flutter/material.dart';

import '../../ugc/ugc_widgets.dart';
import '../services/patrocinio_service.dart';
import '../services/promocion_publica_service.dart';

class PatrociniosAdmin extends StatefulWidget {
  const PatrociniosAdmin({this.servicio, super.key});
  final PatrocinioRepository? servicio;

  @override
  State<PatrociniosAdmin> createState() => _PatrociniosAdminState();
}

class _PatrociniosAdminState extends State<PatrociniosAdmin> {
  static const _pagina = 30;
  late final _servicio = widget.servicio ?? PatrocinioService();
  Future<List<Patrocinio>>? _revision;
  bool _pendientes = true;
  bool _ocupado = false;
  int _desde = 0;

  void _cargar() {
    _revision = _servicio.revision(pendientes: _pendientes, desde: _desde);
  }

  Future<void> _decidir(
    Patrocinio campana,
    String accion,
    String etiqueta,
  ) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      final motivo = await pedirMotivoModeracion(
        context,
        titulo: '$etiqueta patrocinio',
        maximo: 200,
      );
      if (motivo != null && mounted) {
        await _servicio.decidir(campana, accion, motivo);
        if (mounted) setState(_cargar);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(PatrocinioService.mensaje(error))),
        );
        setState(_cargar);
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      title: const Text('Moderación de patrocinios'),
      leading: const Icon(Icons.campaign_outlined),
      onExpansionChanged: (abierto) {
        if (abierto) setState(_cargar);
      },
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      children: [
        if (_revision != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Solo pendientes'),
            value: _pendientes,
            onChanged: _ocupado
                ? null
                : (valor) => setState(() {
                    _pendientes = valor;
                    _desde = 0;
                    _cargar();
                  }),
          ),
          FutureBuilder(
            future: _revision,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (snapshot.hasError) {
                return Column(
                  children: [
                    Text(PatrocinioService.mensaje(snapshot.error!)),
                    TextButton(
                      onPressed: () => setState(_cargar),
                      child: const Text('Reintentar'),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  if (snapshot.requireData.isEmpty)
                    const Text('No hay patrocinios en esta página.'),
                  for (final campana in snapshot.requireData)
                    ExpansionTile(
                      key: ValueKey((campana.id, campana.revisionId)),
                      tilePadding: EdgeInsets.zero,
                      title: Text(campana.titulo),
                      subtitle: Text(
                        '${campana.negocio} · ${campana.etiqueta}',
                      ),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (campana.descripcion.isNotEmpty)
                          Text(campana.descripcion),
                        if (campana.vence != null)
                          Text(
                            'Vigencia prevista (Ecuador) · ${campana.vence!.replaceFirst('T', ' ')}',
                          ),
                        if (campana.imagen != null)
                          _ImagenRevision(ruta: campana.imagen!),
                        if (campana.decision != null)
                          Text('Última decisión · ${campana.decision}'),
                        if (!_ocupado && campana.modificable)
                          Wrap(
                            children: [
                              if (campana.estado == 'pendiente') ...[
                                TextButton(
                                  onPressed: () =>
                                      _decidir(campana, 'aprobar', 'Aprobar'),
                                  child: const Text('Aprobar'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      _decidir(campana, 'rechazar', 'Rechazar'),
                                  child: const Text('Rechazar'),
                                ),
                              ],
                              if (campana.consumida &&
                                  campana.estado != 'suspendida')
                                TextButton(
                                  onPressed: () => _decidir(
                                    campana,
                                    'suspender',
                                    'Suspender',
                                  ),
                                  child: const Text('Suspender'),
                                ),
                              TextButton(
                                onPressed: () =>
                                    _decidir(campana, 'retirar', 'Retirar'),
                                child: const Text('Retirar'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  Wrap(
                    children: [
                      if (_desde > 0)
                        TextButton(
                          onPressed: _ocupado
                              ? null
                              : () => setState(() {
                                  _desde -= _pagina;
                                  _cargar();
                                }),
                          child: const Text('Anteriores'),
                        ),
                      if (snapshot.requireData.length == _pagina)
                        TextButton(
                          onPressed: _ocupado
                              ? null
                              : () => setState(() {
                                  _desde += _pagina;
                                  _cargar();
                                }),
                          child: const Text('Siguientes'),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ],
    ),
  );
}

class _ImagenRevision extends StatefulWidget {
  const _ImagenRevision({required this.ruta});
  final String ruta;
  @override
  State<_ImagenRevision> createState() => _ImagenRevisionState();
}

class _ImagenRevisionState extends State<_ImagenRevision> {
  late final _imagen = PromocionPublicaService()
      .crearUrlTemporal(widget.ruta, segundos: 60)
      .timeout(const Duration(seconds: 5), onTimeout: () => null);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _imagen,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final url = snapshot.data;
      if (url == null) {
        return const Text(
          'Imagen sin vista previa. Revisa la promoción original antes de aprobar.',
        );
      }
      return Image.network(
        url,
        height: 160,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Text('Imagen sin vista previa.'),
      );
    },
  );
}
