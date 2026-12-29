/// Una ECU de mentira, para probar la app sin camioneta (`sitd-60`).
///
/// **Nada de lo que da es una medición y nunca se guarda.** Contesta con
/// tramas de verdad —armadas y desarmadas con su suma— para que pase por el
/// mismo camino que la de la camioneta.
library;

import 'dart:math' as math;

import 'bloques.dart';
import 'fuente_ecu.dart';
import 'kwp.dart';

class EcuSimulada implements FuenteDeEcu {
  /// Con qué saludo contesta. `null` si no contesta a ninguno.
  final int? arranque;

  /// `true` con los bloques `21`; `false` con los `01 9x`.
  final bool toyota;

  final List<double> correccion;
  final double volumen;
  final double rpm;
  final double refrigerante;
  final double riel;
  final math.Random _azar;

  Arranque? _abierto;

  EcuSimulada({
    this.arranque = 1,
    this.toyota = true,
    this.correccion = const [0.4, -0.6, 3.9, -0.9],
    this.volumen = 8.2,
    this.rpm = 750,
    this.refrigerante = 84,
    this.riel = 34,
    int semilla = 7,
  }) : _azar = math.Random(semilla);

  @override
  Future<Arranque?> conectar() async {
    for (final a in arranques) {
      if (a.numero == arranque) return _abierto = a;
    }
    return null;
  }

  @override
  Future<List<int>?> pedir(List<int> datos) async {
    if (!sePuedePedir(datos)) throw PedidoProhibido(datos);
    final a = _abierto;
    if (a == null) return null;
    final contesta = _responder(datos);
    if (contesta == null) return null;
    // Por el cable va el eco del pedido y atrás la respuesta.
    final cable = [
      ...Trama(a.direccion, a.equipo, datos).bytes,
      ...Trama(a.equipo, a.direccion, contesta).bytes,
    ];
    final t = desarmar(cable, equipo: a.equipo).tramas;
    return t.length == 1 && t.first.contesta(datos) ? t.first.datos : null;
  }

  @override
  Future<void> cerrar() async => _abierto = null;

  double _temblor(double cuanto) => (_azar.nextDouble() * 2 - 1) * cuanto;

  List<int> _dos(num x) {
    final n = x.round().clamp(0, 0xFFFF);
    return [n >> 8, n & 0xFF];
  }

  List<int> get _cuatro => [
    for (final c in correccion)
      ((c + _temblor(0.15)) / escalaCorreccion + ceroCorreccion).round().clamp(
        0,
        255,
      ),
  ];

  List<int>? _responder(List<int> p) {
    final numero = p.length > 1 ? p[1] : 0;
    final cuerpo = switch ((p[0], numero)) {
      (0x3E, _) => const <int>[],
      // Un código guardado, inventado, y el relleno.
      (0x03, _) => const [0x00, 0x93, 0x00, 0x00, 0x00, 0x00],
      // Las listas de lo que tiene.
      (0x21, 0x00) when toyota => const [0x08, 0x18, 0x00, 0x01],
      (0x21, 0x20) when toyota => const [0x20, 0x00, 0x00, 0x01],
      (0x21, 0xA0) when toyota => const [0x00, 0x08, 0x00, 0x01],
      (0x01, 0x00) => const [0x08, 0x18, 0x00, 0x00],
      (0x01, 0x90) when !toyota => const [0x84, 0x10],
      (0x21, 0xAD) when toyota => [
        ...List.filled(16, 0),
        128,
        ..._cuatro,
        ..._dos(volumen / 0.0195312),
      ],
      (0x21, 0x0C) when toyota => _dos((rpm + _temblor(8)) * 4),
      (0x21, 0x05) when toyota => [(refrigerante + 40).round()],
      (0x21, 0x23) when toyota => _dos((riel + _temblor(0.6)) * 100),
      (0x21, 0x0D) when toyota => [0],
      (0x01, 0x9C) when !toyota => _cuatro,
      (0x01, 0x91) when !toyota => _dos(volumen / 0.0195),
      (0x01, 0x0C) => _dos((rpm + _temblor(8)) * 4),
      (0x01, 0x05) => [(refrigerante + 40).round()],
      (0x01, 0x96) when !toyota => [(riel + _temblor(0.6)).round()],
      (0x01, 0x0D) => [0],
      _ => null,
    };
    if (cuerpo == null) return null;
    return [p[0] + 0x40, if (p.length > 1) p[1], ...cuerpo];
  }
}
