import 'package:flutter/material.dart';

import '../../../config/actualizacion_103.dart';
import '../services/production_geofencing_service.dart';

class ProductionProximitySection extends StatefulWidget {
  const ProductionProximitySection({super.key});
  @override
  State<ProductionProximitySection> createState() =>
      _ProductionProximitySectionState();
}

class _ProductionProximitySectionState extends State<ProductionProximitySection>
    with WidgetsBindingObserver {
  final _service = ProductionGeofencingService();
  Map<Object?, Object?> _status = {};
  bool _busy = false;
  String _message = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final s = await _service.status();
      if (mounted) setState(() => _status = s);
    } catch (_) {
      if (mounted) setState(() => _message = 'No se pudo consultar Android.');
    }
  }

  Future<void> _activate() async {
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Alertas aunque Cercly esté cerrada'),
        content: const Text(
          'Cercly recopila tu ubicación, incluso cuando la aplicación está cerrada o no se está usando, para avisarte gratis de promociones orgánicas cercanas. Al entrar en una zona, se usa tu posición para confirmar la cercanía y consultar la promoción vigente. No registramos recorridos ni usamos esta ubicación para segmentar anuncios. Puedes desactivar estas alertas y revocar el permiso en Ajustes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Ahora no'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Acepto activar'),
          ),
        ],
      ),
    );
    if (accept != true || !mounted) return;
    await _run(() async {
      if (!await _service.setConsent(true)) {
        return 'No se pudo guardar el consentimiento.';
      }
      final s = await _service.status();
      if (s['precise'] != true || s['notifications'] != true) {
        await _service.requestForegroundPermissions();
        return 'Acepta los permisos de ubicación precisa y notificaciones. Al volver, continúa con el permiso de segundo plano.';
      }
      if (s['background'] == true) {
        final resultado = await _service.synchronize(automatic: true);

        return resultado == 'accepted_by_gms' || resultado == 'sync_recent'
            ? 'Alertas automáticas activadas.'
            : 'Consentimiento guardado. Sincronización: $resultado';
      }

      return 'Consentimiento guardado. Ahora concede por separado el permiso de ubicación en segundo plano.';
    });
  }

  Future<void> _run(Future<String> Function() operation) async {
    setState(() => _busy = true);
    try {
      final message = await operation();
      if (mounted) setState(() => _message = message);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'No se pudo completar la operación.');
      }
    } finally {
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ProductionGeofencingService.enabledBuild) {
      return const SizedBox.shrink();
    }
    final disponible =
        !Actualizacion103.geofencingIncluido ||
        context
                .dependOnInheritedWidgetOfExactType<Actualizacion103Scope>()
                ?.notifier
                ?.value
                .geofencing ==
            true;
    String state(String key) => _status[key] == true ? 'sí' : 'no';
    final checked = _status['checkedAt'] as int? ?? 0;
    final permisosPrevios =
        _status['precise'] == true && _status['notifications'] == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Alertas de promociones en segundo plano',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const Text(
              'Alertas gratuitas y opcionales. Cercly registra hasta 20 zonas cercanas. Los avisos dependen de Android y requieren conexión. Si cambias de ciudad, actualiza las zonas.',
            ),
            Text(
              'Ubicación precisa: ${state('precise')}. Todo el tiempo: ${state('background')}. Notificaciones: ${state('notifications')}. Servicios de ubicación: ${state('location')}. Google Play Services: ${state('gms')}.',
            ),
            Text(
              'Consentimiento: ${state('consent')}. Zonas guardadas vigentes: ${_status['zoneCount'] ?? 0}. Registro: ${_status['registration'] ?? 'sin consultar'}.',
            ),
            const Text(
              'Una aceptación de Google Play Services no prueba que la zona siga activa; Android no ofrece una lista para verificarlo.',
            ),
            if (checked > 0)
              Text(
                'Última comprobación: ${DateTime.fromMillisecondsSinceEpoch(checked)}. Resultado: ${_status['result']}.',
              ),
            if (!disponible)
              const Text(
                'El servicio de segundo plano no está disponible temporalmente.',
              ),
            if (_status['consent'] != true)
              FilledButton(
                onPressed: _busy || !disponible ? null : _activate,
                child: const Text('Activar segundo plano'),
              )
            else ...[
              if (!permisosPrevios)
                OutlinedButton(
                  onPressed: _busy || !disponible
                      ? null
                      : () => _run(() async {
                          await _service.requestForegroundPermissions();
                          return 'Permite la ubicación precisa y las notificaciones. Si Android ya no muestra el aviso, revisa los permisos en Ajustes.';
                        }),
                  child: const Text('Conceder permisos de ubicación y avisos'),
                )
              else if (_status['background'] != true)
                OutlinedButton(
                  onPressed: _busy || !disponible
                      ? null
                      : () => _run(() async {
                          await _service.requestBackgroundPermission();
                          return 'En Ajustes de Cercly, selecciona Ubicación → Permitir todo el tiempo. Vuelve a la app para comprobar el permiso.';
                        }),
                  child: const Text('Configurar ubicación en segundo plano'),
                ),
              if (_status['foregroundAlerts'] != true)
                const Text(
                  'Activa las alertas del Radar para registrar zonas.',
                ),
              FilledButton(
                onPressed:
                    _busy ||
                        !disponible ||
                        !permisosPrevios ||
                        _status['background'] != true ||
                        _status['foregroundAlerts'] != true
                    ? null
                    : () => _run(() async {
                        final r = await _service.synchronize();
                        return switch (r) {
                          'accepted_by_gms' => 'Google Play Services aceptó las zonas. No garantiza una entrega inmediata.',
                          'no_eligible_zones' => 'No hay promociones elegibles cercanas. Se retiraron las zonas anteriores.',
                          'authorization_required' => 'Faltan permisos, alertas activas, ubicación o Google Play Services.',
                          'location_unavailable' => 'No hay ubicación suficientemente precisa. Inténtalo al recibir una posición mejor.',
                          _ => 'No se confirmó el registro ($r).',
                        };
                      }),
                child: const Text('Actualizar zonas cercanas'),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        if (!await _service.setConsent(false)) {
                          return 'No se pudo guardar la desactivación.';
                        }
                        return 'Alertas de segundo plano desactivadas. Retirada de zonas solicitada a Android.';
                      }),
                child: const Text('Desactivar segundo plano'),
              ),
            ],
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () async => await _service.openSettings()
                          ? 'Revisa Ubicación y Notificaciones en Ajustes Android.'
                          : 'Abre Ajustes del teléfono → Aplicaciones → Cercly → Permisos.',
                    ),
              child: const Text('Abrir Ajustes Android'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_message.isNotEmpty) Text(_message),
          ],
        ),
      ),
    );
  }
}
