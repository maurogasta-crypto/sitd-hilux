/// Cargarle el programa al ESP32 desde el teléfono (`sitd-61`).
///
/// Es el protocolo del cargador que el ESP32 trae grabado de fábrica: el mismo
/// que usa `esptool` desde una computadora. No hay nada que pueda romper el
/// chip: ese cargador no se puede borrar, así que una carga cortada se arregla
/// cargando de nuevo.
///
/// https://docs.espressif.com/projects/esptool/en/latest/esp32/advanced-topics/serial-protocol.html
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'puerto.dart';

/// Lo que ocupa cada pedazo: el cargador de fábrica no acepta más.
const int _pedazo = 0x400;
const int _memoria = 4 * 1024 * 1024;

/// Donde la placa anota los teléfonos vinculados. No se pisa: si no, cada
/// programa nuevo obligaría a vincularlos otra vez. El programa ahí no trae
/// nada (`placa.yml` lo rellena con FF).
const int anotadorDesde = 0x9000;
const int anotadorHasta = 0xE000;

/// Por qué [programa] no es la imagen completa de un ESP32, o `null` si lo es.
/// Una página de error bajada por accidente no se graba.
String? problemaDelPrograma(List<int> programa) {
  if (programa.length < 0x10000 || programa.length > _memoria) {
    return 'El programa bajó incompleto.';
  }
  // El arranque va en 0x1000 y el programa en 0x10000, y los dos empiezan así.
  if (programa[0x1000] != 0xE9 || programa[0x10000] != 0xE9) {
    return 'Lo que bajó no es el programa de la placa.';
  }
  return null;
}

/// Envuelve un mensaje: `C0` a cada punta, y los `C0` de adentro escapados.
Uint8List enSlip(List<int> datos) {
  final b = BytesBuilder()..addByte(0xC0);
  for (final x in datos) {
    if (x == 0xC0) {
      b.add(const [0xDB, 0xDC]);
    } else if (x == 0xDB) {
      b.add(const [0xDB, 0xDD]);
    } else {
      b.addByte(x);
    }
  }
  b.addByte(0xC0);
  return b.toBytes();
}

/// Saca los mensajes de un chorro que puede traer basura entre medio.
class DeSlip {
  final _junta = <int>[];
  bool _adentro = false;
  bool _escape = false;

  List<Uint8List> sumar(List<int> bytes) {
    final salen = <Uint8List>[];
    for (final x in bytes) {
      if (x == 0xC0) {
        if (_adentro && _junta.isNotEmpty) {
          salen.add(Uint8List.fromList(_junta));
          _adentro = false;
        } else {
          _adentro = true;
        }
        _junta.clear();
        _escape = false;
      } else if (_adentro) {
        if (_escape) {
          _junta.add(
            x == 0xDC
                ? 0xC0
                : x == 0xDD
                ? 0xDB
                : x,
          );
          _escape = false;
        } else if (x == 0xDB) {
          _escape = true;
        } else {
          _junta.add(x);
        }
      }
    }
    return salen;
  }
}

class Cargador {
  final PuertoSerie puerto;

  /// Cuántas veces se reinicia la placa esperando que conteste.
  final int intentos;

  Cargador(this.puerto, {this.intentos = 7});

  final _tramas = Queue<Uint8List>();
  Completer<void>? _aviso;
  bool _cortado = false;

  void _despertar() {
    final a = _aviso;
    _aviso = null;
    if (a != null && !a.isCompleted) a.complete();
  }

  /// Graba [programa] salteando el anotador, comprueba que quedó igual y
  /// arranca la placa.
  Future<void> cargar(
    Uint8List programa, {
    void Function(double parte)? alAvanzar,
  }) async {
    final mal = problemaDelPrograma(programa);
    if (mal != null) throw FallaDePuerto(mal);
    final slip = DeSlip();
    final escucha = puerto.bytes.listen(
      (b) {
        _tramas.addAll(slip.sumar(b));
        _despertar();
      },
      onDone: () {
        _cortado = true;
        _despertar();
      },
    );
    try {
      await _entrar();
      // El registro que dice qué chip es.
      final chip = await _orden(0x0A, _enteros([0x40001000]));
      if (chip.valor != 0x00F01D83) {
        throw const FallaDePuerto(
          'El chip de esta placa no es un ESP32 común: el programa no le '
          'sirve.',
        );
      }
      await _orden(0x0D, _enteros([0, 0]));
      await _orden(
        0x0B,
        _enteros([0, _memoria, 0x10000, 0x1000, 0x100, 0xFFFF]),
      );
      final antes = Uint8List.sublistView(programa, 0, anotadorDesde);
      final resto = Uint8List.sublistView(programa, anotadorHasta);
      final total = antes.length + resto.length;
      await _grabar(antes, 0, (n) => alAvanzar?.call(n / total));
      await _grabar(
        resto,
        anotadorHasta,
        (n) => alAvanzar?.call((antes.length + n) / total),
      );
    } finally {
      await escucha.cancel();
    }
    await arrancar(puerto);
  }

  /// Un tramo de la memoria: lo borra, lo escribe y comprueba la huella.
  Future<void> _grabar(
    Uint8List datos,
    int donde,
    void Function(int escritos) alAvanzar,
  ) async {
    final cuantos = (datos.length + _pedazo - 1) ~/ _pedazo;
    // Borra todo el tramo antes de contestar.
    await _orden(
      0x02,
      _enteros([datos.length, cuantos, _pedazo, donde]),
      espera: const Duration(seconds: 40),
    );
    for (var i = 0; i < cuantos; i++) {
      final p = Uint8List(_pedazo)..fillRange(0, _pedazo, 0xFF);
      final desde = i * _pedazo;
      final hasta = min(desde + _pedazo, datos.length);
      p.setAll(0, Uint8List.sublistView(datos, desde, hasta));
      await _orden(
        0x03,
        [
          ..._enteros([_pedazo, i, 0, 0]),
          ...p,
        ],
        suma: p.fold(0xEF, (a, b) => a ^ b),
        espera: const Duration(seconds: 5),
      );
      alAvanzar(hasta);
    }
    final quedo = await _orden(
      0x13,
      _enteros([donde, datos.length, 0, 0]),
      espera: const Duration(seconds: 20),
    );
    final huella = String.fromCharCodes(quedo.datos.take(32));
    if (huella != md5.convert(datos).toString()) {
      throw const FallaDePuerto(
        'Se cargó, pero lo que quedó grabado no es igual. Cargalo otra vez.',
      );
    }
  }

  Future<void> _entrar() async {
    for (var n = 0; n < intentos && !_cortado; n++) {
      // EN y GPIO0 cuelgan de estas dos líneas: se reinicia con GPIO0 en bajo.
      await puerto.lineas(dtr: false, rts: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await puerto.lineas(dtr: true, rts: false);
      await Future<void>.delayed(Duration(milliseconds: n.isEven ? 50 : 550));
      await puerto.lineas(dtr: false, rts: false);
      for (var v = 0; v < 5; v++) {
        _tramas.clear();
        try {
          await _orden(0x08, [
            0x07,
            0x07,
            0x12,
            0x20,
            ...List.filled(32, 0x55),
          ], espera: const Duration(milliseconds: 150));
          // Contesta ocho veces lo mismo: se dejan pasar las que sobran.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          _tramas.clear();
          return;
        } on FallaDePuerto {
          if (_cortado) break;
        }
      }
    }
    throw FallaDePuerto(
      _cortado
          ? 'Se desenchufó la placa.'
          : 'La placa no entra en modo de carga. Mantené apretado el botón '
                'BOOT, tocá cargar otra vez y soltalo cuando empiece.',
    );
  }

  Future<({int valor, Uint8List datos})> _orden(
    int cual,
    List<int> datos, {
    int suma = 0,
    Duration espera = const Duration(seconds: 3),
  }) async {
    final cabeza = ByteData(8)
      ..setUint8(1, cual)
      ..setUint16(2, datos.length, Endian.little)
      ..setUint32(4, suma, Endian.little);
    await puerto.escribir(enSlip([...cabeza.buffer.asUint8List(), ...datos]));
    final hasta = DateTime.now().add(espera);
    while (true) {
      while (_tramas.isNotEmpty) {
        final t = _tramas.removeFirst();
        if (t.length < 10 || t[0] != 1 || t[1] != cual) continue;
        final cuerpo = Uint8List.sublistView(t, 8);
        // Los cuatro últimos bytes son el estado; el primero en 1 es un error.
        final estado = cuerpo.length >= 4 ? cuerpo.length - 4 : 0;
        if (cuerpo[estado] != 0) {
          throw FallaDePuerto(
            'La placa rechazó un paso de la carga '
            '(${cual.toRadixString(16)}-${cuerpo[estado + 1]}).',
          );
        }
        return (
          valor: ByteData.sublistView(t).getUint32(4, Endian.little),
          datos: cuerpo,
        );
      }
      final falta = hasta.difference(DateTime.now());
      if (_cortado) throw const FallaDePuerto('Se desenchufó la placa.');
      if (falta <= Duration.zero) {
        throw const FallaDePuerto('La placa dejó de contestar.');
      }
      final a = _aviso = Completer<void>();
      await a.future.timeout(falta, onTimeout: () {});
    }
  }
}

Uint8List _enteros(List<int> xs) {
  final d = ByteData(xs.length * 4);
  for (var i = 0; i < xs.length; i++) {
    d.setUint32(i * 4, xs[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

/// Reinicia la placa para que corra su programa.
Future<void> arrancar(PuertoSerie puerto) async {
  await puerto.lineas(dtr: false, rts: true);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await puerto.lineas(dtr: false, rts: false);
}
