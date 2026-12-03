import '../../ugc/ugc_screen.dart';

import 'package:flutter/material.dart';

import '../../../sky/sky_backdrop.dart';
import '../../../sky/sky_logo.dart';
import '../../../sky/sky_theme.dart';

import '../../auth/services/auth_service.dart';
import '../widgets/moderacion_establecimiento_dialog.dart';
import '../../../config/calificaciones_options.dart';
import '../../calificaciones/calificaciones_disponibilidad.dart';
import '../../calificaciones/screens/calificaciones_admin_screen.dart';
import '../../calificaciones/services/calificacion_service.dart';
import 'estadisticas_administrador_screen.dart';
import '../../auth/screens/account_mode_selector.dart';
import '../../auth/screens/account_settings_screen.dart';
import '../../notificaciones/widgets/monitor_proximidad_app.dart';
import '../../preferencias/screens/mis_preferencias_screen.dart';
import '../../establecimientos/models/establecimiento_model.dart';
import '../../establecimientos/services/establecimiento_service.dart';
import '../../solicitudes_establecimientos/screens/solicitudes_administrador_screen.dart';

class PanelAdministradorScreen extends StatefulWidget {
  const PanelAdministradorScreen({
    this.mostrarCalificaciones = CalificacionesOptions.habilitadas,
    this.calificacionesRepositorio,
    super.key,
  });

  /// Acceso a las calificaciones desde la ficha (flag CERCLY_CALIFICACIONES).
  final bool mostrarCalificaciones;
  final CalificacionesGestionRepository? calificacionesRepositorio;

  @override
  State<PanelAdministradorScreen> createState() =>
      _PanelAdministradorScreenState();
}

class _PanelAdministradorScreenState extends State<PanelAdministradorScreen> {
  final EstablecimientoService _service = EstablecimientoService();
  final TextEditingController _busquedaController = TextEditingController();

  late Future<List<EstablecimientoModel>> _establecimientosFuture;
  String _estadoSeleccionado = 'pendiente';
  String _busqueda = '';
  String? _establecimientoProcesando;

  @override
  void initState() {
    super.initState();
    _cargarEstablecimientos();
  }

  @override
  void dispose() {
    _busquedaController.dispose();
    super.dispose();
  }

  void _cargarEstablecimientos() {
    _establecimientosFuture = _service.listarTodosLosEstablecimientos();
  }

  Future<void> _recargar() async {
    setState(_cargarEstablecimientos);
    await _establecimientosFuture;
  }

  Future<void> _cerrarSesion() async {
    try {
      await AuthService().signOut();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(AuthService.errorMessage(error))));
    }
  }

  Future<void> _abrirSolicitudes() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SolicitudesAdministradorScreen(),
      ),
    );

    if (mounted) {
      await _recargar();
    }
  }

  Future<void> _abrirEstadisticas() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const EstadisticasAdministradorScreen(),
      ),
    );
  }

  Future<void> _cambiarEstado(
    EstablecimientoModel establecimiento,
    String nuevoEstado,
  ) async {
    final esAprobacion = nuevoEstado == 'aprobado';

    if (_establecimientoProcesando != null) return;
    setState(() => _establecimientoProcesando = establecimiento.id);
    try {
      final decision = await showDialog<DecisionModeracion>(
        useRootNavigator: false,
        context: context,
        builder: (_) => ModeracionEstablecimientoDialog(
          nombre: establecimiento.nombre,
          aprobar: esAprobacion,
        ),
      );
      if (decision == null || !mounted) return;

      await _service.cambiarEstado(
        establecimientoId: establecimiento.id,
        nuevoEstado: nuevoEstado,
        publicar: decision.publicar,
      );

      if (!mounted) return;

      setState(() {
        _establecimientoProcesando = null;
        _cargarEstablecimientos();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            esAprobacion
                ? (decision.publicar
                      ? 'Ficha aprobada y publicada.'
                      : 'Ficha aprobada sin publicar.')
                : 'Establecimiento rechazado correctamente.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _establecimientoProcesando = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo actualizar: $error'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _establecimientoProcesando = null);
    }
  }

  String _nombreEstado(String estado) {
    switch (estado) {
      case 'aprobado':
        return 'Aprobado';
      case 'rechazado':
        return 'Rechazado';
      default:
        return 'Pendiente';
    }
  }

  Color _colorEstado(String estado) {
    switch (estado) {
      case 'aprobado':
        return SkyPalette.of(context).success;
      case 'rechazado':
        return SkyPalette.of(context).error;
      default:
        return SkyPalette.of(context).warning;
    }
  }

  Color _fondoEstado(String estado) => SkyPalette.of(context).soft;

  IconData _iconoEstado(String estado) {
    switch (estado) {
      case 'aprobado':
        return Icons.check_circle_outline_rounded;
      case 'rechazado':
        return Icons.cancel_outlined;
      default:
        return Icons.schedule_rounded;
    }
  }

  void _mostrarDetalles(EstablecimientoModel establecimiento) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (bottomSheetContext) => Container(
        decoration: BoxDecoration(
          color: SkyPalette.of(context).surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD9E2F3),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  establecimiento.nombre,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: SkyPalette.of(context).text,
                  ),
                ),
                const SizedBox(height: 18),
                _Detalle(
                  etiqueta: 'DescripciÃ³n',
                  valor: establecimiento.descripcion.isEmpty
                      ? 'Sin descripciÃ³n'
                      : establecimiento.descripcion,
                ),
                _Detalle(
                  etiqueta: 'DirecciÃ³n',
                  valor: establecimiento.direccion,
                ),
                _Detalle(
                  etiqueta: 'TelÃ©fono',
                  valor: establecimiento.telefonoPublico.isEmpty
                      ? 'Sin telÃ©fono'
                      : establecimiento.telefonoPublico,
                ),
                _Detalle(
                  etiqueta: 'CategorÃ­a',
                  valor: establecimiento.categoriaId,
                ),
                _Detalle(
                  etiqueta: 'UbicaciÃ³n',
                  valor:
                      '${establecimiento.latitud}, ${establecimiento.longitud}',
                ),
                _Detalle(
                  etiqueta: 'Zona horaria',
                  valor: establecimiento.zonaHoraria,
                ),
                _Detalle(
                  etiqueta: 'Estado',
                  valor:
                      '${_nombreEstado(establecimiento.estado)} · ${establecimiento.publicable ? 'Publicada' : 'No publicada'}',
                ),
                if (widget.mostrarCalificaciones &&
                    CalificacionesDisponibilidad.instancia.disponible) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: Key('admin-calificaciones-${establecimiento.id}'),
                      onPressed: () {
                        Navigator.of(bottomSheetContext).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => CalificacionesAdminScreen(
                              establecimientoId: establecimiento.id,
                              nombreEstablecimiento: establecimiento.nombre,
                              repositorio: widget.calificacionesRepositorio,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.star_outline_rounded),
                      label: const Text('Calificaciones'),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(bottomSheetContext).pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: SkyPalette.of(context).primary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text('Cerrar'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _accionCabecera({
    required IconData icono,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: SkyPalette.of(context).surface,
        borderRadius: BorderRadius.circular(11),
        elevation: 0,
        shadowColor: const Color(0x1A0A2A66),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(11),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: SkyPalette.of(context).border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0F0A2A66),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Icon(icono, size: 18, color: SkyPalette.of(context).text),
          ),
        ),
      ),
    );
  }

  Widget _marcaCercly() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SkyHorizontalLogo(markSize: 43, wordSize: 31, onDark: true),
        ),
        const SizedBox(height: 3),
        Text(
          'Descubre lo que te rodea',
          style: TextStyle(
            color: SkyPalette.of(context).onPrimary,
            fontSize: 8,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _cabecera(String correo) {
    return SizedBox(
      height: 323,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 175,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: SkyPalette.of(context).headerGradient,
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: -42,
                    top: -30,
                    child: Container(
                      width: 220,
                      height: 150,
                      decoration: const BoxDecoration(
                        gradient: RadialGradient(
                          colors: [Color(0xB3FFFFFF), Color(0x00FFFFFF)],
                        ),
                      ),
                    ),
                  ),
                  SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _marcaCercly()),
                          const SizedBox(width: 12),
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Ciudades más\ncercanas, historias\nmás grandes',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10.2,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 156,
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 21, 16, 14),
              decoration: BoxDecoration(
                color: SkyPalette.of(context).surface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x140A2A66),
                    blurRadius: 18,
                    offset: Offset(0, -3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Panel administrativo',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                  color: SkyPalette.of(context).text,
                                  height: 1.05,
                                  letterSpacing: -0.55,
                                ),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              'Gestión de establecimientos y solicitudes',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.2,
                                color: SkyPalette.of(context).text
                                    .withValues(alpha: 0.62),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      _accionCabecera(
                        icono: Icons.assignment_outlined,
                        tooltip: 'Solicitudes',
                        onPressed: _abrirSolicitudes,
                      ),
                      const SizedBox(width: 8),
                      _accionCabecera(
                        icono: Icons.bar_chart_rounded,
                        tooltip: 'Estadísticas',
                        onPressed: _abrirEstadisticas,
                      ),
                      const SizedBox(width: 8),
                      _accionCabecera(
                        icono: Icons.refresh_rounded,
                        tooltip: 'Actualizar',
                        onPressed: _recargar,
                      ),
                      const SizedBox(width: 8),
                      _accionCabecera(
                        icono: Icons.tune_rounded,
                        tooltip: 'Mis preferencias',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const MisPreferenciasScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _accionCabecera(
                        icono: Icons.settings_outlined,
                        tooltip: 'Configuración de cuenta',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                MonitorProximidadScope.wrapRouteIfAvailable(
                                  context: context,
                                  child: const ConfiguracionCuentaScreen(),
                                ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _accionCabecera(
                        icono: Icons.logout_rounded,
                        tooltip: 'Cerrar sesiÃ³n',
                        onPressed: _cerrarSesion,
                      ),
                    ],
                  ),
                  const SizedBox(height: 13),
                  Container(
                    width: double.infinity,
                    height: 58,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: SkyPalette.of(context).soft,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: SkyPalette.of(context).border),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x100A2A66),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: SkyPalette.of(context).soft,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            Icons.person_rounded,
                            color: SkyPalette.of(context).primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Administrador de Cercly',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: SkyPalette.of(context).text,
                                  fontSize: 12.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                correo,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: SkyPalette.of(context).muted,
                                  fontSize: 9.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 112),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: SkyPalette.of(context).soft,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_user_rounded,
                                  size: 14,
                                  color: SkyPalette.of(context).primary,
                                ),
                                SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    'Administrador',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: SkyPalette.of(context).primary,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _selectorEstado(List<EstablecimientoModel> todos) {
    int contar(String estado) => todos.where((e) => e.estado == estado).length;

    Widget opcion(String estado, String texto, IconData icono) {
      final seleccionado = _estadoSeleccionado == estado;
      final cantidad = contar(estado);

      return Expanded(
        child: InkWell(
          onTap: () => setState(() => _estadoSeleccionado = estado),
          borderRadius: BorderRadius.circular(15),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: seleccionado
                  ? SkyPalette.of(context).primary
                  : SkyPalette.of(context).surface,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: seleccionado
                    ? SkyPalette.of(context).primary
                    : SkyPalette.of(context).border,
              ),
              boxShadow: seleccionado
                  ? [
                      BoxShadow(
                        color: SkyPalette.of(context).primary
                            .withValues(alpha: 0.16),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ]
                  : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icono,
                    size: 14,
                    color: seleccionado
                        ? Colors.white
                        : SkyPalette.of(context).text,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    texto,
                    style: TextStyle(
                      color: seleccionado
                          ? Colors.white
                          : SkyPalette.of(context).text,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: seleccionado
                          ? Colors.white
                          : const Color(0xFFF0F5FD),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '$cantidad',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: SkyPalette.of(context).primary,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        opcion('pendiente', 'Pendientes', Icons.schedule_rounded),
        const SizedBox(width: 8),
        opcion('aprobado', 'Aprobados', Icons.check_circle_outline_rounded),
        const SizedBox(width: 8),
        opcion('rechazado', 'Rechazados', Icons.cancel_outlined),
      ],
    );
  }

  Widget _buscador() {
    return Container(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(17)),
        boxShadow: [
          BoxShadow(
            color: Color(0x0D102A56),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: TextField(
        controller: _busquedaController,
        onChanged: (valor) => setState(() => _busqueda = valor.trim()),
        decoration: InputDecoration(
          hintText: 'Buscar establecimiento...',
          hintStyle: TextStyle(color: SkyPalette.of(context).muted),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _busqueda.isEmpty
              ? null
              : IconButton(
                  onPressed: () {
                    _busquedaController.clear();
                    setState(() => _busqueda = '');
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
          filled: true,
          fillColor: SkyPalette.of(context).inputFill,
          contentPadding: EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(17),
            borderSide: BorderSide(color: SkyPalette.of(context).border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(17),
            borderSide: BorderSide(color: SkyPalette.of(context).border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(17),
            borderSide: BorderSide(
              color: SkyPalette.of(context).primary,
              width: 1.4,
            ),
          ),
        ),
      ),
    );
  }

  Widget _accionesTarjeta(EstablecimientoModel establecimiento) {
    if (_establecimientoProcesando == establecimiento.id) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }

    if (establecimiento.estado == 'pendiente') {
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: () => _cambiarEstado(establecimiento, 'rechazado'),
            icon: const Icon(Icons.close_rounded, size: 17),
            label: const Text('Rechazar'),
            style: OutlinedButton.styleFrom(
              foregroundColor: SkyPalette.of(context).error,
              side: BorderSide(color: SkyPalette.of(context).error),
            ),
          ),
          FilledButton.icon(
            onPressed: () => _cambiarEstado(establecimiento, 'aprobado'),
            icon: const Icon(Icons.check_rounded, size: 17),
            label: const Text('Aprobar'),
          ),
        ],
      );
    }

    if (establecimiento.estado == 'aprobado' && !establecimiento.publicable) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: () => _cambiarEstado(establecimiento, 'aprobado'),
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('Publicar ficha aprobada'),
          ),
          OutlinedButton(
            onPressed: () => _cambiarEstado(establecimiento, 'rechazado'),
            child: const Text('Rechazar'),
          ),
        ],
      );
    }

    final volverAprobado = establecimiento.estado == 'rechazado';
    return SizedBox(
      width: double.infinity,
      child: volverAprobado
          ? FilledButton.icon(
              onPressed: () => _cambiarEstado(establecimiento, 'aprobado'),
              icon: const Icon(Icons.check_rounded, size: 17),
              label: const Text('Cambiar a aprobado'),
              style: FilledButton.styleFrom(
                backgroundColor: SkyPalette.of(context).primary,
              ),
            )
          : OutlinedButton.icon(
              onPressed: () => _cambiarEstado(establecimiento, 'rechazado'),
              icon: const Icon(Icons.block_rounded, size: 17),
              label: const Text('Cambiar a rechazado'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFE5484D),
              ),
            ),
    );
  }

  Widget _tarjetaEstablecimiento(EstablecimientoModel establecimiento) {
    final color = _colorEstado(establecimiento.estado);

    return Container(
      margin: const EdgeInsets.only(bottom: 13),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: SkyPalette.of(context).surface,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: SkyPalette.of(context).border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A102A56),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: SkyPalette.of(context).soft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.storefront_rounded,
                  color: SkyPalette.of(context).primary,
                  size: 27,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      establecimiento.nombre,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: SkyPalette.of(context).text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 15,
                          color: SkyPalette.of(context).muted,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            establecimiento.direccion,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: SkyPalette.of(context).muted,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: _fondoEstado(establecimiento.estado),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _iconoEstado(establecimiento.estado),
                      size: 13,
                      color: color,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _nombreEstado(establecimiento.estado),
                      style: TextStyle(
                        color: color,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            establecimiento.descripcion.isEmpty
                ? 'Sin descripciÃ³n disponible.'
                : establecimiento.descripcion,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: SkyPalette.of(context).muted,
              height: 1.35,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => _mostrarDetalles(establecimiento),
            icon: const Icon(Icons.visibility_outlined, size: 17),
            label: const Text('Ver detalles'),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(height: 8),
          _accionesTarjeta(establecimiento),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final correo = AuthService().currentUser?.email ?? 'Sin correo';
    final sky = SkyPalette.of(context);
    final modes =
        AccountModeScope.maybeOf(context)?.capabilities.availableModes.length ??
        0;

    return Scaffold(
      backgroundColor: sky.background,
      floatingActionButton: modes > 1
          ? Material(
              elevation: 4,
              color: sky.surface,
              shape: const CircleBorder(),
              child: const AccountModeSelector(compact: true),
            )
          : null,
      body: SkySurface(
        child: RefreshIndicator(
          onRefresh: _recargar,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _cabecera(correo)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton.icon(
                    key: const Key('administrar-denuncias-ugc'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const UgcScreen(administracion: true),
                      ),
                    ),
                    icon: const Icon(Icons.shield_outlined),
                    label: const Text('Denuncias y moderación'),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                sliver: SliverToBoxAdapter(
                  child: FutureBuilder<List<EstablecimientoModel>>(
                    future: _establecimientosFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 70),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }

                      if (snapshot.hasError) {
                        return _MensajePanel(
                          icono: Icons.error_outline_rounded,
                          mensaje:
                              'No se pudieron cargar los establecimientos.\n${snapshot.error}',
                          boton: 'Reintentar',
                          onPressed: _recargar,
                        );
                      }

                      final todos = snapshot.data ?? <EstablecimientoModel>[];
                      final consulta = _busqueda.toLowerCase();
                      final establecimientos = todos.where((establecimiento) {
                        final coincideEstado =
                            establecimiento.estado == _estadoSeleccionado;
                        final coincideBusqueda =
                            consulta.isEmpty ||
                            establecimiento.nombre.toLowerCase().contains(
                              consulta,
                            ) ||
                            establecimiento.direccion.toLowerCase().contains(
                              consulta,
                            );
                        return coincideEstado && coincideBusqueda;
                      }).toList();

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _selectorEstado(todos),
                          const SizedBox(height: 15),
                          _buscador(),
                          const SizedBox(height: 15),
                          Text(
                            '${establecimientos.length} ${establecimientos.length == 1 ? 'establecimiento' : 'establecimientos'}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: SkyPalette.of(context).text,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 7),
                          if (establecimientos.isEmpty)
                            _MensajePanel(
                              icono: _busqueda.isEmpty
                                  ? _iconoEstado(_estadoSeleccionado)
                                  : Icons.search_off_rounded,
                              mensaje: _busqueda.isEmpty
                                  ? 'No hay establecimientos ${_nombreEstado(_estadoSeleccionado).toLowerCase()}s.'
                                  : 'No encontramos resultados para â€œ$_busquedaâ€.',
                            )
                          else
                            ...establecimientos.map(_tarjetaEstablecimiento),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Detalle extends StatelessWidget {
  const _Detalle({required this.etiqueta, required this.valor});

  final String etiqueta;
  final String valor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: SkyPalette.of(context).soft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            etiqueta,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: SkyPalette.of(context).text,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          Text(valor, style: TextStyle(color: SkyPalette.of(context).muted)),
        ],
      ),
    );
  }
}

class _MensajePanel extends StatelessWidget {
  const _MensajePanel({
    required this.icono,
    required this.mensaje,
    this.boton,
    this.onPressed,
  });

  final IconData icono;
  final String mensaje;
  final String? boton;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: SkyPalette.of(context).surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: SkyPalette.of(context).border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: SkyPalette.of(context).soft,
              shape: BoxShape.circle,
            ),
            child: Icon(icono, size: 29, color: SkyPalette.of(context).accent),
          ),
          const SizedBox(height: 14),
          Text(
            mensaje,
            textAlign: TextAlign.center,
            style: TextStyle(color: SkyPalette.of(context).muted, height: 1.4),
          ),
          if (boton != null && onPressed != null) ...[
            const SizedBox(height: 16),
            FilledButton(onPressed: onPressed, child: Text(boton!)),
          ],
        ],
      ),
    );
  }
}
