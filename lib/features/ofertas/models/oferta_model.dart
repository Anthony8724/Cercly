/// Tipo de elemento que un establecimiento ofrece. El valor viaja tal cual a
/// la RPC `guardar_oferta_establecimiento`.
enum TipoOferta {
  producto('producto', 'Producto', 'Productos'),
  servicio('servicio', 'Servicio', 'Servicios'),
  palabraClave('palabra_clave', 'Palabra clave', 'Palabras clave');

  const TipoOferta(this.valor, this.etiqueta, this.plural);

  final String valor;
  final String etiqueta;
  final String plural;

  static TipoOferta? desdeValor(Object? valor) {
    for (final tipo in values) {
      if (tipo.valor == valor) return tipo;
    }
    return null;
  }
}

/// Límites del servidor (20261203150000), repetidos en el cliente solo para
/// avisar antes de enviar. El servidor siempre decide.
abstract final class LimitesOferta {
  static const nombreMinimo = 2;
  static const nombreMaximo = 60;
  static const palabraClaveMaxima = 40;
  static const palabrasPorClave = 3;
  static const descripcionMaxima = 160;
  static const productosYServicios = 80;
  static const palabrasClave = 20;
}

/// Recorta y colapsa espacios, igual que el servidor.
String limpiarTextoOferta(String? texto) =>
    (texto ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');

class OfertaModel {
  const OfertaModel({
    required this.id,
    required this.tipo,
    required this.nombre,
    this.descripcion = '',
    this.publicado = true,
    this.retirado = false,
  });

  final String id;
  final TipoOferta tipo;
  final String nombre;
  final String descripcion;
  final bool publicado;

  /// Retirado por moderación: el propietario solo puede eliminarlo.
  final bool retirado;

  static OfertaModel? desdeRpc(Object? fila) {
    if (fila is! Map) return null;
    final id = fila['id'];
    final tipo = TipoOferta.desdeValor(fila['tipo']);
    final nombre = fila['nombre'];
    if (id is! String || tipo == null || nombre is! String) return null;
    return OfertaModel(
      id: id,
      tipo: tipo,
      nombre: nombre,
      descripcion: fila['descripcion'] is String
          ? fila['descripcion'] as String
          : '',
      publicado: fila['publicado'] != false,
      retirado: fila['retirado'] == true,
    );
  }

  OfertaModel copiarCon({bool? publicado}) => OfertaModel(
    id: id,
    tipo: tipo,
    nombre: nombre,
    descripcion: descripcion,
    publicado: publicado ?? this.publicado,
    retirado: retirado,
  );
}

class OfertaException implements Exception {
  const OfertaException(
    this.mensaje, {
    this.codigo,
    this.faltaEnBackend = false,
  });

  final String mensaje;
  final String? codigo;
  final bool faltaEnBackend;

  bool get requiereSesion => codigo == '28000';

  @override
  String toString() => mensaje;
}
