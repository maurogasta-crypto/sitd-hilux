/// La placa, por el cable o por Bluetooth: qué programa tiene, cargarle el nuestro y
/// hablarle a la ECU por ella (`sitd-61`).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cargador.dart';
import 'fuente_ecu.dart';
import 'puerto.dart';
import 'puerto_ble.dart';

/// El programa con el que esta app sabe hablar. El banco comprueba que sea el
/// mismo que dice `placa/src/main.cpp`.
const String programaDeLaPlaca = 'placa-3';

const String direccionDelPrograma =
    'https://github.com/maurogasta-crypto/sitd-hilux/releases/download/placa/placa.bin';

class Placa {
  final CanalPorPuerto canal;

  /// Lo que dice tener cargado, o `null` si no contesta nada nuestro.
  final String? programa;

  const Placa._(this.canal, this.programa);

  bool get lista => programa == programaDeLaPlaca;

  bool get porCable => canal.puerto.esCable;

  /// Abre el camino y averigua qué programa tiene. Por el cable, además, la
  /// reinicia: así empieza siempre de cero.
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

/// El sello del programa de la placa. Por el cable se la reinicia y lo dice al
/// arrancar; por Bluetooth reiniciarla cortaría la conexión: se le pregunta.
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
  final cable = canal.puerto.esCable;
  if (cable) await arrancar(canal.puerto);
  // Por si el saludo del arranque se perdió: también se le pregunta.
  final pregunta = Timer(
    cable ? espera ~/ 2 : Duration.zero,
    () => canal.mandar('V'),
  );
  final s = await llega;
  pregunta.cancel();
  return s;
}

/// La clave y la dirección que da la placa para vincular un teléfono.
typedef ParaVincular = ({String clave, String direccion});

/// Se la pide por el cable. `null` si la placa arrancó sin Bluetooth.
Future<ParaVincular?> pedirClave(
  CanalPorPuerto canal, {
  Duration espera = const Duration(seconds: 3),
}) async {
  final forma = RegExp(r'^E (\d{6}) ((?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2})$');
  final llega = canal.renglones
      .firstWhere((r) => r.startsWith('E '))
      .timeout(espera)
      .then<String?>((r) => r)
      .catchError((Object _) => null);
  canal.mandar('E');
  final m = forma.firstMatch(await llega ?? '');
  return m == null ? null : (clave: m[1]!, direccion: m[2]!.toUpperCase());
}

/// El cable si está enchufado; si no, Bluetooth. No hay nada que elegir.
Future<PuertoSerie> abrirLaPlaca({
  Future<PuertoSerie> Function() cable = PuertoUsb.abrir,
  Future<bool> Function() vinculada = PuertoBle.vinculada,
  Future<PuertoSerie> Function() bluetooth = PuertoBle.abrir,
}) async {
  try {
    return await cable();
  } on NadaEnchufado catch (e) {
    if (await vinculada()) return bluetooth();
    throw NadaEnchufado(
      '${e.dice} Para usarla sin cable, primero vinculala con este teléfono: '
      'el botón está más abajo.',
    );
  }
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
