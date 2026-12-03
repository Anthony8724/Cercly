/// Calificaciones por estrellas (Bloque 2).
///
/// Apagado por defecto: solo se activa con
/// `--dart-define=CERCLY_CALIFICACIONES=true` y únicamente contra un backend que
/// ya tenga la migración `20261203090000_calificaciones_establecimientos.sql`.
/// Con el flag apagado la aplicación no consulta `resumen_calificaciones` ni las
/// RPC de calificaciones, así que es compatible con Producción tal como está.
abstract final class CalificacionesOptions {
  static const habilitadas = bool.fromEnvironment('CERCLY_CALIFICACIONES');
}
