import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../config/actualizacion_103.dart';
import '../../../config/calificaciones_options.dart';
import '../../../config/ofertas_options.dart';
import '../../../sky/sky_theme.dart';
import '../../../shared/solicitud_comercial.dart';
import '../../auth/screens/account_mode_selector.dart';
import '../../establecimientos/models/establecimiento_model.dart';
import '../../establecimientos/screens/mis_negocios_screen.dart';
import '../../establecimientos/screens/panel_establecimiento_screen.dart';
import '../../calificaciones/services/calificacion_service.dart';
import '../../calificaciones/widgets/estadisticas_calificaciones_card.dart';
import '../../ofertas/screens/ofertas_establecimiento_screen.dart';
import '../../promociones/models/promocion_model.dart';
import '../../promociones/screens/promociones_establecimiento_screen.dart';
import '../../promociones/widgets/patrocinios_propietario.dart';
import '../billing/play_qa.dart';
import '../billing/play_qa_panel.dart';
import '../models/panel_propietario.dart';
import '../services/panel_propietario_repository.dart';

part 'panel_propietario_secciones.dart';

class PanelPropietarioScreen extends StatefulWidget {
  const PanelPropietarioScreen({
    required PanelPropietarioRepository this.repository,
    this.mostrarOfertas = OfertasOptions.habilitadas,
    this.mostrarCalificaciones = CalificacionesOptions.habilitadas,
    this.calificacionesRepositorio,
    super.key,
  }) : usuarioId = null;

  const PanelPropietarioScreen.autenticado({
    required String this.usuarioId,
    this.mostrarOfertas = OfertasOptions.habilitadas,
    this.mostrarCalificaciones = CalificacionesOptions.habilitadas,
    this.calificacionesRepositorio,
    super.key,
  }) : repository = null;

  final PanelPropietarioRepository? repository;
  final String? usuarioId;

  /// Productos, servicios y palabras clave (flag CERCLY_OFERTAS, apagado).
  final bool mostrarOfertas;

  /// Tarjeta de calificaciones en Estadísticas (flag CERCLY_CALIFICACIONES).
  final bool mostrarCalificaciones;
  final CalificacionesGestionRepository? calificacionesRepositorio;

  @override
  State<PanelPropietarioScreen> createState() => _PanelPropietarioScreenState();
}

class _PanelPropietarioScreenState extends State<PanelPropietarioScreen>
    with WidgetsBindingObserver {
  late Future<List<EstablecimientoModel>> _negocios;
  late Future<({List<PlanComercial> planes, List<ProductoPlay> productos})>
  _catalogo;
  Future<ResumenComercial>? _resumen;
  Future<List<PromocionModel>>? _promociones;
  Future<MetricasNegocio>? _metricas;
  Future<EstadisticasPatrocinio?>? _rendimiento;
  final _solicitudes = <(String, String), String>{};
  String? _seleccion;
  int _tab = 0;
  bool _enviando = false;

  late PanelPropietarioRepository _repo;
  int _cargaCuenta = 0;
  int _cargaNegocio = 0;
  Timer? _timer;
  bool _validandoNegocio = false;

  void _configurarRepositorio() {
    _repo =
        widget.repository ??
        SupabasePanelPropietarioRepository(usuarioId: widget.usuarioId!);
  }

  @override
  void initState() {
    super.initState();
    _configurarRepositorio();
    _cargarCuenta();
    WidgetsBinding.instance.addObserver(this);
    _iniciarValidacion();
  }

  void _iniciarValidacion() {
    if (widget.usuarioId != null) {
      _timer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => _validarNegocio(),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    if (state == AppLifecycleState.resumed) {
      _validarNegocio();
      _iniciarValidacion();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _validarNegocio() async {
    if (_validandoNegocio || _seleccion == null || _resumen == null) return;
    final id = _seleccion!;
    final carga = _cargaNegocio;
    final repo = _repo;
    _validandoNegocio = true;
    try {
      final negocios = await repo.negocios();
      if (!mounted || carga != _cargaNegocio) return;
      if (!negocios.any((negocio) => negocio.id == id)) {
        setState(() {
          _negocios = SynchronousFuture(negocios);
          _cargarNegocio(negocios.firstOrNull?.id);
        });
        return;
      }
      final resumen = await repo.resumen(id);
      if (mounted && carga == _cargaNegocio) {
        setState(() {
          _negocios = SynchronousFuture(negocios);
          _resumen = SynchronousFuture(resumen);
          if (_tab == 2) _rendimiento = _leer(repo.rendimientoPatrocinado(id));
        });
      }
    } catch (error, stackTrace) {
      if (mounted && carga == _cargaNegocio) {
        final fallo = FalloPanel.from(error);
        if (fallo == FalloPanel.permiso || fallo == FalloPanel.sesion) {
          setState(() => _resumen = _leer(Future.error(fallo, stackTrace)));
        }
      }
    } finally {
      _validandoNegocio = false;
    }
  }

  @override
  void didUpdateWidget(covariant PanelPropietarioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.usuarioId != widget.usuarioId) {
      _configurarRepositorio();
      _solicitudes.clear();
      _tab = 0;
      _seleccion = null;
      _enviando = false;
      _cargarCuenta();
    }
  }

  Future<T> _leer<T>(Future<T> lectura) {
    // Estas lecturas empiezan juntas y algunas pestañas se abren más tarde.
    // El observador se registra ahora para que un error nunca quede sin dueño.
    lectura.ignore();
    return lectura;
  }

  void _cargarCuenta() {
    _cargaNegocio++;
    _resumen = null;
    _promociones = null;
    _metricas = null;
    _rendimiento = null;
    final repo = _repo;
    final carga = ++_cargaCuenta;
    _negocios = _leer(
      repo.negocios().then((negocios) {
        if (mounted && _cargaCuenta == carga && identical(_repo, repo)) {
          final vigente = negocios.any((negocio) => negocio.id == _seleccion);
          final id = vigente ? _seleccion : negocios.firstOrNull?.id;
          setState(() => _cargarNegocio(id));
        }
        return negocios;
      }),
    );
    _catalogo = _leer(_cargarCatalogo());
  }

  Future<({List<PlanComercial> planes, List<ProductoPlay> productos})>
  _cargarCatalogo() async {
    final repo = _repo;
    final planes = await repo.planes();
    if (!repo.permiteSimulacion) {
      return (planes: planes, productos: const <ProductoPlay>[]);
    }
    final productos = await repo.productos();
    return (planes: planes, productos: productos);
  }

  void _cargarNegocio(String? id) {
    _cargaNegocio++;
    _seleccion = id;
    _resumen = id == null ? null : _leer(_repo.resumen(id));
    _promociones = id == null ? null : _leer(_repo.promociones(id));
    _metricas = id == null ? null : _leer(_repo.estadisticas(id));
    _rendimiento = id == null || _tab != 2
        ? null
        : _leer(_repo.rendimientoPatrocinado(id));
  }

  void _seleccionarTab(int indice) {
    setState(() {
      _tab = indice;
      final negocio = _seleccion;
      if (indice == 2 && negocio != null) {
        _rendimiento = _leer(_repo.rendimientoPatrocinado(negocio));
      }
    });
  }

  Future<void> _refrescar() async {
    setState(_cargarCuenta);
    await _negocios.then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _abrir(Widget pagina) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => pagina));
    if (mounted) await _refrescar();
  }

  Future<void> _elegirNegocio(List<EstablecimientoModel> negocios) async {
    final elegido = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .72,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            const ListTile(title: Text('Selecciona un establecimiento')),
            for (final negocio in negocios)
              ListTile(
                selected: negocio.id == _seleccion,
                leading: const Icon(Icons.storefront_outlined),
                title: Text(negocio.nombre),
                subtitle: Text(negocio.direccion),
                trailing: negocio.id == _seleccion
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.of(context).pop(negocio.id),
              ),
          ],
        ),
      ),
    );
    if (mounted && elegido != null && elegido != _seleccion) {
      setState(() => _cargarNegocio(elegido));
    }
  }

  Future<void> _preparar(
    EstablecimientoModel negocio,
    PlanComercial plan,
  ) async {
    if (_enviando || !_repo.permiteSimulacion || _seleccion != negocio.id) {
      return;
    }
    final repo = _repo;
    final clave = (negocio.id, plan.codigo);
    final solicitud = _solicitudes.putIfAbsent(clave, nuevaSolicitudComercial);
    setState(() => _enviando = true);
    try {
      await repo.prepararPrueba(negocio.id, plan.codigo, solicitud);
      if (mounted && identical(repo, _repo)) _solicitudes.remove(clave);
      if (mounted && identical(repo, _repo) && _seleccion == negocio.id) {
        setState(() => _cargarNegocio(negocio.id));
        _mensaje(
          'Intención de prueba preparada. Consulta su estado en Compras.',
        );
      }
    } catch (error) {
      if (mounted && identical(repo, _repo) && _seleccion == negocio.id) {
        final fallo = FalloPanel.from(error);
        if (fallo == FalloPanel.incompatible || fallo == FalloPanel.permiso) {
          setState(() => _cargarNegocio(negocio.id));
        }
        _mensaje(fallo.mensaje);
      }
    } finally {
      if (mounted && identical(repo, _repo)) setState(() => _enviando = false);
    }
  }

  Future<void> _estado(CompraComercial compra, String negocioId) async {
    final repo = _repo;
    try {
      final estado = await repo.estadoCompra(compra, negocioId);
      if (!mounted || !identical(repo, _repo) || negocioId != _seleccion) {
        return;
      }
      _mensaje(estado.etiqueta);
      setState(() => _cargarNegocio(negocioId));
    } catch (error) {
      if (!mounted || !identical(repo, _repo) || negocioId != _seleccion) {
        return;
      }
      final fallo = FalloPanel.from(error);
      if (fallo == FalloPanel.permiso) {
        setState(() => _cargarNegocio(negocioId));
      }
      _mensaje(fallo.mensaje);
    }
  }

  void _mensaje(String texto) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(texto)));

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _tab != 0) setState(() => _tab = 0);
      },
      child: Scaffold(
        backgroundColor: sky.background,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: sky.surface,
          foregroundColor: sky.text,
          title: const Text('Panel del propietario'),
          actions: [
            IconButton(
              tooltip: 'Actualizar panel',
              onPressed: _refrescar,
              icon: const Icon(Icons.refresh_rounded),
            ),
            const AccountModeSelector(compact: true),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: FutureBuilder(
            future: _negocios,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const _Cargando();
              }
              if (snapshot.hasError) {
                return Center(child: _Problema(snapshot.error!, _refrescar));
              }
              final negocios = snapshot.requireData;
              final negocio = negocios
                  .where((item) => item.id == _seleccion)
                  .firstOrNull;
              return RefreshIndicator(
                onRefresh: _refrescar,
                child: LayoutBuilder(
                  builder: (context, constraints) => ListView(
                    key: ValueKey((negocio?.id, _tab)),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      max(16, (constraints.maxWidth - 720) / 2),
                      16,
                      max(16, (constraints.maxWidth - 720) / 2),
                      24,
                    ),
                    children: [
                      if (negocio != null)
                        _CabeceraNegocio(
                          negocio,
                          negocios.length > 1
                              ? () => _elegirNegocio(negocios)
                              : null,
                        ),
                      if (negocio == null)
                        _Tarjeta(
                          icono: Icons.storefront_outlined,
                          titulo: 'Aún no tienes establecimientos',
                          children: [
                            const Text(
                              'Registra un negocio o consulta tus solicitudes de acceso.',
                            ),
                            OutlinedButton(
                              onPressed: () =>
                                  _abrir(const MisNegociosScreen()),
                              child: const Text('Mis establecimientos'),
                            ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      ..._contenido(negocio),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        bottomNavigationBar: NavigationBar(
          backgroundColor: sky.surface,
          indicatorColor: sky.soft,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(color: sky.text, fontSize: 11),
          ),
          selectedIndex: _tab,
          onDestinationSelected: _seleccionarTab,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: 'Inicio',
            ),
            NavigationDestination(
              icon: Icon(Icons.local_offer_outlined),
              selectedIcon: Icon(Icons.local_offer_rounded),
              label: 'Promociones',
            ),
            NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights_rounded),
              label: 'Estadísticas',
            ),
            NavigationDestination(
              icon: Icon(Icons.layers_outlined),
              selectedIcon: Icon(Icons.layers_rounded),
              label: 'Planes',
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _contenido(EstablecimientoModel? negocio) {
    if (_tab == 3) return [_planes(negocio)];
    if (negocio == null) return const [];
    return switch (_tab) {
      0 => [
        _resumenWidget(
          (resumen) => _Resumen(
            resumen: resumen,
            promociones: _promociones!,
            verPlanes: () => setState(() => _tab = 3),
            verPromociones: () => setState(() => _tab = 1),
          ),
        ),
        _Tarjeta(
          icono: Icons.storefront_outlined,
          titulo: 'Mi negocio',
          children: [
            const Text(
              'Gestiona la ficha, las fotos, los horarios y tus solicitudes.',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton(
                  onPressed: () => _abrir(
                    PanelEstablecimientoScreen(establecimientoId: negocio.id),
                  ),
                  child: const Text('Gestionar ficha'),
                ),
                TextButton(
                  onPressed: () => _abrir(const MisNegociosScreen()),
                  child: const Text('Mis establecimientos'),
                ),
              ],
            ),
          ],
        ),
        if (widget.mostrarOfertas)
          _Tarjeta(
            icono: Icons.sell_outlined,
            titulo: 'Productos y servicios',
            children: [
              const Text(
                'Registra lo que ofreces para que te encuentren en el buscador.',
              ),
              OutlinedButton(
                key: const Key('gestionar-ofertas'),
                onPressed: () => _abrir(
                  OfertasEstablecimientoScreen(
                    establecimientoId: negocio.id,
                    nombreEstablecimiento: negocio.nombre,
                  ),
                ),
                child: const Text('Gestionar productos y servicios'),
              ),
            ],
          ),
        _Tarjeta(
          icono: Icons.insights_outlined,
          titulo: 'Estadísticas',
          children: [
            const Text(
              'Actividad de la ficha, promociones, contactos y rutas.',
            ),
            TextButton(
              onPressed: () => _seleccionarTab(2),
              child: const Text('Ver estadísticas'),
            ),
          ],
        ),
      ],
      1 => [
        _Tarjeta(
          icono: Icons.local_offer_outlined,
          titulo: 'Mis promociones',
          children: [
            const Text(
              'Crea, edita o pausa las promociones de este establecimiento.',
            ),
            FilledButton.tonalIcon(
              onPressed: () => _abrir(
                PromocionesEstablecimientoScreen(establecimiento: negocio),
              ),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Gestionar promociones'),
            ),
          ],
        ),
        _resumenWidget(
          (resumen) => widget.usuarioId == null
              ? _Campanas(resumen, _promociones!)
              : PatrociniosPropietario(
                  key: ValueKey(negocio.id),
                  negocioId: negocio.id,
                  derecho: resumen.derecho,
                  promociones: _promociones!,
                  alCambiar: () => setState(() => _cargarNegocio(negocio.id)),
                ),
        ),
      ],
      _ => [
        if (widget.mostrarCalificaciones)
          EstadisticasCalificacionesCard(
            key: ValueKey('calificaciones-${negocio.id}'),
            establecimientoId: negocio.id,
            repositorio: widget.calificacionesRepositorio,
          ),
        FutureBuilder(
          future: _resumen,
          builder: (context, snapshot) => _Estadisticas(
            nivel: snapshot.data?.derecho?.estadisticas,
            nivelConfirmado:
                snapshot.connectionState == ConnectionState.done &&
                !snapshot.hasError,
            metricas: _metricas!,
            rendimiento: _rendimiento!,
            reintentar: _refrescar,
          ),
        ),
      ],
    };
  }

  Widget _resumenWidget(Widget Function(ResumenComercial) contenido) =>
      FutureBuilder(
        future: _resumen,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _Cargando();
          }
          if (snapshot.hasError) return _Problema(snapshot.error!, _refrescar);
          return contenido(snapshot.requireData);
        },
      );

  Widget _planes(EstablecimientoModel? negocio) => FutureBuilder(
    future: _catalogo,
    builder: (context, catalogo) {
      if (catalogo.connectionState != ConnectionState.done) {
        return const _Cargando();
      }
      if (catalogo.hasError) return _Problema(catalogo.error!, _refrescar);
      return FutureBuilder(
        future: _resumen,
        builder: (context, resumen) {
          final puedePreparar =
              negocio != null &&
              _repo.permiteSimulacion &&
              resumen.connectionState == ConnectionState.done &&
              resumen.hasData &&
              resumen.data!.derecho == null &&
              !resumen.data!.compras.any((compra) => compra.intencionPendiente);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _TituloSeccion(
                'Planes comerciales',
                'Precios de referencia. Los pagos todavía no están habilitados.',
              ),
              if (catalogo.requireData.planes.isEmpty)
                const Text('Aún no hay planes disponibles.'),
              for (final plan in catalogo.requireData.planes)
                _Plan(
                  plan,
                  puedePreparar &&
                          !_enviando &&
                          catalogo.requireData.productos.any(
                            (producto) =>
                                producto.plan == plan.codigo &&
                                producto.version == plan.version,
                          )
                      ? () => _preparar(negocio, plan)
                      : null,
                ),
              if (negocio != null) ...[
                if (billingQaVisible && widget.usuarioId != null)
                  PlayQaPanel(
                    key: ValueKey((widget.usuarioId, negocio.id)),
                    flujo: FlujoPlayQa(
                      negocio: negocio.id,
                      catalogo: catalogo.requireData.productos,
                      dispositivo: PlayAndroidQa(),
                      servidor: PlaySupabaseQa(widget.usuarioId!),
                    ),
                    nombreNegocio: negocio.nombre,
                    puedeComprar:
                        resumen.hasData && resumen.requireData.derecho == null,
                    actualizarCompras: () =>
                        setState(() => _cargarNegocio(negocio.id)),
                  ),
                if (resumen.connectionState != ConnectionState.done)
                  const _Cargando()
                else if (resumen.hasError)
                  _Problema(resumen.error!, _refrescar)
                else
                  _Historial(
                    resumen.requireData,
                    (compra) => _estado(compra, negocio.id),
                  ),
              ],
            ],
          );
        },
      );
    },
  );
}
