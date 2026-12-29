/// El idioma de la ECU: ISO 14230 (KWP2000) por la línea K (`sitd-60`).
///
/// Una trama es `formato · destino · origen · datos · suma`. El formato lleva
/// el largo de los datos en los seis bits bajos; si son cero, el largo va en
/// un byte aparte. La suma es la de todos los bytes, módulo 256.
///
/// **Este archivo no abre ningún puerto**: arma y desarma bytes, y decide qué
/// se puede pedir. Los tiempos (el pulso de arranque, las pausas) los hace la
/// placa, porque un teléfono no los puede sostener.
library;

/// Los servicios que se pueden pedir. **Todo lo demás está prohibido acá y en
/// la placa**: la app lee, no manda. Quedan afuera a propósito `30` (mover
/// piezas y cortar cilindros), `04` y `14` (borrar códigos), `2E`, `3B` y `3D`
/// (escribir) y `11` (reiniciar).
const Map<int, String> serviciosDeLectura = {
  0x01: 'dato normalizado',
  0x03: 'códigos de falla',
  0x07: 'códigos pendientes',
  0x09: 'identificación del vehículo',
  0x13: 'códigos de falla (Toyota)',
  0x1A: 'identificación de la ECU',
  0x21: 'bloque de datos (Toyota)',
  0x3E: 'sigo acá',
};

/// Si [datos] se puede mandar. El primer byte es el servicio.
bool sePuedePedir(List<int> datos) =>
    datos.isNotEmpty &&
    datos.length <= 8 &&
    serviciosDeLectura.containsKey(datos.first) &&
    datos.every((b) => b >= 0 && b <= 0xFF);

/// Un pedido que no es de lectura. Es una falla del programa, no de la ECU.
class PedidoProhibido implements Exception {
  final List<int> datos;
  const PedidoProhibido(this.datos);

  @override
  String toString() => 'Pedido prohibido: ${enHexa(datos)}. Sólo se lee.';
}

String enHexa(Iterable<int> bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join(' ');

/// Lee «61 AD 00» o «61AD00». `null` si algo no es hexadecimal.
List<int>? deHexa(String texto) {
  final t = texto.replaceAll(RegExp(r'\s'), '');
  if (t.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(t)) return null;
  return [
    for (var i = 0; i < t.length; i += 2)
      int.parse(t.substring(i, i + 2), radix: 16),
  ];
}

int suma(Iterable<int> bytes) => bytes.fold(0, (a, b) => a + b) & 0xFF;

class Trama {
  final int destino;
  final int origen;
  final List<int> datos;

  const Trama(this.destino, this.origen, this.datos);

  /// Los bytes que van por el cable, con la suma al final.
  List<int> get bytes {
    final n = datos.length;
    final cuerpo = [
      if (n < 64) 0x80 | n else 0x80,
      destino,
      origen,
      if (n >= 64) n,
      ...datos,
    ];
    return [...cuerpo, suma(cuerpo)];
  }

  /// Si es un «no» de la ECU: `7F · servicio · motivo`.
  bool get esNegativa => datos.length >= 3 && datos[0] == 0x7F;

  /// Contesta a [pedido]: el servicio más `40` y, si lo llevaba, el mismo
  /// número de bloque.
  bool contesta(List<int> pedido) =>
      datos.isNotEmpty &&
      datos[0] == pedido[0] + 0x40 &&
      (pedido.length < 2 ||
          pedido[0] == 0x13 ||
          (datos.length > 1 && datos[1] == pedido[1]));
}

/// Desarma un chorro de bytes en tramas.
///
/// En la línea K se escucha también lo que uno manda (el **eco**): es un solo
/// cable. Las tramas cuyo origen es el propio equipo se descartan. Una suma
/// que no cierra corre la lectura un byte y se vuelve a buscar.
({List<Trama> tramas, int malas}) desarmar(List<int> chorro, {int? equipo}) {
  final tramas = <Trama>[];
  var malas = 0;
  var i = 0;
  while (i + 4 < chorro.length) {
    final formato = chorro[i];
    if (formato & 0x80 == 0) {
      i++;
      malas++;
      continue;
    }
    final corto = formato & 0x3F;
    final encabezado = corto == 0 ? 4 : 3;
    final largo = corto == 0 ? chorro[i + 3] : corto;
    final fin = i + encabezado + largo;
    if (largo == 0 || fin >= chorro.length) {
      i++;
      malas++;
      continue;
    }
    if (suma(chorro.sublist(i, fin)) != chorro[fin]) {
      i++;
      malas++;
      continue;
    }
    final t = Trama(
      chorro[i + 1],
      chorro[i + 2],
      chorro.sublist(i + encabezado, fin),
    );
    if (t.origen != equipo) tramas.add(t);
    i = fin + 1;
  }
  return (tramas: tramas, malas: malas);
}

/// Las formas de saludar a la ECU, en el orden en que se prueban.
///
/// Un adaptador común saluda a la dirección 33 a 10400 baudios. Las ECU Toyota
/// diésel de línea K contestan en otra dirección y, varias, a otra velocidad:
/// por eso un OBD que anda en cualquier auto acá puede no contestar nada.
///
/// El primero es el que contestó un Corolla D-4D en una captura de Techstream;
/// los cuatro siguientes son los que Techstream prueba después, y el `10/F0` a
/// 10400 coincide con el que circula para una Hilux 2006. **Ninguno está
/// comprobado en esta camioneta**: la placa anota cuál contestó.
class Arranque {
  final int numero;
  final int baudios;

  /// `true` con el pulso rápido; `false` con la dirección a 5 baudios.
  final bool rapido;

  /// Cuánto dura el pulso bajo, en milisegundos (rápido).
  final int bajoMs;
  final int direccion;
  final int equipo;
  final String deDonde;

  const Arranque(
    this.numero, {
    required this.baudios,
    required this.rapido,
    this.bajoMs = 25,
    required this.direccion,
    required this.equipo,
    required this.deDonde,
  });

  String get nombre =>
      '$baudios baudios, ${rapido ? 'pulso de $bajoMs ms' : '5 baudios'}, '
      'dirección ${enHexa([direccion])}, equipo ${enHexa([equipo])}';
}

/// Si cambia esta lista, cambia `ARRANQUES` de `placa/lib/kline/kline.h` en la
/// misma tanda: el banco compara las dos.
const List<Arranque> arranques = [
  Arranque(
    1,
    baudios: 9600,
    rapido: true,
    bajoMs: 35,
    direccion: 0x13,
    equipo: 0xF0,
    deDonde: 'captura de Techstream en un Corolla D-4D',
  ),
  Arranque(
    2,
    baudios: 10400,
    rapido: true,
    direccion: 0x10,
    equipo: 0xF0,
    deDonde: 'lista de adaptadores para Hilux 2006, y Techstream',
  ),
  Arranque(
    3,
    baudios: 10400,
    rapido: true,
    direccion: 0x13,
    equipo: 0xF0,
    deDonde: 'lo que prueba Techstream',
  ),
  Arranque(
    4,
    baudios: 9600,
    rapido: false,
    direccion: 0x13,
    equipo: 0xF1,
    deDonde: 'lista de adaptadores para Toyota de línea K',
  ),
  Arranque(
    5,
    baudios: 10400,
    rapido: false,
    direccion: 0x33,
    equipo: 0xF1,
    deDonde: 'el saludo normalizado, a 5 baudios',
  ),
  Arranque(
    6,
    baudios: 10400,
    rapido: true,
    direccion: 0x33,
    equipo: 0xF1,
    deDonde: 'el saludo normalizado de cualquier OBD',
  ),
];
