/// La prueba del motor PARADO: ralentí, 1000, 1500 y 2000 RPM (`sitd-45`).
///
/// Lo pidió Mauro el 2026-10-25: «un test con el motor en funcionamiento…
/// registrar el ralentí durante un cierto tiempo y luego pedir que la persona
/// mantenga en el tacómetro la aguja en 1000, 1500 y 2000 rpm durante un
/// cierto tiempo que la misma apk va a designar… y guarda el registro como la
/// referencia para el cruce de informaciones».
///
/// **Por qué parado**: andando, la vibración es motor + rueda + cardán +
/// camino, todo junto. Parado sólo está el motor, y a RPM conocidas — las dice
/// el tacómetro del tablero, que es el único dato de RPM que no sale de este
/// teléfono. Con eso se sabe, para cada régimen, en qué frecuencia vibra y
/// suena el motor en ESTE soporte, y la ronda lo puede restar de un viaje.
///
/// Acá está la parte que se puede probar sin teléfono: los pasos y cómo se
/// resume lo medido. Medir lo hace la pantalla, con el acelerómetro y el
/// micrófono de siempre (`armarVentana` y `leerMotor`), así que la referencia
/// sale de la MISMA cuenta que los viajes.
library;

import 'dart:math' as math;

import '../audio/regimen.dart';
import '../vibracion/ventana.dart';

/// Un paso de la prueba.
class PasoMotor {
  final String titulo;

  /// Lo que tiene que marcar el tacómetro; `null` es ralentí (lo que dé).
  final double? rpm;

  /// Cuánto se mide, en segundos. Lo decide la app, no la persona: así dos
  /// pruebas se pueden comparar.
  final int segundos;

  /// Cuánto se espera antes de medir, para llegar al régimen y estabilizar.
  /// Lo que pasa en esos segundos no se guarda.
  final int acomodo;

  final String instruccion;

  /// El cilindro que tiene la inyección cortada en este paso, de 1 a 4.
  /// `null` es el motor entero.
  final int? cilindroCortado;

  /// El paso no arranca solo: espera a que la persona avise que ya hizo lo
  /// que se le pidió. Hace falta cuando hay que tocar OTRO aparato (el
  /// tester), porque ahí el tiempo no lo maneja esta app.
  final bool confirmar;

  const PasoMotor({
    required this.titulo,
    required this.rpm,
    required this.segundos,
    required this.acomodo,
    required this.instruccion,
    this.cilindroCortado,
    this.confirmar = false,
  });
}

/// Los pasos, en orden. Un minuto a ralentí —el que más se va a comparar,
/// porque es el que el motor hace solo— y 45 s en cada régimen: nueve
/// ventanas de vibración de 5 s y 45 escuchas, que sobran para una mediana.
/// En total, con el tiempo para llegar a cada régimen, casi cuatro minutos.
const List<PasoMotor> pasosDelMotor = [
  PasoMotor(
    titulo: 'Ralentí',
    rpm: null,
    segundos: 60,
    acomodo: 5,
    instruccion: 'Motor en marcha, sin tocar el acelerador.',
  ),
  PasoMotor(
    titulo: '1000 RPM',
    rpm: 1000,
    segundos: 45,
    acomodo: 10,
    instruccion: 'Acelerá despacio y mantené la aguja del tacómetro en 1000.',
  ),
  PasoMotor(
    titulo: '1500 RPM',
    rpm: 1500,
    segundos: 45,
    acomodo: 10,
    instruccion: 'Mantené la aguja en 1500.',
  ),
  PasoMotor(
    titulo: '2000 RPM',
    rpm: 2000,
    segundos: 45,
    acomodo: 10,
    instruccion: 'Mantené la aguja en 2000.',
  ),
];

/// El ralentí que pide el manual de taller (14-1): 700 a 800 RPM, con el motor
/// caliente y el aire y los accesorios apagados.
const double ralentiMinimo = 700, ralentiMaximo = 800;

/// LA PRUEBA DEL CORTE POR CILINDRO (`sitd-59`).
///
/// Es un paso del manual de taller, no una idea de acá: DR201E, capítulo de
/// vibración excesiva del 1KD-FTV, pasos 16 y 17 (05-265), «power balance
/// inspection». Con el motor a ralentí se corta la inyección de a un cilindro:
///
/// > «if the idling stability variation is small despite cutting off the fuel
/// > injection, the cylinder is malfunctioning. With normal cylinders, the
/// > engine idles roughly when the fuel injection is cut off.»
///
/// O sea, al revés de lo que parece: el cilindro malo es el que NO se nota
/// cuando se corta, porque ya no estaba aportando.
///
/// **Qué cilindro es lo dice el corte, no la vibración.** Los cuatro encienden
/// a la misma frecuencia, así que en el espectro de un sensor sin referencia
/// del cigüeñal un cilindro flojo se ve, pero no se sabe cuál.
///
/// **Encuentra el cilindro, no la pieza.** Después el manual manda medir la
/// compresión (paso 18) y recién ahí mirar el inyector (19): un cilindro sin
/// compresión da lo mismo que un inyector tapado.
///
/// El corte lo manda un tester en el conector de diagnóstico (Active Test →
/// Control the Cylinder #N Fuel Cut). Esta app no le manda nada al auto.
///
/// El ralentí entero se mide al principio **y al final**: lo que cambió entre
/// los dos es lo que se mueve solo, y un corte tiene que cambiar bastante más
/// que eso para contar.
const List<PasoMotor> pasosDelCorte = [
  PasoMotor(
    titulo: 'Los cuatro andando',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    confirmar: true,
    instruccion: 'Ningún cilindro cortado y sin tocar el acelerador.',
  ),
  PasoMotor(
    titulo: 'Cilindro 1 cortado',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    cilindroCortado: 1,
    confirmar: true,
    instruccion: 'En el tester, prendé el corte del cilindro 1.',
  ),
  PasoMotor(
    titulo: 'Cilindro 2 cortado',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    cilindroCortado: 2,
    confirmar: true,
    instruccion: 'Apagá el corte del 1. Después prendé sólo el del 2.',
  ),
  PasoMotor(
    titulo: 'Cilindro 3 cortado',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    cilindroCortado: 3,
    confirmar: true,
    instruccion: 'Apagá el corte del 2. Después prendé sólo el del 3.',
  ),
  PasoMotor(
    titulo: 'Cilindro 4 cortado',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    cilindroCortado: 4,
    confirmar: true,
    instruccion: 'Apagá el corte del 3. Después prendé sólo el del 4.',
  ),
  PasoMotor(
    titulo: 'Otra vez los cuatro',
    rpm: null,
    segundos: 25,
    acomodo: 5,
    confirmar: true,
    instruccion: 'Apagá el corte del 4: tienen que andar los cuatro.',
  ),
];

/// Lo que salió de comparar los cortes.
class LecturaDelCorte {
  /// Cuánto cambió el ralentí al cortar cada cilindro: 0 es nada, 1 es tanto
  /// como el ralentí entero.
  final Map<int, double> cambio;

  /// Cuánto cambió solo, entre el ralentí del principio y el del final.
  final double deriva;

  /// El que menos se notó, si se separa claro de los otros tres.
  final int? cilindro;

  /// Si los cortes se vieron. Con `false` no hay nada que concluir.
  final bool seVieron;

  const LecturaDelCorte({
    required this.cambio,
    required this.deriva,
    required this.cilindro,
    required this.seVieron,
  });

  String get texto {
    if (!seVieron) {
      return 'No se distinguen los cortes: el ralentí cambió casi lo mismo '
          'solo. Puede que el tester no haya cortado o que este soporte no lo '
          'deje ver. No dice nada del motor.';
    }
    if (cilindro != null) {
      return 'El cilindro $cilindro es el que menos se notó al cortarlo. Según '
          'el manual, es el que hay que revisar: primero la compresión y '
          'después el inyector.';
    }
    return 'Los cuatro se notaron parecido al cortarlos: ninguno se separa.';
  }

  Map<String, dynamic> aMapa() => {
    'cambio': {for (final e in cambio.entries) '${e.key}': _r(e.value, 3)},
    'deriva': _r(deriva, 3),
    'seVieron': seVieron,
    if (cilindro != null) 'cilindro': cilindro,
  };
}

/// Los umbrales del corte. **Son provisorios**: se eligieron sin una sola
/// prueba hecha en la camioneta, y se ajustan con las primeras.
const double pisoDeDeriva = 0.1, vecesLaDeriva = 2, separacionDelMalo = 0.5;

/// Compara los cortes contra el ralentí entero. `null` si falta alguno de los
/// seis pasos o alguno quedó sin vibración.
///
/// Mira las bandas (0,5 a 25 Hz) y no la intensidad total: a 750 RPM un
/// cilindro que falta aparece a la mitad de la vuelta y sus múltiplos (6, 12 y
/// 19 Hz), y el encendido normal, a 25 Hz, queda afuera.
LecturaDelCorte? leerCorte(List<Map<String, dynamic>> resumenes) {
  List<double>? bandasDe(Map<String, dynamic> r) =>
      (r['bandas'] as List?)?.map((x) => (x as num).toDouble()).toList();

  final enteros = <List<double>>[];
  final cortes = <int, List<double>>{};
  for (final r in resumenes) {
    final b = bandasDe(r);
    if (b == null || b.isEmpty) return null;
    final c = r['cilindroCortado'] as int?;
    c == null ? enteros.add(b) : cortes[c] = b;
  }
  if (enteros.length != 2 || cortes.length != 4) return null;

  final antes = enteros.first, despues = enteros.last;
  final base = [
    for (var i = 0; i < antes.length; i++) (antes[i] + despues[i]) / 2,
  ];
  final tamano = _largo(base);
  if (tamano <= 0) return null;
  double contra(List<double> x, List<double> y) =>
      _largo([for (var i = 0; i < y.length; i++) x[i] - y[i]]) / tamano;

  final deriva = contra(despues, antes);
  final cambio = {for (final e in cortes.entries) e.key: contra(e.value, base)};
  final minimo = vecesLaDeriva * math.max(deriva, pisoDeDeriva);
  final orden = cambio.keys.toList()
    ..sort((a, b) => cambio[a]!.compareTo(cambio[b]!));
  // Con un cilindro malo se ven los otros tres; con menos, no hubo prueba.
  final seVieron = cambio.values.where((c) => c > minimo).length >= 3;
  final otros = _mediana([for (final c in orden.skip(1)) cambio[c]!]);
  final separa = cambio[orden.first]! <= separacionDelMalo * otros;
  return LecturaDelCorte(
    cambio: cambio,
    deriva: deriva,
    seVieron: seVieron,
    cilindro: seVieron && separa ? orden.first : null,
  );
}

double _largo(List<double> v) =>
    math.sqrt(v.fold<double>(0, (s, x) => s + x * x));

/// La cubeta con la que se arman las ventanas de la prueba: no es una
/// velocidad, es «parado». Una ventana de calibración nunca entra a la línea
/// base de los viajes (ni siquiera va a la misma tabla).
const int cubetaParado = -1;

/// Lo que queda de un paso: medianas, no la señal.
///
/// Es lo mismo que guarda un viaje —bandas, picos, RPM oídas, nivel—, para que
/// la ronda lo cruce número contra número. Lleva además si el encendido
/// (`RPM / 30` Hz) apareció entre los picos de la vibración: es lo que dice si
/// el acelerómetro, en este soporte, ve el motor a ese régimen.
Map<String, dynamic> resumirPaso(
  PasoMotor paso,
  List<VentanaVibracion> ventanas,
  List<LecturaMotor> escuchas,
) {
  final crudas = [
    for (final e in escuchas)
      if (e.rpm != null) e.rpm!,
  ];
  final rpmOidas = [for (final r in crudas) ?enElRango(r, paso.rpm)];
  final rpmOida = rpmOidas.isEmpty ? null : _mediana(rpmOidas);
  final picosVib = picosFrecuentes([for (final v in ventanas) v.picos]);
  final referencia = paso.rpm ?? rpmOida;
  final encendidoHz = referencia == null ? null : referencia / 30;
  return {
    'paso': paso.titulo,
    if (paso.rpm != null) 'rpmTacometro': paso.rpm,
    if (paso.cilindroCortado != null) 'cilindroCortado': paso.cilindroCortado,
    'segundos': paso.segundos,
    'ventanas': ventanas.length,
    if (ventanas.isNotEmpty) ...{
      'hz': _r(_mediana([for (final v in ventanas) v.hz]), 1),
      'rms': _r(_mediana([for (final v in ventanas) v.rms]), 4),
      'bandas': _medianaPorPosicion([for (final v in ventanas) v.bandas]),
      'picosVibracion': picosVib,
    },
    'escuchas': escuchas.length,
    'escuchasConRpm': rpmOidas.length,
    if (rpmOida != null) 'rpmOida': _r(rpmOida, 0),
    if (crudas.isNotEmpty) 'rpmOidaCruda': _r(_mediana(crudas), 0),
    if (escuchas.isNotEmpty) ...{
      'nivelDb': _r(_mediana([for (final e in escuchas) e.nivelDb]), 1),
      'prominenciaDb': _r(
        _mediana([for (final e in escuchas) e.prominenciaDb]),
        1,
      ),
      'bandasAudio': _medianaPorPosicion([for (final e in escuchas) e.bandas]),
      'picosAudio': picosFrecuentes([for (final e in escuchas) e.picos]),
    },
    if (encendidoHz != null) 'encendidoHz': _r(encendidoHz, 2),
    if (encendidoHz != null && ventanas.isNotEmpty)
      'encendidoEnVibracion': _aparece(picosVib, encendidoHz),
  };
}

/// Una lectura del oído puesta en el régimen que se pidió (`sitd-46`).
///
/// Mauro, 25-oct: «creyendo más en la precisión que pueda tener el aparato
/// de medición para estar en el rango correcto que en la precisión de mi
/// mirada de la aguja y de mi pie». La aguja dice el RANGO; el número lo dice
/// el oído. Pero el oído, sin la velocidad del GPS, se puede equivocar de
/// octava —la mitad o el doble: es el error conocido de `regimen.dart`—, así
/// que de la lectura, su mitad y su doble se queda la que cae cerca del
/// régimen pedido (±30 %, más que lo que se le escapa a un pie). Lo que no
/// cae cerca de ninguno no se cuenta: no era el motor. A ralentí, sin aguja,
/// el rango es el de un ralentí diésel: 600 a 1100.
double? enElRango(double rpm, double? pedido) {
  double? mejor;
  for (final r in [rpm, rpm * 2, rpm / 2]) {
    final ok = pedido == null
        ? r >= 600 && r <= 1100
        : (r - pedido).abs() <= pedido * 0.3;
    if (!ok) continue;
    final ref = pedido ?? 800;
    if (mejor == null || (r - ref).abs() < (mejor - ref).abs()) mejor = r;
  }
  return mejor;
}

/// De muchas listas de picos (frecuencia, fuerza, de a pares), los que más se
/// repiten: frecuencia redondeada a 0,5 Hz y en cuántas ventanas apareció, de
/// a pares, los [cuantos] más frecuentes. Un pico que aparece en una ventana
/// sola es ruido; uno que aparece en todas es la máquina.
List<double> picosFrecuentes(List<List<double>> listas, {int cuantos = 6}) {
  final cuenta = <double, int>{};
  for (final l in listas) {
    final vistos = <double>{};
    for (var i = 0; i + 1 < l.length; i += 2) {
      final f = (l[i] * 2).round() / 2;
      if (vistos.add(f)) cuenta[f] = (cuenta[f] ?? 0) + 1;
    }
  }
  final orden = cuenta.keys.toList()
    ..sort((a, b) {
      final c = cuenta[b]!.compareTo(cuenta[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
  return [
    for (final f in orden.take(cuantos)) ...[f, cuenta[f]!.toDouble()],
  ];
}

bool _aparece(List<double> picos, double hz) {
  for (var i = 0; i + 1 < picos.length; i += 2) {
    if ((picos[i] - hz).abs() <= hz * 0.05 + 0.5) return true;
  }
  return false;
}

double _mediana(List<double> x) {
  final o = [...x]..sort();
  final n = o.length;
  return n.isOdd ? o[n ~/ 2] : (o[n ~/ 2 - 1] + o[n ~/ 2]) / 2;
}

List<double> _medianaPorPosicion(List<List<double>> filas) {
  if (filas.isEmpty) return const [];
  final largo = filas.first.length;
  final buenas = filas.where((f) => f.length == largo).toList();
  return [
    for (var i = 0; i < largo; i++)
      _r(_mediana([for (final f in buenas) f[i]]), 5),
  ];
}

double _r(double x, int decimales) =>
    double.parse(x.toStringAsFixed(decimales));
