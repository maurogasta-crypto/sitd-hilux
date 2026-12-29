/// Leer los cuatro inyectores y decir qué significan (`sitd-60`).
///
/// Es el paso 7 del procedimiento del manual para una vibración a ralentí: la
/// ECU le agrega o le saca combustible a cada cilindro para emparejarlos, y
/// ese número tiene límites escritos.
library;

import 'bloques.dart';
import 'fuente_ecu.dart';
import 'kwp.dart';

/// Los límites del manual, a ralentí, con el motor caliente y sin aire.
const double correccionMaxima = 3.0;
const double volumenMinimo = 5.0;
const double volumenMaximo = 12.0;
const double rielMinimo = 30;
const double rielMaximo = 40;
const double ralentiMinimo = 700;
const double ralentiMaximo = 800;

/// El manual dice «caliente» y no pone un número en esta prueba. **75 °C es una
/// elección nuestra**, por debajo de donde abre el termostato.
const double refrigeranteCaliente = 75;

/// Lo que se juntó en una lectura.
class LecturaDeEcu {
  final Arranque arranque;

  /// Qué numeración contestó: `toyota` (21) o `viejo` (01), o `null`.
  final String? familia;

  /// La mediana de cada dato.
  final Map<Dato, double> valores;

  /// Lo que contestó la ECU, tal cual, por pedido (la última respuesta). Es lo
  /// que permite rehacer la cuenta si la escala resulta ser otra.
  final Map<String, String> crudos;
  final int vueltas;
  final int sinRespuesta;

  const LecturaDeEcu({
    required this.arranque,
    required this.familia,
    required this.valores,
    required this.crudos,
    required this.vueltas,
    required this.sinRespuesta,
  });

  /// Los cuatro bytes de la corrección, sin pasar por la escala.
  List<int> get crudosDeLaCorreccion {
    final r = deHexa(crudos[familia == 'viejo' ? '019C' : '21AD'] ?? '');
    final desde = familia == 'viejo' ? 2 : 19;
    if (r == null || r.length < desde + 4) return const [];
    return r.sublist(desde, desde + 4);
  }

  Map<String, dynamic> aMapa() => {
    'arranque': arranque.numero,
    'saludo': arranque.nombre,
    'familia': familia,
    'valores': {
      for (final e in valores.entries)
        e.key.name: double.parse(e.value.toStringAsFixed(3)),
    },
    'crudos': crudos,
    'vueltas': vueltas,
    'sinRespuesta': sinRespuesta,
  };
}

double _mediana(List<double> xs) {
  final o = [...xs]..sort();
  final m = o.length ~/ 2;
  return o.length.isOdd ? o[m] : (o[m - 1] + o[m]) / 2;
}

/// Averigua qué numeración usa la ECU y la lee [vueltas] veces.
///
/// `null` si ningún saludo contestó. Si contestó pero no tiene la corrección
/// en ninguno de los dos lugares conocidos, `familia` queda en `null` y se
/// guarda lo que haya: para eso está [relevar].
Future<LecturaDeEcu?> leerInyectores(
  FuenteDeEcu ecu, {
  int vueltas = 10,
  void Function(int hechas)? alAvanzar,
}) async {
  final a = await ecu.conectar();
  if (a == null) return null;

  String? familia;
  var bloques = const <Bloque>[];
  for (final (nombre, lista) in [
    ('toyota', bloquesToyota),
    ('viejo', bloquesViejos),
  ]) {
    final r = await ecu.pedir(lista.first.pedido);
    if (r != null && lista.first.traducir(r).isNotEmpty) {
      familia = nombre;
      bloques = lista;
      break;
    }
  }

  final series = <Dato, List<double>>{};
  final crudos = <String, String>{};
  var fallas = 0;
  if (familia != null) {
    for (var v = 0; v < vueltas; v++) {
      for (final b in bloques) {
        final r = await ecu.pedir(b.pedido);
        if (r == null) {
          fallas++;
          continue;
        }
        crudos[b.clave] = enHexa(r);
        b.traducir(r).forEach((d, x) => (series[d] ??= []).add(x));
      }
      alAvanzar?.call(v + 1);
    }
  }
  return LecturaDeEcu(
    arranque: a,
    familia: familia,
    valores: {for (final e in series.entries) e.key: _mediana(e.value)},
    crudos: crudos,
    vueltas: familia == null ? 0 : vueltas,
    sinRespuesta: fallas,
  );
}

/// Anota lo que la ECU sabe contestar, sin traducirlo.
///
/// Es lo primero que hay que hacer en la camioneta: si la corrección no está
/// en ninguno de los dos lugares conocidos, con esto se la busca después sin
/// otra visita al garage.
///
/// La ECU dice qué números tiene en respuestas propias, cada 16 ó 32. Se le
/// preguntan sólo ésos: a uno que no existe contesta con silencio, y 500
/// silencios son un cuarto de hora. Si no dice ninguno, se prueban todos.
Future<Map<String, String>> relevar(
  FuenteDeEcu ecu, {
  void Function(int hechos)? alAvanzar,
}) async {
  final todo = <String, String>{};
  var hechos = 0;
  Future<List<int>?> probar(List<int> p) async {
    final clave = enHexa(p).replaceAll(' ', '');
    if (todo.containsKey(clave)) return deHexa(todo[clave]!);
    final r = await ecu.pedir(p);
    if (r != null) todo[clave] = enHexa(r);
    alAvanzar?.call(++hechos);
    return r;
  }

  for (final s in const [0x21, 0x01]) {
    final hay = <int>{};
    var dijo = false;
    for (var desde = 0; desde <= 0xF0; desde += 0x10) {
      final r = await probar([s, desde]);
      // Un múltiplo de 16 también puede ser un dato: sólo se lo toma por lista
      // si tiene el largo de una (dos o cuatro bytes).
      if (r != null && (r.length == 4 || r.length == 6)) {
        dijo = true;
        hay.addAll(losQueTiene(desde, r.sublist(2)));
      }
    }
    for (var n = 1; n <= 0xFF; n++) {
      if (!dijo || hay.contains(n)) await probar([s, n]);
    }
  }
  for (final p in [
    for (final b in [...bloquesToyota, ...bloquesViejos]) b.pedido,
    const [0x21, 0x9C],
    const [0x13],
    const [0x13, 0xFF, 0x00],
    const [0x1A, 0x80],
    const [0x03],
    const [0x07],
  ]) {
    await probar(p);
  }
  return todo;
}

/// Lo que se puede decir de una lectura.
class Veredicto {
  /// `false` si no se midió en las condiciones del manual: los límites no
  /// valen y no se compara.
  final bool vale;
  final List<String> porQueNo;

  /// Los cilindros (1 a 4) fuera de ±3,0.
  final List<int> aRevisar;
  final List<String> dice;

  const Veredicto({
    required this.vale,
    this.porQueNo = const [],
    this.aRevisar = const [],
    this.dice = const [],
  });
}

String _con(double x, int decimales) =>
    x.toStringAsFixed(decimales).replaceAll('.', ',');

/// Compara con los límites. [escala] es lo que dio [escalaDeLaCorreccion] con
/// el motor apagado: sin eso los números se muestran, y se avisa que falta.
Veredicto juzgar(LecturaDeEcu l, {bool? escala}) {
  final v = l.valores;
  final porQueNo = <String>[];
  final rpm = v[Dato.rpm];
  final agua = v[Dato.refrigerante];
  if (l.familia == null || !correcciones.every(v.containsKey)) {
    return const Veredicto(
      vale: false,
      porQueNo: ['La ECU no dio la corrección de los cuatro cilindros.'],
    );
  }
  if (escala == false) {
    return const Veredicto(
      vale: false,
      porQueNo: [
        'Con el motor apagado la corrección no dio cerca de cero: esta ECU '
            'usa otra escala, y hay que corregir la cuenta antes de comparar.',
      ],
    );
  }
  if (rpm == null) {
    porQueNo.add('No contestó las vueltas del motor.');
  } else if (rpm < ralentiMinimo || rpm > ralentiMaximo) {
    porQueNo.add(
      'El motor va a ${rpm.round()} RPM: el manual pide el ralentí, de 700 a '
      '800, sin aire acondicionado.',
    );
  }
  if (agua == null) {
    porQueNo.add('No contestó la temperatura.');
  } else if (agua < refrigeranteCaliente) {
    porQueNo.add('El motor está frío (${agua.round()} °C).');
  }
  if (porQueNo.isNotEmpty) return Veredicto(vale: false, porQueNo: porQueNo);

  final fuera = [
    for (var i = 0; i < 4; i++)
      if (v[correcciones[i]]!.abs() > correccionMaxima) i + 1,
  ];
  final volumen = v[Dato.volumen];
  final riel = v[Dato.riel];
  return Veredicto(
    vale: true,
    aRevisar: fuera,
    dice: [
      if (escala == null)
        'Falta leerla una vez con el motor apagado, para comprobar la escala '
            'de estos números.',
      if (fuera.isEmpty)
        'Los cuatro cilindros están dentro de ±3,0 mm³.'
      else ...[
        for (final c in fuera)
          'Cilindro $c: ${_con(v[correcciones[c - 1]]!, 1)} mm³. '
              '${v[correcciones[c - 1]]! > 0 ? 'La ECU le agrega '
                        'combustible porque rinde menos.' : 'La ECU le saca '
                        'combustible porque empuja de más.'}',
        'No alcanza para culpar al inyector: el manual avisa que la poca '
            'compresión da lo mismo, y que un cilindro malo mueve la '
            'corrección de los sanos. Sigue el corte por cilindro y la '
            'compresión.',
      ],
      if (volumen != null && volumen > volumenMaximo)
        'Inyecta ${_con(volumen, 1)} mm³ y lo normal es hasta 12. Con las '
            'cuatro correcciones normales, el manual apunta a los cuatro '
            'inyectores tapados.',
      if (volumen != null && volumen < volumenMinimo)
        'Inyecta ${_con(volumen, 1)} mm³ y lo normal es desde 5.',
      if (riel != null && (riel < rielMinimo || riel > rielMaximo))
        'La presión del riel es ${riel.round()} MPa y a ralentí va de 30 a 40.',
    ],
  );
}
