/// Buscador v2 en Explorar (Bloque 5).
///
/// Apagado por defecto: solo se activa con
/// `--dart-define=CERCLY_BUSQUEDA_V2=true` y únicamente contra un backend que ya
/// tenga `20261203120000_busqueda_establecimientos_v2.sql` (y, para productos y
/// servicios, `20261203150000`). Con el flag apagado la búsqueda usa
/// exactamente el flujo anterior. Si la RPC no existe en el backend, la sesión
/// vuelve sola al buscador anterior.
abstract final class BusquedaOptions {
  static const v2Habilitada = bool.fromEnvironment('CERCLY_BUSQUEDA_V2');
}
