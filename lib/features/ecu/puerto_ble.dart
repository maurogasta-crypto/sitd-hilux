/// La placa por Bluetooth (`sitd-67`): `PuertoBle.kt` del otro lado.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'puerto.dart';

/// Pide el permiso de conectarse. En Android 10 y 11 no existe: da que sí.
Future<bool> permisoDeBluetooth() async {
  try {
    return (await Permission.bluetoothConnect.request()).isGranted;
  } on PlatformException {
    // Hay otro pedido de permiso en pantalla. Si falta, lo dice el nativo.
    return true;
  }
}

class PuertoBle implements PuertoSerie {
  static const _ordenes = MethodChannel('uy.gasta.sitd_hilux/ble');
  static const _llega = EventChannel('uy.gasta.sitd_hilux/ble_bytes');

  final _bytes = StreamController<List<int>>.broadcast();
  StreamSubscription<dynamic>? _escucha;

  PuertoBle._();

  @override
  bool get esCable => false;

  /// Si este teléfono ya se vinculó alguna vez con la placa.
  static Future<bool> vinculada() async {
    try {
      return await _ordenes.invokeMethod<bool>('vinculada') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Se conecta a la placa vinculada.
  static Future<PuertoSerie> abrir() => _conectar('abrir');

  /// Vincula este teléfono. Android pide la clave en el medio: puede tardar lo
  /// que tarde la persona en escribirla.
  static Future<PuertoSerie> vincular(String direccion) =>
      _conectar('vincular', direccion);

  static Future<PuertoSerie> _conectar(String como, [String? con]) async {
    if (!await permisoDeBluetooth()) throw FallaDePuerto(porQueNo('permiso'));
    final p = PuertoBle._();
    p._escucha = _llega.receiveBroadcastStream().listen(
      (x) => p._bytes.add((x as List).cast<int>()),
      onError: (_) => p._soltar(),
      onDone: p._soltar,
    );
    try {
      final r = await _ordenes.invokeMethod<String>(como, con);
      if (r == 'abierto') return p;
      await p._soltar();
      throw FallaDePuerto(porQueNo(r));
    } on PlatformException catch (e) {
      await p._soltar();
      throw FallaDePuerto(porQueNo(e.message ?? e.code));
    } on MissingPluginException {
      await p._soltar();
      throw const FallaDePuerto('Esta versión no sabe usar el Bluetooth.');
    }
  }

  /// Lo que contesta `PuertoBle.kt`, dicho para una persona.
  static String porQueNo(String? r) => switch (r) {
    'sin vincular' => 'Este teléfono todavía no está vinculado con la placa.',
    'apagado' =>
      'El Bluetooth del teléfono está apagado. Prendelo y probá '
          'otra vez.',
    'permiso' =>
      'Falta el permiso de «Dispositivos cercanos». Se da en Ajustes, '
          'Aplicaciones, SITD Hilux, Permisos.',
    'lejos' =>
      'La placa no contesta por Bluetooth. Mirá que tenga corriente (el '
          'contacto puesto), que estés al lado y que no la esté usando otro '
          'teléfono.',
    'olvidada' =>
      'La placa ya no conoce a este teléfono. En los Ajustes de Bluetooth '
          'olvidá «SITD placa» y vinculala de nuevo con el cable.',
    'clave' =>
      'No se vinculó: la clave no se puso a tiempo o no era ésa. Probá de '
          'nuevo; cada vez da una clave nueva.',
    'otra' => 'Lo que contestó no es la placa de la Hilux.',
    'cerrado' => 'Se cortó la conexión con la placa.',
    _ => 'No se pudo por Bluetooth: ${r ?? 'sin motivo'}',
  };

  @override
  Stream<List<int>> get bytes => _bytes.stream;

  @override
  Future<void> escribir(List<int> datos) async {
    try {
      await _ordenes.invokeMethod<void>('escribir', Uint8List.fromList(datos));
    } on PlatformException catch (e) {
      throw FallaDePuerto('Se cortó con la placa: ${e.message ?? e.code}');
    }
  }

  /// Por Bluetooth no hay líneas que mover.
  @override
  Future<void> lineas({required bool dtr, required bool rts}) async {}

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
      // Ya estaba cortada.
    }
    await _soltar();
  }
}
