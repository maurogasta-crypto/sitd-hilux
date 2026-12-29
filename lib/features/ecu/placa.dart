/// La placa enchufada al teléfono: qué programa tiene, cargarle el nuestro y
/// hablarle a la ECU por ella (`sitd-61`).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cargador.dart';
import 'fuente_ecu.dart';
import 'puerto.dart';

/// El programa con el que esta app sabe hablar. El banco comprueba que sea el
/// mismo que dice `placa/src/main.cpp`.
const String programaDeLaPlaca = 'placa-2';

const String direccionDelPrograma =
    'https://github.com/maurogasta-crypto/sitd-hilux/releases/download/placa/placa.bin';

class Placa {
  final CanalPorPuerto canal;

  /// Lo que dice tener cargado, o `null` si no contesta nada nuestro.
  final String? programa;

  const Placa._(this.canal, this.programa);

  bool get lista => programa == programaDeLaPlaca;

  /// Abre el cable, reinicia la placa y escucha qué dice al arrancar.
  static Future<Placa> encontrar(
    Future<PuertoSerie> Function() abrir, {
    Duration espera = const Duration(seconds: 3),
  }) async {
    final canal = CanalPorPuerto(await abrir());
    try {
      return Placa._(canal, await quePrograma(canal, espera: espera));
    } catch (_) {
      await canal.cerrar();
      rethrow;
    }
  }

  FuenteDeEcu get ecu => EcuPorPlaca(canal);

  Future<void> cerrar() => canal.cerrar();
}

/// Reinicia la placa y devuelve el sello del programa que arranca.
Future<String?> quePrograma(
  CanalPorPuerto canal, {
  Duration espera = const Duration(seconds: 3),
}) async {
  final sello = RegExp(r'(?:^# |^V )(placa-\d+)');
  final llega = canal.renglones
      .map((r) => sello.firstMatch(r)?.group(1))
      .firstWhere((s) => s != null)
      .timeout(espera)
      .then<String?>((s) => s)
      .catchError((Object _) => null);
  await arrancar(canal.puerto);
  // Por si el saludo del arranque se perdió: también se le pregunta.
  final pregunta = Timer(espera ~/ 2, () => canal.mandar('V'));
  final s = await llega;
  pregunta.cancel();
  return s;
}

/// Trae el programa de la placa y lo deja guardado en [guardado], para poder
/// cargarlo después sin señal. Sin señal, usa el guardado.
Future<Uint8List> traerPrograma(File guardado, {http.Client? cliente}) async {
  final c = cliente ?? http.Client();
  try {
    final r = await c
        .get(Uri.parse(direccionDelPrograma))
        .timeout(const Duration(seconds: 60));
    if (r.statusCode == 200 && problemaDelPrograma(r.bodyBytes) == null) {
      await guardado.writeAsBytes(r.bodyBytes, flush: true);
      return r.bodyBytes;
    }
  } on Exception {
    // Sin señal: sigue con el guardado.
  } finally {
    if (cliente == null) c.close();
  }
  if (guardado.existsSync()) {
    final b = await guardado.readAsBytes();
    if (problemaDelPrograma(b) == null) return b;
  }
  throw const FallaDePuerto(
    'No se pudo bajar el programa de la placa. Hace falta internet la primera '
    'vez; después queda guardado en el teléfono.',
  );
}
