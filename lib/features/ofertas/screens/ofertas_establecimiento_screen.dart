import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';
import '../controllers/ofertas_controller.dart';
import '../models/oferta_model.dart';
import '../services/oferta_service.dart';

/// Gestión de productos, servicios y palabras clave de un establecimiento.
/// Alimenta el buscador; no es una tienda (sin precios, inventario ni pedidos).
class OfertasEstablecimientoScreen extends StatefulWidget {
  const OfertasEstablecimientoScreen({
    required this.establecimientoId,
    required this.nombreEstablecimiento,
    this.repositorio,
    super.key,
  });

  final String establecimientoId;
  final String nombreEstablecimiento;
  final OfertaRepository? repositorio;

  @override
  State<OfertasEstablecimientoScreen> createState() =>
      _OfertasEstablecimientoScreenState();
}

class _OfertasEstablecimientoScreenState
    extends State<OfertasEstablecimientoScreen> {
  late final OfertasController _controller = OfertasController(
    establecimientoId: widget.establecimientoId,
    repositorio: widget.repositorio ?? OfertaService(),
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

  Future<void> _abrirFormulario({OfertaModel? oferta, TipoOferta? tipo}) async {
    final guardado = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _FormularioOferta(
        controller: _controller,
        oferta: oferta,
        tipoInicial: oferta?.tipo ?? tipo ?? TipoOferta.producto,
      ),
    );
    if (guardado == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              oferta == null ? 'Elemento agregado' : 'Cambios guardados',
            ),
          ),
        );
    }
  }

  Future<void> _confirmarEliminar(OfertaModel oferta) async {
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Eliminar elemento?'),
        content: Text('«${oferta.nombre}» dejará de aparecer en el buscador.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const Key('confirmar-eliminar-oferta'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmado == true) await _controller.eliminar(oferta);
  }

  Future<void> _alternar(OfertaModel oferta) async {
    final error = await _controller.alternarPublicado(oferta);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Productos y servicios')),
      floatingActionButton: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) =>
            _controller.noDisponible || _controller.cargando
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                key: const Key('agregar-oferta'),
                onPressed: _controller.guardando
                    ? null
                    : () => _abrirFormulario(),
                icon: const Icon(Icons.add),
                label: const Text('Agregar'),
              ),
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (_controller.cargando && _controller.ofertas.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_controller.noDisponible) {
            return const _Aviso(
              key: Key('ofertas-no-disponible'),
              icono: Icons.cloud_off_outlined,
              texto: OfertaService.mensajeNoDisponible,
            );
          }
          return RefreshIndicator(
            onRefresh: _controller.cargar,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                Text(
                  widget.nombreEstablecimiento,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Registra lo que realmente ofreces para que te encuentren '
                  'en el buscador. Sin precios, inventario ni pedidos.',
                  style: TextStyle(color: sky.muted),
                ),
                if (_controller.error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        key: const Key('error-ofertas'),
                        style: TextStyle(color: sky.error),
                      ),
                    ),
                  ),
                for (final tipo in TipoOferta.values)
                  _Grupo(
                    tipo: tipo,
                    ofertas: _controller.de(tipo),
                    cupo: tipo == TipoOferta.palabraClave
                        ? '${_controller.totalPalabrasClave}/${LimitesOferta.palabrasClave}'
                        : '${_controller.totalProductosYServicios}/${LimitesOferta.productosYServicios}',
                    habilitado: !_controller.guardando,
                    agregar: _controller.cupoLleno(tipo)
                        ? null
                        : () => _abrirFormulario(tipo: tipo),
                    editar: (oferta) => _abrirFormulario(oferta: oferta),
                    alternar: _alternar,
                    eliminar: _confirmarEliminar,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Grupo extends StatelessWidget {
  const _Grupo({
    required this.tipo,
    required this.ofertas,
    required this.cupo,
    required this.habilitado,
    required this.agregar,
    required this.editar,
    required this.alternar,
    required this.eliminar,
  });

  final TipoOferta tipo;
  final List<OfertaModel> ofertas;
  final String cupo;
  final bool habilitado;
  final VoidCallback? agregar;
  final ValueChanged<OfertaModel> editar;
  final ValueChanged<OfertaModel> alternar;
  final ValueChanged<OfertaModel> eliminar;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    tipo.plural,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
              if (tipo != TipoOferta.servicio)
                Text(cupo, style: TextStyle(color: sky.muted)),
              TextButton.icon(
                key: Key('agregar-${tipo.valor}'),
                onPressed: habilitado ? agregar : null,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Agregar'),
              ),
            ],
          ),
          if (ofertas.isEmpty)
            Text(
              'Todavía no registraste ${tipo.plural.toLowerCase()}.',
              style: TextStyle(color: sky.muted),
            ),
          for (final oferta in ofertas)
            Card(
              key: Key('oferta-${oferta.id}'),
              color: sky.surface,
              margin: const EdgeInsets.only(top: 8),
              child: ListTile(
                title: Text(oferta.nombre),
                subtitle: Text(
                  [
                    if (oferta.retirado)
                      'Retirado por moderación'
                    else if (!oferta.publicado)
                      'Oculto: no aparece en el buscador',
                    if (oferta.descripcion.isNotEmpty) oferta.descripcion,
                  ].join(' · '),
                ),
                onTap: oferta.retirado || !habilitado
                    ? null
                    : () => editar(oferta),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!oferta.retirado)
                      Switch(
                        key: Key('publicar-${oferta.id}'),
                        value: oferta.publicado,
                        onChanged: habilitado ? (_) => alternar(oferta) : null,
                      ),
                    IconButton(
                      key: Key('eliminar-${oferta.id}'),
                      tooltip: 'Eliminar ${oferta.nombre}',
                      onPressed: habilitado ? () => eliminar(oferta) : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FormularioOferta extends StatefulWidget {
  const _FormularioOferta({
    required this.controller,
    required this.tipoInicial,
    this.oferta,
  });

  final OfertasController controller;
  final TipoOferta tipoInicial;
  final OfertaModel? oferta;

  @override
  State<_FormularioOferta> createState() => _FormularioOfertaState();
}

class _FormularioOfertaState extends State<_FormularioOferta> {
  late TipoOferta _tipo = widget.tipoInicial;
  late final _nombre = TextEditingController(text: widget.oferta?.nombre);
  late final _descripcion = TextEditingController(
    text: widget.oferta?.descripcion,
  );
  late bool _publicado = widget.oferta?.publicado ?? true;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    _descripcion.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    final local = OfertaService.validar(_tipo, _nombre.text, _descripcion.text);
    if (local != null) {
      setState(() => _error = local);
      return;
    }
    final error = await widget.controller.guardar(
      tipo: _tipo,
      nombre: _nombre.text,
      descripcion: _tipo == TipoOferta.palabraClave ? '' : _descripcion.text,
      publicado: _publicado,
      id: widget.oferta?.id,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final esClave = _tipo == TipoOferta.palabraClave;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final guardando = widget.controller.guardando;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.oferta == null ? 'Agregar elemento' : 'Editar elemento',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              SegmentedButton<TipoOferta>(
                segments: [
                  for (final tipo in TipoOferta.values)
                    ButtonSegment(value: tipo, label: Text(tipo.etiqueta)),
                ],
                selected: {_tipo},
                onSelectionChanged: guardando
                    ? null
                    : (valor) => setState(() => _tipo = valor.first),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('nombre-oferta'),
                controller: _nombre,
                enabled: !guardando,
                maxLength: esClave
                    ? LimitesOferta.palabraClaveMaxima
                    : LimitesOferta.nombreMaximo,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: esClave ? 'Palabra clave' : 'Nombre',
                  hintText: esClave
                      ? 'Ej.: comida casera'
                      : 'Ej.: Hamburguesas, Corte de cabello',
                ),
              ),
              if (!esClave)
                TextField(
                  key: const Key('descripcion-oferta'),
                  controller: _descripcion,
                  enabled: !guardando,
                  maxLength: LimitesOferta.descripcionMaxima,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Descripción (opcional)',
                  ),
                ),
              SwitchListTile(
                key: const Key('publicado-oferta'),
                contentPadding: EdgeInsets.zero,
                value: _publicado,
                onChanged: guardando
                    ? null
                    : (valor) => setState(() => _publicado = valor),
                title: const Text('Visible en el buscador'),
              ),
              if (_error case final error?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    key: const Key('error-formulario-oferta'),
                    style: TextStyle(color: sky.error),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('guardar-oferta'),
                onPressed: guardando ? null : _guardar,
                child: Text(guardando ? 'Guardando…' : 'Guardar'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Aviso extends StatelessWidget {
  const _Aviso({required this.icono, required this.texto, super.key});

  final IconData icono;
  final String texto;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, size: 40, color: sky.muted),
            const SizedBox(height: 12),
            Text(texto, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
