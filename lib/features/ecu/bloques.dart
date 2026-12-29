/// Qué quieren decir los bytes que contesta la ECU (`sitd-60`).
///
/// Toyota numera los datos de dos maneras en sus diésel de riel común, y no se
/// sabe todavía cuál usa esta camioneta (2008, línea K). Se leen las dos:
///
/// - **bloques `21`**: sacados de un Prado 1KD-FTV 2013 con Techstream
///   (proatwork/toyota-1kd-ftv-obd2-pids). La corrección por cilindro está en
///   `21 AD`, y un dueño de otro Prado llegó a la misma cuenta por su lado.
/// - **datos `01 9x`**: capturados con Techstream en un Corolla D-4D de línea K
///   (hit-karlsruhe.de). La corrección por cilindro está en `01 9C`.
///
/// Los dos usan **la misma escala**, 0,15625 mm³ por unidad con el cero en 64.
/// Que coincidan un motor de 2001 y uno de 2013 la hace muy probable acá, pero
/// el manual pone el tope del número en 10 y esta escala llega a 29: por eso
/// existe [escalaDeLaCorreccion], que la comprueba con el motor apagado.
library;

import 'kwp.dart';

/// Un dato que la ECU sabe dar.
enum Dato {
  correccion1('Corrección cilindro 1', 'mm³', 2),
  correccion2('Corrección cilindro 2', 'mm³', 2),
  correccion3('Corrección cilindro 3', 'mm³', 2),
  correccion4('Corrección cilindro 4', 'mm³', 2),
  volumen('Volumen de inyección', 'mm³', 1),
  rpm('Vueltas del motor', 'RPM', 0),
  refrigerante('Refrigerante', '°C', 0),
  riel('Presión del riel', 'MPa', 1),
  velocidad('Velocidad', 'km/h', 0);

  final String nombre;
  final String unidad;
  final int decimales;
  const Dato(this.nombre, this.unidad, this.decimales);
}

const List<Dato> correcciones = [
  Dato.correccion1,
  Dato.correccion2,
  Dato.correccion3,
  Dato.correccion4,
];

/// Cuánto vale una unidad de la corrección, y qué crudo es el cero.
const double escalaCorreccion = 0.15625;
const int ceroCorreccion = 0x40;

/// Un pedido y cómo se lee su respuesta. `datos` no incluye el eco del pedido
/// (`61 AD`): empieza en el primer byte útil.
class Bloque {
  final List<int> pedido;
  final int minimo;
  final Map<Dato, double> Function(List<int> datos) leer;

  const Bloque(this.pedido, this.minimo, this.leer);

  String get clave => enHexa(pedido).replaceAll(' ', '');

  /// `{}` si la respuesta es más corta de lo que hace falta: un dato a medias
  /// no se inventa.
  Map<Dato, double> traducir(List<int> respuesta) {
    if (respuesta.length < 2 + minimo) return const {};
    return leer(respuesta.sublist(2));
  }
}

int _dos(List<int> d, int i) => d[i] << 8 | d[i + 1];

Map<Dato, double> _cuatro(List<int> d, int desde) => {
  for (var i = 0; i < 4; i++)
    correcciones[i]: (d[desde + i] - ceroCorreccion) * escalaCorreccion,
};

/// Los bloques de un Prado 1KD-FTV.
final List<Bloque> bloquesToyota = [
  Bloque(
    const [0x21, 0xAD],
    21,
    (d) => {
      ..._cuatro(d, 17),
      if (d.length >= 23) Dato.volumen: _dos(d, 21) * 0.0195312,
    },
  ),
  Bloque(const [0x21, 0x0C], 2, (d) => {Dato.rpm: _dos(d, 0) * 0.25}),
  Bloque(const [0x21, 0x05], 1, (d) => {Dato.refrigerante: d[0] - 40.0}),
  // El crudo está en decenas de kPa: se pasa a MPa, como lo da el manual.
  Bloque(const [0x21, 0x23], 2, (d) => {Dato.riel: _dos(d, 0) / 100}),
  Bloque(const [0x21, 0x0D], 1, (d) => {Dato.velocidad: d[0].toDouble()}),
];

/// Los de un Corolla D-4D de línea K.
final List<Bloque> bloquesViejos = [
  Bloque(const [0x01, 0x9C], 4, (d) => _cuatro(d, 0)),
  Bloque(const [0x01, 0x91], 2, (d) => {Dato.volumen: _dos(d, 0) * 0.0195}),
  Bloque(const [0x01, 0x0C], 2, (d) => {Dato.rpm: _dos(d, 0) * 0.25}),
  Bloque(const [0x01, 0x05], 1, (d) => {Dato.refrigerante: d[0] - 40.0}),
  Bloque(const [0x01, 0x96], 1, (d) => {Dato.riel: d[0].toDouble()}),
  Bloque(const [0x01, 0x0D], 1, (d) => {Dato.velocidad: d[0].toDouble()}),
];

/// Los números que la ECU dice tener, de una respuesta a `21 00` o `01 20`.
///
/// Son cuatro bytes, un bit por número: el primero es el siguiente al pedido.
Set<int> losQueTiene(int desde, List<int> datos) => {
  for (var i = 0; i < datos.length && i < 4; i++)
    for (var b = 0; b < 8; b++)
      if (datos[i] & (0x80 >> b) != 0) desde + i * 8 + b + 1,
};

/// Qué escala usa ESTA camioneta, vista en los cuatro crudos con el **motor
/// apagado**, cuando la corrección tiene que andar cerca de cero.
///
/// - `true`: rondan 64 (0x40), la escala de los otros dos Toyota;
/// - `false`: rondan 128 (0x80), que sería la mitad por unidad: no usar los
///   valores hasta corregir la cuenta;
/// - `null`: no se puede decir.
bool? escalaDeLaCorreccion(List<int> crudos) {
  if (crudos.length != 4) return null;
  bool cerca(int cero) => crudos.every((c) => (c - cero).abs() <= 20);
  if (cerca(ceroCorreccion)) return true;
  if (cerca(0x80)) return false;
  return null;
}
