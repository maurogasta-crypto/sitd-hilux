/// Los dos caminos a la placa: el cable USB (`sitd-61`) y Bluetooth
/// (`sitd-67`). Por los dos van los mismos renglones.
///
/// La interfaz existe por lo mismo que las demás: el banco prueba el cargador y
/// la lectura contra un ESP32 emulado, sin teléfono ni cable.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'fuente_ecu.dart';

/// Un camino abierto a la placa: van y vienen bytes.
abstract class PuertoSerie {
  /// Por el cable se la puede reiniciar y cargarle un programa. Por Bluetooth
  /// no, y clave para vincular tampoco da.
  bool get esCable;

  Stream<List<int>> get bytes;
  Future<void> escribir(List<int> datos);

  /// Las dos líneas que en un ESP32 DevKit reinician el chip y eligen si
  /// arranca el programa o espera que le carguen otro.
  Future<void> lineas({required bool dtr, required bool rts});
  Future<void> cerrar();
}

/// Lo que se le dice a la persona cuando el cable no abre.
class FallaDePuerto implements Exception {
  final String dice;
  const FallaDePuerto(this.dice);
  @override
  String toString() => dice;
}

/// No hay ninguna placa enchufada. Es la única falla del cable después de la
/// cual tiene sentido probar por Bluetooth.
class NadaEnchufado extends FallaDePuerto {
  const NadaEnchufado(super.dice);
}

/// El cable de verdad, por el canal nativo (`PuertoUsb.kt`).
class PuertoUsb implements PuertoSerie {
  @override
  bool get esCable => true;

  static const _ordenes = MethodChannel('uy.gasta.sitd_hilux/usb');
  static const _llega = EventChannel('uy.gasta.sitd_hilux/usb_bytes');

  final _bytes = StreamController<List<int>>.broadcast();
  StreamSubscription<dynamic>? _escucha;

  PuertoUsb._();

  /// Busca la placa, pide el permiso si falta y abre.
  static Future<PuertoSerie> abrir() async {
    final p = PuertoUsb._();
    // Se escucha antes de abrir: lo primero que dice la placa al arrancar es
    // qué programa tiene.
    p._escucha = _llega.receiveBroadcastStream().listen(
      (x) => p._bytes.add((x as List).cast<int>()),
      onError: (_) => p._soltar(),
      onDone: p._soltar,
    );
    try {
      final r = await _ordenes.invokeMethod<String>('abrir');
      if (r == 'abierto') return p;
      await p._soltar();
      if (r == 'nada') {
        throw const NadaEnchufado(
          'El teléfono no ve la placa. Mirá que el adaptador OTG esté del lado '
          'del teléfono y que el cable sea de datos: muchos sólo cargan.',
        );
      }
      throw FallaDePuerto(switch (r) {
        'permiso' =>
          'Falta el permiso para usar la placa. Volvé a tocar y elegí '
              '«Aceptar».',
        _ => 'La placa está, pero no se pudo abrir: $r',
      });
    } on PlatformException catch (e) {
      await p._soltar();
      throw FallaDePuerto('No se pudo abrir la placa: ${e.message ?? e.code}');
    } on MissingPluginException {
      await p._soltar();
      throw const FallaDePuerto('Esta versión no sabe usar el puerto USB.');
    }
  }

  @override
  Stream<List<int>> get bytes => _bytes.stream;

  Future<void> _pedir(String que, [Object? con]) async {
    try {
      await _ordenes.invokeMethod<void>(que, con);
    } on PlatformException catch (e) {
      throw FallaDePuerto('Se cortó con la placa: ${e.message ?? e.code}');
    }
  }

  @override
  Future<void> escribir(List<int> datos) =>
      _pedir('escribir', Uint8List.fromList(datos));

  @override
  Future<void> lineas({required bool dtr, required bool rts}) =>
      _pedir('lineas', {'dtr': dtr, 'rts': rts});

  Future<void> _soltar() async {
    await _escucha?.cancel();
    _escucha = null;
    if (!_bytes.isClosed) await _bytes.close();
  }

  @override
  Future<void> cerrar() async {
    try {
      await _ordenes.invokeMethod<void>('cerrar');
    } on PlatformException {
      // Ya estaba desenchufada.
    }
    await _soltar();
  }
}

/// Los renglones de texto de la placa, sobre un puerto.
class CanalPorPuerto implements CanalDeTexto {
  final PuertoSerie puerto;
  final _renglones = StreamController<String>.broadcast();
  late final StreamSubscription<List<int>> _escucha;
  final _junta = <int>[];

  /// Se cortó sola: desenchufaron la placa, se apagó o quedó lejos.
  bool cortado = false;

  CanalPorPuerto(this.puerto) {
    _escucha = puerto.bytes.listen(
      (b) {
        for (final x in b) {
          if (x != 0x0A) {
            if (_junta.length < 4096) _junta.add(x);
            continue;
          }
          _renglones.add(utf8.decode(_junta, allowMalformed: true).trim());
          _junta.clear();
        }
      },
      onError: (_) => _corte(),
      onDone: _corte,
    );
  }

  void _corte() {
    cortado = true;
    _renglones.close();
  }

  @override
  Stream<String> get renglones => _renglones.stream;

  @override
  void mandar(String renglon) {
    // Si el cable se soltó, el que espera la respuesta se entera por el
    // silencio: acá no hay a quién avisarle.
    unawaited(
      puerto.escribir(utf8.encode('$renglon\n')).catchError((Object _) {}),
    );
  }

  @override
  Future<void> cerrar() async {
    await _escucha.cancel();
    await puerto.cerrar();
    if (!_renglones.isClosed) await _renglones.close();
  }
}
