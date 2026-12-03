/// Productos, servicios y palabras clave en el panel del propietario (Bloque 3).
///
/// Apagado por defecto: solo se activa con `--dart-define=CERCLY_OFERTAS=true`
/// y únicamente contra un backend que ya tenga la migración
/// `20261203150000_ofertas_establecimientos.sql`. Con el flag apagado el panel
/// no muestra la sección ni llama a sus RPC.
abstract final class OfertasOptions {
  static const habilitadas = bool.fromEnvironment('CERCLY_OFERTAS');
}
