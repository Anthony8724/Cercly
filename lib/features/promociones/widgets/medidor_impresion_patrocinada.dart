import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Mide el área pintada dentro de los clips horizontal y vertical.
class MedidorImpresionPatrocinada extends StatefulWidget {
  const MedidorImpresionPatrocinada({
    required this.activo,
    required this.alVer,
    required this.child,
    this.reloj,
    super.key,
  });

  final bool activo;
  final VoidCallback alVer;
  final Widget child;
  final Duration Function()? reloj;

  @override
  State<MedidorImpresionPatrocinada> createState() =>
      _MedidorImpresionPatrocinadaState();
}

class _MedidorImpresionPatrocinadaState
    extends State<MedidorImpresionPatrocinada> {
  static const _intervalo = Duration(milliseconds: 125);
  static const _ventana = Duration(seconds: 1);
  final _reloj = Stopwatch()..start();
  Timer? _timer;
  Duration? _desde;
  Duration? _anterior;
  bool _registrada = false;

  void _sincronizar(bool activa) {
    if (activa && !_registrada) {
      _timer ??= Timer.periodic(_intervalo, (_) => _muestrear());
    } else {
      _timer?.cancel();
      _timer = null;
      _desde = null;
      _anterior = null;
    }
  }

  void _muestrear() {
    final ahora = widget.reloj?.call() ?? _reloj.elapsed;
    final anterior = _anterior;
    _anterior = ahora;
    if (anterior != null && ahora - anterior > _intervalo * 2) _desde = null;
    if (!_mitadVisible()) {
      _desde = null;
      return;
    }
    final desde = _desde ??= ahora;
    if (ahora - desde >= _ventana) {
      _registrada = true;
      _sincronizar(false);
      widget.alVer();
    }
  }

  bool _mitadVisible() {
    final ruta = ModalRoute.of(context);
    if (ruta != null &&
        (!ruta.isCurrent ||
            (ruta.animation?.status ?? AnimationStatus.completed) !=
                AnimationStatus.completed ||
            (ruta.secondaryAnimation?.status ?? AnimationStatus.dismissed) !=
                AnimationStatus.dismissed)) {
      return false;
    }
    final objeto = context.findRenderObject();
    if (objeto is! RenderBox || !objeto.attached || !objeto.hasSize) {
      return false;
    }
    final pantalla = View.of(context);
    final area = MatrixUtils.transformRect(
      objeto.getTransformTo(null),
      Offset.zero & objeto.size,
    );
    if (area.isEmpty || !area.isFinite) return false;
    var visible = area.intersect(
      Offset.zero & (pantalla.physicalSize / pantalla.devicePixelRatio),
    );
    RenderObject hijo = objeto;
    while (hijo.parent != null) {
      final padre = hijo.parent!;
      if (padre is RenderOffstage && padre.offstage) return false;
      final clip = padre.describeApproximatePaintClip(hijo);
      if (clip != null) {
        visible = visible.intersect(
          MatrixUtils.transformRect(padre.getTransformTo(null), clip),
        );
        if (visible.isEmpty) return false;
      }
      hijo = padre;
    }
    return !visible.isEmpty &&
        visible.width * visible.height >= area.width * area.height * .5;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _reloj.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _sincronizar(widget.activo && (ModalRoute.isCurrentOf(context) ?? true));
    return widget.child;
  }
}
