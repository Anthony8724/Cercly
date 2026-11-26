import 'dart:async';

import 'package:flutter/material.dart';

import '../models/panel_propietario.dart';
import 'play_qa.dart';

class PlayQaPanel extends StatefulWidget {
  const PlayQaPanel({
    required this.flujo,
    required this.nombreNegocio,
    required this.puedeComprar,
    required this.actualizarCompras,
    super.key,
  });

  final FlujoPlayQa flujo;
  final String nombreNegocio;
  final bool puedeComprar;
  final VoidCallback actualizarCompras;

  @override
  State<PlayQaPanel> createState() => _PlayQaPanelState();
}

class _PlayQaPanelState extends State<PlayQaPanel> with WidgetsBindingObserver {
  late final _flujo = widget.flujo;
  Future<List<PlayOfertaQa>?>? _lista;
  StreamSubscription<PlayRespuestaQa>? _eventos;
  Future<void> _cola = Future.value();
  bool _lanzando = false,
      _recuperando = false,
      _listo = false,
      _dialogoPlay = false;
  String? _estado;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lista = _cargar();
  }

  Future<List<PlayOfertaQa>?> _cargar() async {
    final ofertas = await _flujo.cargar();
    if (mounted && ofertas != null && !_listo) {
      _listo = true;
      _eventos = _flujo.dispositivo.eventos.listen(
        _encolar,
        onError: (Object _) {
          if (mounted) {
            setState(() {
              _dialogoPlay = false;
              _estado = 'play_no_disponible';
            });
          }
        },
      );
      unawaited(_recuperar());
    }
    return ofertas;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _listo) unawaited(_recuperar());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_eventos?.cancel());
    if (_listo) {
      unawaited(_flujo.dispositivo.invalidar().catchError((Object _) {}));
    }
    super.dispose();
  }

  void _encolar(PlayRespuestaQa respuesta) {
    _cola = _cola.then((_) => _recibir(respuesta));
  }

  Future<void> _recibir(PlayRespuestaQa respuesta) async {
    if (!mounted) return;
    try {
      if (respuesta.estado != 'ok') {
        setState(() {
          _dialogoPlay = false;
          _estado = respuesta.estado;
        });
        return;
      }
      for (final compra in respuesta.compras) {
        final estado = await _flujo.verificar(compra);
        if (!mounted) return;
        if (estado == null) continue;
        setState(() {
          _dialogoPlay = false;
          _estado = estado;
        });
        widget.actualizarCompras();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _dialogoPlay = false;
          _estado = 'verificacion_pendiente';
        });
      }
    }
  }

  Future<void> _recuperar() async {
    if (_recuperando) return;
    setState(() => _recuperando = true);
    try {
      final respuesta = await _flujo.recuperar();
      if (mounted) _encolar(respuesta);
    } catch (_) {
      if (mounted) setState(() => _estado = 'verificacion_pendiente');
    } finally {
      if (mounted) setState(() => _recuperando = false);
    }
  }

  Future<void> _iniciar(PlayOfertaQa oferta) async {
    if (_lanzando || _dialogoPlay || !widget.puedeComprar) return;
    setState(() {
      _lanzando = true;
      _dialogoPlay = true;
      _estado = 'esperando_play';
    });
    try {
      final respuesta = await _flujo.iniciar(oferta);
      if (!mounted) return;
      if (respuesta != 'ok' && _dialogoPlay) {
        setState(() {
          _dialogoPlay = false;
          _estado = respuesta;
        });
        if (respuesta == 'recuperacion_requerida') unawaited(_recuperar());
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _dialogoPlay = false;
          _estado = 'intencion_incompatible';
        });
      }
    } finally {
      if (mounted) setState(() => _lanzando = false);
    }
  }

  String _mensaje(String estado) => switch (estado) {
    'esperando_play' => 'Esperando la respuesta de Google Play.',
    'pendiente_play' =>
      'Compra pendiente en Google Play. El plan aún no está activo.',
    'pendiente' ||
    'en_cola' ||
    'verificacion_pendiente' ||
    'proveedor_no_disponible' => 'La confirmación del servidor está pendiente. Puedes recuperar la compra.',
    'consumo_por_confirmar' => 'El servidor registró el derecho. La confirmación de consumo está pendiente.',
    'aplicada' =>
      'Compra verificada por el servidor. Consulta el derecho en el panel.',
    'cancelada' => 'Compra cancelada.',
    'sesion_cambio' =>
      'La sesión cambió. Recupera la compra desde el titular original.',
    'reembolsada' ||
    'revocada' => 'El servidor retiró el derecho de esta compra.',
    'precio_cambio' => 'Cambió el precio en Google Play. Actualiza el catálogo antes de comprar.',
    'recuperacion_requerida' => 'Hay una compra por recuperar en Google Play.',
    'intencion_incompatible' ||
    'incompatible' ||
    'vencida' ||
    'compra_no_coincide' => 'La compra es incompatible con el establecimiento, el plan o la vigencia.',
    _ => 'No se pudo completar la consulta de Google Play.',
  };

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: FutureBuilder(
        future: _lista,
        builder: (context, snapshot) {
          final ofertas = snapshot.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Google Play · Prueba de licencia',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(widget.nombreNegocio),
              if (snapshot.connectionState != ConnectionState.done ||
                  _lanzando ||
                  _recuperando)
                const LinearProgressIndicator(),
              if (snapshot.hasError)
                TextButton(
                  onPressed: () => setState(() => _lista = _cargar()),
                  child: const Text('Reintentar catálogo Play'),
                ),
              if (snapshot.connectionState == ConnectionState.done &&
                  !snapshot.hasError &&
                  ofertas == null)
                const Text(
                  'La conexión oficial a Google Play está deshabilitada.',
                ),
              if (ofertas != null) ...[
                if (ofertas.isEmpty)
                  const Text('Sin productos elegibles en Google Play.'),
                for (final oferta in ofertas)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      nombrePlan(
                        _flujo.catalogo
                            .firstWhere((p) => p.producto == oferta.producto)
                            .plan,
                      ),
                    ),
                    subtitle: Text(oferta.precio),
                    trailing: TextButton(
                      onPressed:
                          widget.puedeComprar &&
                              !_lanzando &&
                              !_dialogoPlay &&
                              !_recuperando
                          ? () => _iniciar(oferta)
                          : null,
                      child: const Text('Iniciar prueba'),
                    ),
                  ),
                if (_estado case final estado?) Text(_mensaje(estado)),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: _lanzando || _recuperando ? null : _recuperar,
                      child: const Text('Recuperar compras'),
                    ),
                    TextButton(
                      onPressed: _lanzando || _recuperando
                          ? null
                          : () => setState(() => _lista = _cargar()),
                      child: const Text('Actualizar catálogo Play'),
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
