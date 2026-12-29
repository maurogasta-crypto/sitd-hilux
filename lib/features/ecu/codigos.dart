/// Los códigos de falla que tiene guardados la ECU (`sitd-62`).
///
/// Leerlos es leer: **borrarlos no se puede**, ni acá ni en la placa (`04` y
/// `14` no están en la lista de lo que se deja pedir).
library;

import 'fuente_ecu.dart';
import 'kwp.dart';

class CodigosDeFalla {
  /// Los que prendieron la luz, o podrían haberla prendido.
  final List<String> guardados;

  /// Los que la ECU vio una vez y está esperando volver a ver.
  final List<String> pendientes;

  /// Lo que contestó, tal cual, por si la cuenta de acá no es la de esta ECU.
  final Map<String, String> crudo;

  /// Salieron del pedido propio de Toyota: el orden de los bytes de esa
  /// respuesta no se comprobó todavía contra esta camioneta.
  final bool sinComprobar;

  const CodigosDeFalla({
    this.guardados = const [],
    this.pendientes = const [],
    this.crudo = const {},
    this.sinComprobar = false,
  });

  /// La ECU no contestó a ninguna de las formas de preguntar.
  bool get callada => crudo.isEmpty;

  Map<String, dynamic> aMapa() => {
    'guardados': guardados,
    'pendientes': pendientes,
    'respuestas': crudo,
    'sinComprobar': sinComprobar,
  };
}

/// Dos bytes por código. Los dos bits altos dicen la letra: motor, chasis,
/// carrocería o red. `00 00` es relleno.
List<String> codigosEn(List<int> bytes) => [
  for (var i = 0; i + 1 < bytes.length; i += 2)
    if (bytes[i] != 0 || bytes[i + 1] != 0)
      '${'PCBU'[bytes[i] >> 6]}${(bytes[i] >> 4) & 3}'
              '${(bytes[i] & 0xF).toRadixString(16)}'
              '${bytes[i + 1].toRadixString(16).padLeft(2, '0')}'
          .toUpperCase(),
];

/// Pregunta de las dos maneras: la normalizada y, si no la entiende, la de
/// Toyota. La [ecu] ya tiene que estar conectada.
Future<CodigosDeFalla> leerCodigos(FuenteDeEcu ecu) async {
  final crudo = <String, String>{};
  Future<List<int>?> pedir(List<int> p) async {
    final r = await ecu.pedir(p);
    if (r != null) crudo[enHexa(p).replaceAll(' ', '')] = enHexa(r);
    return r;
  }

  final a = await pedir(const [0x03]);
  final b = await pedir(const [0x07]);
  if (a != null || b != null) {
    return CodigosDeFalla(
      guardados: codigosEn(a?.sublist(1) ?? const []),
      pendientes: codigosEn(b?.sublist(1) ?? const []),
      crudo: crudo,
    );
  }
  final t = await pedir(const [0x13]) ?? await pedir(const [0x13, 0xFF, 0x00]);
  return CodigosDeFalla(
    guardados: codigosEn(t?.sublist(1) ?? const []),
    crudo: crudo,
    sinComprobar: t != null,
  );
}
