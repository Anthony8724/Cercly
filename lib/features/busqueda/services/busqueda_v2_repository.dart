import '../../establecimientos/models/establecimiento_publico_model.dart';
import '../models/busqueda_models.dart';

/// Buscador v2 (`buscar_establecimientos_v2`) y sugerencias
/// (`sugerencias_busqueda`). Lanza [BusquedaV2NoDisponible] si el backend no
/// tiene las RPC, para que Explorar vuelva al buscador anterior.
abstract interface class BusquedaV2Repository {
  Future<List<EstablecimientoPublicoModel>> buscarV2({
    required String texto,
    double? latitud,
    double? longitud,
    int? radioMetros,
    String? categoriaId,
    List<String>? subcategoriaIds,
    bool soloPromociones = false,
    int limite = 20,
    int desplazamiento = 0,
  });

  Future<List<SugerenciaBusqueda>> sugerencias(String prefijo);
}
