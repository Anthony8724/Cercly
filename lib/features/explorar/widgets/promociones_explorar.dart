import '../../ugc/ugc_service.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../sky/sky_theme.dart';

import '../../establecimientos/models/establecimiento_publico_model.dart';
import '../../establecimientos/services/establecimiento_publico_service.dart';
import '../../promociones/models/promocion_destacada_model.dart';
import '../../promociones/services/promociones_destacadas_publicas_service.dart';
import '../../promociones/widgets/medidor_impresion_patrocinada.dart';

typedef CargarPromocionesExplorar =
    Future<List<PromocionDestacadaModel>> Function();

class PromocionesExplorar extends StatefulWidget {
  const PromocionesExplorar({
    required this.establecimientos,
    required this.onEstablecimiento,
    this.onVerTodas,
    this.onOferta,
    this.validarPatrocinio,
    this.titulo = 'Promociones destacadas',
    this.visible = true,
    this.categoriaId,
    this.subcategoriaId,
    this.busqueda,
    this.cargarPromociones,
    this.patrocinioRemoto = false,
    this.superficie = 'inicio',
    this.ciudad = 'Tulcán',
    this.provincia = 'Carchi',
    this.revisionRecarga = 0,
    this.resolverEstablecimiento,
    this.latitudUsuario,
    this.longitudUsuario,
    this.radioMaximoMetros,
    super.key,
  });

  final List<EstablecimientoPublicoModel> establecimientos;
  final ValueChanged<EstablecimientoPublicoModel> onEstablecimiento;
  final VoidCallback? onVerTodas;
  final void Function(EstablecimientoPublicoModel, String, VoidCallback?)?
  onOferta;
  final Future<bool> Function(String asignacionId)? validarPatrocinio;
  final String titulo;
  final bool visible;
  final String? categoriaId, subcategoriaId, busqueda;
  final CargarPromocionesExplorar? cargarPromociones;
  final bool patrocinioRemoto;
  final String superficie, ciudad, provincia;

  /// Cambia exclusivamente cuando se solicita una recarga explicita.
  final int revisionRecarga;
  final Future<EstablecimientoPublicoModel?> Function(String id)?
  resolverEstablecimiento;
  final double? latitudUsuario;
  final double? longitudUsuario;
  final double? radioMaximoMetros;

  @override
  State<PromocionesExplorar> createState() => _PromocionesExplorarState();
}

class _PromocionesExplorarState extends State<PromocionesExplorar>
    with WidgetsBindingObserver {
  List<PromocionDestacadaModel> _promociones = const [];
  bool _cargando = false;
  bool _error = false;
  int _version = 0;
  Timer? _temporizadorGps;
  Timer? _vigencia;
  bool _enPrimerPlano = true;
  late final _catalogo = PromocionesDestacadasPublicasService();
  final _impresas = <String>{};
  int? _diaComercial;

  bool get _puedeMedir =>
      widget.patrocinioRemoto && widget.visible && _enPrimerPlano;

  Future<void> _registrar(
    PromocionDestacadaModel promocion,
    String tipo,
  ) async {
    final token = promocion.exposicion;
    if (!_puedeMedir ||
        token == null ||
        !promocion.patrocinioVigenteEn(DateTime.now())) {
      return;
    }
    final asignacion = promocion.asignacionId;
    if (tipo == 'impresion' && _impresas.contains(asignacion)) return;
    final registrado = await _catalogo.registrarEvento(token, tipo);
    if (registrado && tipo == 'impresion' && asignacion != null && mounted) {
      _impresas.add(asignacion);
    }
  }

  bool get _validacionRemota =>
      widget.patrocinioRemoto || widget.validarPatrocinio != null;
  String? _abriendoId;

  Future<void> _abrir(PromocionDestacadaModel promocion) async {
    final id = promocion.establecimientoId;
    // Una única navegación pendiente, incluso si varias promociones pertenecen
    // al mismo negocio. Revalidar evita abrir una ficha retirada desde la carga.
    if (_abriendoId != null) return;
    setState(() => _abriendoId = id);
    try {
      final asignacion = promocion.asignacionId;
      final validar =
          widget.validarPatrocinio ??
          (widget.patrocinioRemoto ? _catalogo.sigueVisible : null);
      final version = _version;
      if (asignacion != null &&
          (validar == null || !await validar(asignacion))) {
        if (mounted) _cargar();
        return;
      }
      final resolver = widget.resolverEstablecimiento;
      final establecimiento = resolver != null
          ? await resolver(id)
          : await EstablecimientoPublicoService().obtenerPorId(
              id,
              latitudUsuario: widget.latitudUsuario,
              longitudUsuario: widget.longitudUsuario,
            );
      if (!mounted || version != _version || !widget.visible) return;
      if (asignacion != null &&
          (!promocion.patrocinioVigenteEn(DateTime.now()) ||
              !await validar!(asignacion))) {
        if (mounted) _cargar();
        return;
      }
      if (!mounted || version != _version || !widget.visible) return;
      if (establecimiento == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Este establecimiento ya no está disponible públicamente.',
            ),
          ),
        );
      } else {
        if (asignacion != null && widget.onOferta != null) {
          if (establecimiento.promociones.any(
            (item) => item.id == promocion.id,
          )) {
            widget.onOferta!(
              establecimiento,
              promocion.id,
              promocion.exposicion == null
                  ? null
                  : () => _registrar(promocion, 'apertura'),
            );
          } else {
            _cargar();
          }
        } else {
          widget.onEstablecimiento(establecimiento);
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo abrir el establecimiento. Inténtalo de nuevo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _abriendoId = null);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UgcService.cambios.addListener(_cambioUgc);
    _cargar();
  }

  @override
  void didUpdateWidget(covariant PromocionesExplorar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      _cargar();
      return;
    }
    if (!widget.visible) return;
    // La lista de establecimientos complementa las tarjetas y no requiere
    // consultar nuevamente campañas patrocinadas.
    final gpsAntes =
        oldWidget.latitudUsuario != null && oldWidget.longitudUsuario != null;
    final gpsAhora =
        widget.latitudUsuario != null && widget.longitudUsuario != null;
    final cambioGps =
        oldWidget.latitudUsuario != widget.latitudUsuario ||
        oldWidget.longitudUsuario != widget.longitudUsuario;
    final cambioRadio =
        oldWidget.radioMaximoMetros != widget.radioMaximoMetros &&
        (gpsAntes || gpsAhora);
    final cambioCargador =
        oldWidget.cargarPromociones != widget.cargarPromociones;

    // Cambio de radio, origen de datos y concesión/revocación de GPS:
    // actualizar inmediatamente, sin reutilizar una posición obsoleta.
    if (cambioRadio ||
        oldWidget.categoriaId != widget.categoriaId ||
        oldWidget.subcategoriaId != widget.subcategoriaId ||
        oldWidget.ciudad != widget.ciudad ||
        oldWidget.provincia != widget.provincia ||
        cambioCargador ||
        oldWidget.revisionRecarga != widget.revisionRecarga ||
        (cambioGps && gpsAntes != gpsAhora)) {
      _temporizadorGps?.cancel();
      _vigencia?.cancel();
      ++_version;
      _cargar();
    } else if (cambioGps || oldWidget.busqueda != widget.busqueda) {
      // Invalida la petición pendiente ahora, no tras el debounce.
      _temporizadorGps?.cancel();
      _vigencia?.cancel();
      ++_version;
      setState(() {
        _promociones = const [];
        _cargando = true;
        _error = false;
      });
      _temporizadorGps = Timer(const Duration(milliseconds: 350), _cargar);
    }
  }

  void _cambioUgc() {
    if (mounted) {
      setState(() => _promociones = const []);
      _cargar();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    if (!_validacionRemota) return;
    final activo = estado == AppLifecycleState.resumed;
    if (_enPrimerPlano != activo) {
      _enPrimerPlano = activo;
      _cargar();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vigencia?.cancel();
    UgcService.cambios.removeListener(_cambioUgc);
    _temporizadorGps?.cancel();
    ++_version;
    super.dispose();
  }

  Future<void> _cargar() async {
    _temporizadorGps?.cancel();
    _vigencia?.cancel();
    final version = ++_version;
    _promociones = const [];
    _error = false;

    if (mounted) {
      setState(() => _cargando = widget.visible && _enPrimerPlano);
    } else {
      _cargando = true;
    }

    if (!widget.visible || !_enPrimerPlano) return;

    try {
      final conGps =
          widget.latitudUsuario != null && widget.longitudUsuario != null;
      final promociones =
          await (widget.cargarPromociones?.call() ??
              _catalogo.listarVigentes(
                superficie: widget.superficie,
                latitudUsuario: widget.latitudUsuario,
                longitudUsuario: widget.longitudUsuario,
                radioMaximoMetros: conGps ? widget.radioMaximoMetros : null,
                ciudad: conGps ? null : widget.ciudad,
                provincia: conGps ? null : widget.provincia,
                categoriaId: widget.categoriaId,
                subcategoriaId: widget.subcategoriaId,
                busqueda: widget.busqueda,
                limite: widget.superficie == 'inicio' ? 8 : 20,
              ));

      if (!mounted || version != _version) return;
      setState(() {
        _promociones = promociones;
        _cargando = false;
      });
      if (_validacionRemota) _programarValidacion(promociones);
    } catch (_) {
      if (!mounted || version != _version) return;
      setState(() {
        _error = true;
        _cargando = false;
      });
    }
  }

  void _programarValidacion(List<PromocionDestacadaModel> promociones) {
    final ahora = DateTime.now();
    var espera = const Duration(seconds: 30);
    for (final promocion in promociones) {
      final resta = promocion.vencePatrocinio?.difference(ahora);
      if (resta != null && resta > Duration.zero && resta < espera) {
        espera = resta;
      }
    }
    _vigencia = Timer(espera, _cargar);
  }

  EstablecimientoPublicoModel? _establecimientoCargado(String id) {
    for (final establecimiento in widget.establecimientos) {
      if (establecimiento.id == id) return establecimiento;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    if (_cargando) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: LinearProgressIndicator(key: Key('promociones-loading')),
      );
    }

    if (_error) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('promociones-reintentar'),
          onPressed: _cargar,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('No pudimos cargar promociones. Reintentar'),
        ),
      );
    }

    final ahora = DateTime.now();
    final dia =
        ahora
            .toUtc()
            .subtract(const Duration(hours: 5))
            .millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    if (_diaComercial != dia) {
      _diaComercial = dia;
      _impresas.clear();
    }
    final promociones = _promociones
        .where((promocion) => promocion.patrocinioVigenteEn(ahora))
        .toList(growable: false);

    if (promociones.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(Icons.star_rounded, color: sky.primary, size: 23),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                widget.titulo,
                style: TextStyle(
                  color: sky.text,
                  fontSize: 18,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.25,
                ),
              ),
            ),
            if (widget.onVerTodas != null)
              TextButton(
                key: const Key('ver-todas-promociones'),
                onPressed: widget.onVerTodas,
                style: TextButton.styleFrom(
                  foregroundColor: sky.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Ver todas',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(width: 2),
                    Icon(Icons.chevron_right_rounded, size: 17),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 178,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: promociones.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final promocion = promociones[index];
              final establecimiento = _establecimientoCargado(
                promocion.establecimientoId,
              );

              final tarjeta = _TarjetaPromocion(
                key: Key('promocion-${promocion.id}'),
                establecimiento: establecimiento,
                promocion: promocion,
                cargando: _abriendoId == promocion.establecimientoId,
                onTap: _abriendoId != null ? null : () => _abrir(promocion),
              );
              if (!_puedeMedir ||
                  promocion.exposicion == null ||
                  _impresas.contains(promocion.asignacionId)) {
                return tarjeta;
              }
              return MedidorImpresionPatrocinada(
                key: ValueKey((promocion.asignacionId, _version)),
                activo: true,
                alVer: () => _registrar(promocion, 'impresion'),
                child: tarjeta,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TarjetaPromocion extends StatelessWidget {
  const _TarjetaPromocion({
    required this.establecimiento,
    required this.promocion,
    required this.onTap,
    required this.cargando,
    super.key,
  });

  final EstablecimientoPublicoModel? establecimiento;
  final PromocionDestacadaModel promocion;
  final VoidCallback? onTap;
  final bool cargando;

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    final nombreEstablecimiento =
        establecimiento?.nombre ?? promocion.establecimientoNombre;
    final distancia = establecimiento?.distanciaFormateada.isNotEmpty == true
        ? establecimiento!.distanciaFormateada
        : promocion.distanciaFormateada;

    return SizedBox(
      width: 148,
      child: Material(
        color: sky.surface,
        elevation: 1,
        shadowColor: const Color(0x241769FF),
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 88,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _ImagenPromocion(
                      promocion: promocion,
                      establecimiento: establecimiento,
                    ),
                    if (cargando)
                      const Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: 'Abriendo establecimiento',
                        ),
                      ),
                    Positioned(
                      bottom: 7,
                      left: 7,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xE8192846),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          child: Text(
                            'Patrocinado',
                            key: Key('patrocinado-${promocion.id}'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 7,
                      right: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _colorEtiqueta(promocion.id.hashCode),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 5,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Text(
                          _etiqueta(promocion),
                          maxLines: 1,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        promocion.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: sky.text,
                          fontSize: 12.5,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        nombreEstablecimiento,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: sky.muted,
                          fontSize: 10.5,
                          height: 1.05,
                        ),
                      ),
                      const Spacer(),
                      if (distancia.isNotEmpty)
                        Row(
                          children: [
                            Icon(
                              Icons.location_on_rounded,
                              color: sky.muted,
                              size: 13,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              'a $distancia',
                              style: TextStyle(
                                color: sky.muted,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _etiqueta(PromocionDestacadaModel promocion) {
    final contenido = '${promocion.titulo} ${promocion.descripcion}';
    final porcentaje = RegExp(r'\b\d{1,2}\s*%').firstMatch(contenido)?.group(0);
    if (porcentaje != null) return porcentaje.replaceAll(' ', '');

    final dosPorUno = RegExp(r'\b2\s*[xX]\s*1\b')
        .firstMatch(contenido)
        ?.group(0);
    if (dosPorUno != null) {
      return dosPorUno.replaceAll(' ', '').toLowerCase();
    }

    return 'Promo';
  }

  static Color _colorEtiqueta(int semilla) {
    const colores = [Color(0xFFF04452), Color(0xFFCF2CC9), Color(0xFF1769FF)];
    return colores[semilla.abs() % colores.length];
  }
}

class _ImagenPromocion extends StatelessWidget {
  const _ImagenPromocion({
    required this.promocion,
    required this.establecimiento,
  });

  final PromocionDestacadaModel promocion;
  final EstablecimientoPublicoModel? establecimiento;

  @override
  Widget build(BuildContext context) {
    final urlPromocion = promocion.urlImagen;
    if (urlPromocion != null && urlPromocion.isNotEmpty) {
      return Image.network(
        urlPromocion,
        fit: BoxFit.cover,
        cacheWidth: 420,
        errorBuilder: (_, _, _) =>
            _FallbackImagen(establecimiento: establecimiento),
      );
    }
    return _FallbackImagen(establecimiento: establecimiento);
  }
}

class _FallbackImagen extends StatelessWidget {
  const _FallbackImagen({required this.establecimiento});

  final EstablecimientoPublicoModel? establecimiento;

  @override
  Widget build(BuildContext context) {
    final url = establecimiento?.urlFotoPortada;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: 420,
        errorBuilder: (_, _, _) => const _SinImagen(),
      );
    }
    return const _SinImagen();
  }
}

class _SinImagen extends StatelessWidget {
  const _SinImagen();

  @override
  Widget build(BuildContext context) {
    final sky = SkyPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [sky.soft, sky.border],
        ),
      ),
      child: Center(
        child: Icon(Icons.local_offer_outlined, color: sky.primary, size: 32),
      ),
    );
  }
}
