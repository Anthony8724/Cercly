import 'package:flutter/material.dart';

import '../categorias/models/categoria_model.dart';
import '../categorias/services/categoria_publica_service.dart';
import 'difusion_service.dart';

class DifusionPreferenciasScreen extends StatefulWidget {
  const DifusionPreferenciasScreen({super.key});

  @override
  State<DifusionPreferenciasScreen> createState() =>
      _DifusionPreferenciasScreenState();
}

class _DifusionPreferenciasScreenState
    extends State<DifusionPreferenciasScreen> {
  final _api = DifusionService();
  final _ciudad = TextEditingController();
  final _provincia = TextEditingController();
  final _categorias = <String>{};
  final _etiquetas = <String>{};
  final _formulario = GlobalKey<FormState>();
  late Future<List<CategoriaModel>> _datos = _cargar();
  bool _consentimiento = false, _habilitada = false, _ocupada = false;

  Future<List<CategoriaModel>> _cargar() async {
    final preferencias = await _api.preferencias();
    if (!mounted) return [];
    _ciudad.text = preferencias['ciudad'] as String? ?? '';
    _provincia.text = preferencias['provincia'] as String? ?? '';
    _consentimiento = preferencias['consentimiento_en'] != null;
    _habilitada = preferencias['habilitada'] == true;
    _categorias
      ..clear()
      ..addAll(List<String>.from(preferencias['categorias'] as List));
    _etiquetas
      ..clear()
      ..addAll(List<String>.from(preferencias['etiquetas'] as List));
    return CategoriaPublicaService().listarCategorias().timeout(
      const Duration(seconds: 12),
    );
  }

  Future<void> _guardar() async {
    if (_formulario.currentState?.validate() != true) return;
    setState(() => _ocupada = true);
    try {
      await _api.configurar(
        ciudad: _ciudad.text,
        provincia: _provincia.text,
        categorias: _categorias,
        etiquetas: _etiquetas,
        habilitada: _habilitada,
        consentimiento: _consentimiento,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Preferencias de difusión guardadas')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudieron guardar las preferencias. Comprueba tu sesión y conexión.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _ocupada = false);
    }
  }

  @override
  void dispose() {
    _ciudad.dispose();
    _provincia.dispose();
    super.dispose();
  }

  String? _validarLugar(String? texto) =>
      _consentimiento && (texto ?? '').trim().isEmpty
      ? 'Completa este campo'
      : null;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Preferencias de difusión')),
    body: SafeArea(
      child: FutureBuilder(
        future: _datos,
        builder: (context, estado) {
          if (estado.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _datos = _cargar()),
                child: const Text('Reintentar la consulta'),
              ),
            );
          }
          if (!estado.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final catalogo = estado.requireData;
          return Form(
            key: _formulario,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'La difusión patrocinada usa la ciudad, provincia y los intereses que declares.',
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Acepto la difusión patrocinada'),
                  value: _consentimiento,
                  onChanged: _ocupada
                      ? null
                      : (valor) => setState(() {
                          _consentimiento = valor;
                          if (!valor) _habilitada = false;
                        }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Recibir difusión patrocinada'),
                  value: _habilitada,
                  onChanged: _ocupada || !_consentimiento
                      ? null
                      : (valor) => setState(() => _habilitada = valor),
                ),
                if (_consentimiento) ...[
                  TextFormField(
                    controller: _ciudad,
                    enabled: !_ocupada,
                    decoration: const InputDecoration(labelText: 'Ciudad'),
                    maxLength: 100,
                    textCapitalization: TextCapitalization.words,
                    validator: _validarLugar,
                  ),
                  TextFormField(
                    controller: _provincia,
                    enabled: !_ocupada,
                    decoration: const InputDecoration(labelText: 'Provincia'),
                    maxLength: 100,
                    textCapitalization: TextCapitalization.words,
                    validator: _validarLugar,
                  ),
                  Text(
                    'Categorías de interés',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in catalogo)
                        FilterChip(
                          label: Text(c.nombre),
                          selected: _categorias.contains(c.id),
                          onSelected: _ocupada
                              ? null
                              : (valor) => setState(() {
                                  if (valor && _categorias.length < 30) {
                                    _categorias.add(c.id);
                                  }
                                  if (!valor) _categorias.remove(c.id);
                                }),
                        ),
                    ],
                  ),
                  Text(
                    'Etiquetas de interés',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final e in etiquetasDifusion.entries)
                        FilterChip(
                          label: Text(e.value),
                          selected: _etiquetas.contains(e.key),
                          onSelected: _ocupada
                              ? null
                              : (valor) => setState(() {
                                  if (valor) {
                                    _etiquetas.add(e.key);
                                  } else {
                                    _etiquetas.remove(e.key);
                                  }
                                }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _ocupada ? null : _guardar,
                  child: const Text('Guardar preferencias'),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
