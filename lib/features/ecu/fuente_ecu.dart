/// De dónde salen las respuestas de la ECU (`sitd-60`).
///
/// Interfaz por la misma razón que el GPS y la vibración: el banco tiene que
/// poder probar todo sin una camioneta. Hoy hay dos: la placa ([EcuPorPlaca])
/// y la de mentira (`ecu_simulada.dart`).
library;

import 'dart:async';

import 'kwp.dart';

abstract class FuenteDeEcu {
  /// Prueba los [arranques] hasta que uno contesta. `null` si ninguno.
  Future<Arranque?> conectar();

  /// Pide y espera. Devuelve los datos de la respuesta (`61 AD …`), o `null`
  /// si la ECU no contestó o dijo que no. Un pedido que no sea de lectura
  /// tira [PedidoProhibido] **antes** de salir.
  Future<List<int>?> pedir(List<int> datos);

  Future<void> cerrar();
}

/// Un cable de texto con la placa: USB hoy, Bluetooth si un día hace falta.
abstract class CanalDeTexto {
  Stream<String> get renglones;
  void mandar(String renglon);
  Future<void> cerrar();
}

/// La ECU a través de la placa, con el protocolo de texto de `placa/`:
///
/// | La app manda | La placa contesta |
/// |---|---|
/// | `C` | `C 1` (contestó el arranque 1) o `C 0` (ninguno) |
/// | `P 21AD` | `R 61AD…`, `N` (sin respuesta) o `X` (prohibido) |
///
/// Todo renglón que empiece con `#` es un comentario de la placa y se ignora.
/// La placa **también** tiene su lista de lectura: la de acá no alcanza sola.
class EcuPorPlaca implements FuenteDeEcu {
  final CanalDeTexto canal;
  final Duration espera;

  /// Probar los seis arranques, dos veces cada uno, lleva su tiempo.
  final Duration esperaDeConexion;

  EcuPorPlaca(
    this.canal, {
    this.espera = const Duration(seconds: 8),
    this.esperaDeConexion = const Duration(seconds: 60),
  });

  // De a uno: la línea K es un solo cable y las respuestas no traen número.
  Future<void> _turno = Future.value();

  Future<String?> _preguntar(
    String renglon,
    bool Function(String) sirve,
    Duration cuanto,
  ) {
    final listo = Completer<String?>();
    final antes = _turno;
    _turno = listo.future.then((_) {}, onError: (_) {});
    () async {
      await antes;
      try {
        final llega = canal.renglones
            .map((r) => r.trim())
            .firstWhere(sirve)
            .timeout(cuanto);
        // Se escucha antes de mandar: si no, una respuesta rápida se pierde.
        canal.mandar(renglon);
        listo.complete(await llega);
      } on TimeoutException {
        listo.complete(null);
      } on StateError {
        // El canal se cerró sin contestar: desenchufaron la placa.
        listo.complete(null);
      }
    }();
    return listo.future;
  }

  @override
  Future<Arranque?> conectar() async {
    final r = await _preguntar(
      'C',
      (r) => r.startsWith('C '),
      esperaDeConexion,
    );
    final n = r == null ? null : int.tryParse(r.substring(2).trim());
    for (final a in arranques) {
      if (a.numero == n) return a;
    }
    return null;
  }

  @override
  Future<List<int>?> pedir(List<int> datos) async {
    if (!sePuedePedir(datos)) throw PedidoProhibido(datos);
    final r = await _preguntar(
      'P ${enHexa(datos).replaceAll(' ', '')}',
      (r) => r == 'N' || r == 'X' || r.startsWith('R '),
      espera,
    );
    if (r == 'X') throw PedidoProhibido(datos);
    if (r == null || !r.startsWith('R ')) return null;
    final d = deHexa(r.substring(2));
    // Una respuesta que llegó tarde es del pedido de antes: no es de éste.
    if (d == null || !Trama(0, 0, d).contesta(datos)) return null;
    return d;
  }

  @override
  Future<void> cerrar() => canal.cerrar();
}
