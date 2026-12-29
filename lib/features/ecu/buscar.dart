/// Encontrar en qué dato de la ECU está una señal (`sitd-61`).
///
/// No hay una tabla publicada para esta ECU que diga dónde viene el pedal, el
/// freno o el aire. Pero se la puede encontrar sin cortar un cable: se lee
/// todo con la cosa suelta, todo con la cosa puesta, y todo otra vez suelta.
/// Lo que cambió y volvió es la señal.
library;

import 'fuente_ecu.dart';
import 'kwp.dart';

typedef Foto = Map<String, List<int>>;

/// Lee [pedidos] (`21AD`, `010C`…) [veces] veces.
Future<List<Foto>> fotos(
  FuenteDeEcu ecu,
  Iterable<String> pedidos, {
  int veces = 2,
}) async {
  final salen = <Foto>[];
  for (var v = 0; v < veces; v++) {
    final f = <String, List<int>>{};
    for (final p in pedidos) {
      final d = deHexa(p);
      final r = d == null ? null : await ecu.pedir(d);
      if (r != null) f[p] = r;
    }
    salen.add(f);
  }
  return salen;
}

/// De un relevamiento, lo que tiene sentido volver a leer: los datos en vivo,
/// y no las listas de lo que la ECU tiene.
List<String> pedidosEnVivo(Map<String, String> relevamiento) => [
  for (final e in relevamiento.entries)
    if ((e.key.startsWith('21') || e.key.startsWith('01')) &&
        e.key.length == 4 &&
        int.parse(e.key.substring(2), radix: 16) % 0x20 != 0)
      e.key,
];

class Cambio {
  final String pedido;

  /// Contando desde el primer byte de datos, igual que en `bloques.dart`.
  final int byte;
  final int suelto;
  final int puesto;

  const Cambio(this.pedido, this.byte, this.suelto, this.puesto);

  /// Una llave (freno, aire) cambia un solo bit; un pedal cambia el número.
  bool get esLlave {
    final x = suelto ^ puesto;
    return x != 0 && x & (x - 1) == 0;
  }

  Map<String, dynamic> aMapa() => {
    'pedido': pedido,
    'byte': byte,
    'suelto': suelto,
    'puesto': puesto,
  };

  @override
  String toString() =>
      '$pedido, byte $byte: de $suelto a $puesto'
      '${esLlave ? ' (una llave)' : ''}';
}

/// Los bytes que estuvieron en otro rango mientras la cosa estuvo puesta y
/// volvieron al soltarla. Los que tiemblan solos (vueltas, presión) se pisan
/// entre sí y quedan afuera; los que se van de a poco (temperatura) no
/// vuelven, y también.
List<Cambio> queCambio(
  List<Foto> antes,
  List<Foto> puesto,
  List<Foto> despues,
) {
  final salen = <Cambio>[];
  final sueltos = [...antes, ...despues];
  if (antes.isEmpty || puesto.isEmpty || despues.isEmpty) return salen;
  for (final p in antes.first.keys) {
    final todas = [...sueltos, ...puesto].map((f) => f[p]).toList();
    if (todas.any((r) => r == null)) continue;
    final largo = todas.first!.length;
    if (todas.any((r) => r!.length != largo)) continue;
    for (var i = 2; i < largo; i++) {
      final s = sueltos.map((f) => f[p]![i]).toList()..sort();
      final q = puesto.map((f) => f[p]![i]).toList()..sort();
      if (q.first > s.last || q.last < s.first) {
        salen.add(Cambio(p, i - 2, s[s.length ~/ 2], q[q.length ~/ 2]));
      }
    }
  }
  return salen;
}
