import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sitd_hilux/features/ecu/buscar.dart';
import 'package:sitd_hilux/features/ecu/cargador.dart';
import 'package:sitd_hilux/features/ecu/ecu_simulada.dart';
import 'package:sitd_hilux/features/ecu/placa.dart';
import 'package:sitd_hilux/features/ecu/puerto.dart';
import 'package:sitd_hilux/ui/pantalla_ecu.dart';

/// Un ESP32 de mentira: su cargador de fábrica y, al arrancar, el programa.
class _Esp32 implements PuertoSerie {
  @override
  bool get esCable => true;

  final _sale = StreamController<List<int>>.broadcast();
  final _slip = DeSlip();
  final memoria = Uint8List(4 * 1024 * 1024)..fillRange(0, 4 << 20, 0xFF);

  /// Qué dice el programa al arrancar; `null` si no hay ninguno nuestro.
  String? programa;
  bool enCarga = false;
  bool entraEnCarga;
  bool anotaMal;
  int chip;
  int _desde = 0;
  bool _enReinicio = false;
  final _ordenes = <int>[];

  _Esp32({
    this.programa,
    this.entraEnCarga = true,
    this.anotaMal = false,
    this.chip = 0x00F01D83,
  });

  @override
  Stream<List<int>> get bytes => _sale.stream;

  void decir(String s) => _sale.add(utf8.encode('$s\r\n'));

  @override
  Future<void> lineas({required bool dtr, required bool rts}) async {
    if (rts && !dtr) _enReinicio = true;
    if (!rts && _enReinicio) {
      _enReinicio = false;
      enCarga = dtr && entraEnCarga;
      _sale.add(utf8.encode('rst:0x1 (POWERON_RESET)\r\n'));
      if (!enCarga && programa != null) decir('# $programa lista. Se manda C');
    }
  }

  @override
  Future<void> escribir(List<int> datos) async {
    if (!enCarga) {
      if (utf8.decode(datos, allowMalformed: true).trim() == 'V' &&
          programa != null) {
        decir('V $programa');
      }
      return;
    }
    for (final t in _slip.sumar(datos)) {
      _atender(t);
    }
  }

  void _atender(Uint8List t) {
    final d = ByteData.sublistView(t);
    final cual = t[1];
    _ordenes.add(cual);
    expect(d.getUint16(2, Endian.little), t.length - 8);
    var valor = 0;
    var cuerpo = <int>[];
    switch (cual) {
      case 0x0A:
        valor = chip;
      case 0x02:
        _desde = d.getUint32(20, Endian.little);
      case 0x03:
        final n = d.getUint32(8, Endian.little);
        final i = d.getUint32(12, Endian.little);
        final p = t.sublist(24);
        expect(p.length, n);
        expect(d.getUint32(4, Endian.little), p.fold(0xEF, (a, b) => a ^ b));
        memoria.setAll(_desde + i * n, p);
        if (anotaMal && i == 3) memoria[_desde + i * n] ^= 1;
      case 0x13:
        final a = d.getUint32(8, Endian.little);
        final n = d.getUint32(12, Endian.little);
        cuerpo = ascii.encode(
          md5.convert(memoria.sublist(a, a + n)).toString(),
        );
        programa = 'placa-3';
    }
    final r = ByteData(8)
      ..setUint8(0, 1)
      ..setUint8(1, cual)
      ..setUint16(2, cuerpo.length + 4, Endian.little)
      ..setUint32(4, valor, Endian.little);
    final sale = enSlip([...r.buffer.asUint8List(), ...cuerpo, 0, 0, 0, 0]);
    for (var v = 0; v < (cual == 0x08 ? 8 : 1); v++) {
      // Partido en dos: por USB no llega entero.
      _sale
        ..add(sale.sublist(0, 5))
        ..add(sale.sublist(5));
    }
  }

  @override
  Future<void> cerrar() async {
    if (!_sale.isClosed) await _sale.close();
  }
}

Uint8List _programa([int largo = 0x10000 + 5000]) {
  final azar = Random(7);
  final p = Uint8List.fromList(List.generate(largo, (_) => azar.nextInt(256)));
  p[0x1000] = 0xE9;
  p[0x10000] = 0xE9;
  return p;
}

void main() {
  test('el sello que espera la app es el del programa de la placa', () {
    final cpp = File('placa/src/main.cpp').readAsStringSync();
    expect(cpp, contains('VERSION = "$programaDeLaPlaca"'));
  });

  group('el envoltorio', () {
    test('va y vuelve, partido y con basura delante', () {
      final m = [1, 0xC0, 0xDB, 2, 0xDC, 0xDD];
      final s = DeSlip();
      final salen = <Uint8List>[];
      for (final b in [65, 66, ...enSlip(m), ...enSlip(m)]) {
        salen.addAll(s.sumar([b]));
      }
      expect(salen, [m, m]);
    });
  });

  group('cargar el programa', () {
    test('queda igual byte a byte y arranca', () async {
      final e = _Esp32();
      final p = _programa();
      final partes = <double>[];
      // Los teléfonos vinculados: cargar un programa nuevo no los borra.
      e.memoria.fillRange(anotadorDesde, anotadorHasta, 0x5A);
      await Cargador(e).cargar(p, alAvanzar: partes.add);
      expect(e.memoria.sublist(0, anotadorDesde), p.sublist(0, anotadorDesde));
      expect(
        e.memoria.sublist(anotadorDesde, anotadorHasta),
        everyElement(0x5A),
      );
      expect(
        e.memoria.sublist(anotadorHasta, p.length),
        p.sublist(anotadorHasta),
      );
      expect(partes.last, 1);
      expect(e.enCarga, isFalse);
      expect(await quePrograma(CanalPorPuerto(e)), 'placa-3');
    });

    test('si quedó distinto lo dice', () async {
      await expectLater(
        Cargador(_Esp32(anotaMal: true)).cargar(_programa()),
        throwsA(
          isA<FallaDePuerto>().having((f) => f.dice, 'dice', contains('igual')),
        ),
      );
    });

    test('si no entra en modo de carga, dice lo del botón', () async {
      await expectLater(
        Cargador(_Esp32(entraEnCarga: false), intentos: 1).cargar(_programa()),
        throwsA(
          isA<FallaDePuerto>().having((f) => f.dice, 'dice', contains('BOOT')),
        ),
      );
    });

    test('a otro chip no le graba nada', () async {
      final e = _Esp32(chip: 9);
      await expectLater(
        Cargador(e).cargar(_programa()),
        throwsA(isA<FallaDePuerto>()),
      );
      expect(e._ordenes, isNot(contains(0x02)));
    });

    test('desenchufar en el medio no lo deja colgado', () async {
      final e = _Esp32();
      final f = Cargador(e).cargar(
        _programa(),
        alAvanzar: (x) {
          if (x > 0.5) unawaited(e.cerrar());
        },
      );
      await expectLater(
        f.timeout(const Duration(seconds: 4)),
        throwsA(isA<Object>().having((x) => x is TimeoutException, 't', false)),
      );
    });

    test('una página de error no es un programa', () {
      expect(problemaDelPrograma(utf8.encode('Not Found')), isNotNull);
      expect(problemaDelPrograma(_programa()..[0x1000] = 0), isNotNull);
      expect(problemaDelPrograma(_programa()), isNull);
    });
  });

  group('traer el programa', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync());
    tearDown(() => dir.deleteSync(recursive: true));

    test('lo guarda, y sin señal usa el guardado', () async {
      final f = File('${dir.path}/placa.bin');
      final p = _programa();
      final con = MockClient((_) async => http.Response.bytes(p, 200));
      final sin = MockClient((_) async => throw http.ClientException('no'));
      expect(await traerPrograma(f, cliente: con), p);
      expect(await traerPrograma(f, cliente: sin), p);
    });

    test(
      'sin señal ni guardado lo dice, y un error no pisa el bueno',
      () async {
        final f = File('${dir.path}/placa.bin');
        final mal = MockClient((_) async => http.Response('no está', 404));
        await expectLater(
          traerPrograma(f, cliente: mal),
          throwsA(isA<FallaDePuerto>()),
        );
        f.writeAsBytesSync(_programa());
        expect(await traerPrograma(f, cliente: mal), _programa());
      },
    );
  });

  group('la placa enchufada', () {
    test('dice qué programa tiene', () async {
      final p = await Placa.encontrar(() async => _Esp32(programa: 'placa-3'));
      expect(p.lista, isTrue);
      final v = await Placa.encontrar(() async => _Esp32(programa: 'placa-1'));
      expect((v.programa, v.lista), ('placa-1', false));
      final n = await Placa.encontrar(
        () async => _Esp32(),
        espera: const Duration(milliseconds: 60),
      );
      expect((n.programa, n.lista), (null, false));
    });
  });

  group('encontrar una señal', () {
    Foto f(int a, int b) => {
      '2105': [0x61, 0x05, a, b],
    };

    test('ve lo que cambió y volvió', () {
      final c = queCambio([f(0x10, 5), f(0x10, 9)], [f(0x14, 7), f(0x14, 6)], [
        f(0x10, 8),
        f(0x10, 5),
      ]);
      expect(c.single.toString(), '2105, byte 0: de 16 a 20 (una llave)');
    });

    test('lo que se va y no vuelve no es la señal', () {
      expect(queCambio([f(80, 0)], [f(81, 0)], [f(82, 0)]), isEmpty);
    });

    test('no se vuelven a leer las listas ni los códigos', () {
      expect(
        pedidosEnVivo({
          '2100': '',
          '2120': '',
          '2110': '',
          '21AD': '',
          '0105': '',
          '1A80': '',
          '03': '',
        }),
        ['2110', '21AD', '0105'],
      );
    });

    test(
      'contra la ECU simulada, sin tocar nada no encuentra una llave',
      () async {
        final e = EcuSimulada();
        await e.conectar();
        final a = await fotos(e, ['2105', '010C']);
        expect(a, hasLength(2));
        expect(a.first['2105']!.first, 0x61);
      },
    );
  });

  testWidgets('sin programa ofrece cargarlo', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 1100));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: PantallaEcu(
          prender: ({required enable}) async {},
          abrir: () async => _Esp32(),
        ),
      ),
    );
    // Con el reloj de verdad: cerrar un puerto espera cosas que el reloj de
    // mentira no hace pasar.
    await t.runAsync(() async {
      await t.tap(find.text('Leer los cuatro inyectores'));
      await Future<void>.delayed(const Duration(milliseconds: 3500));
    });
    await t.pump();
    expect(find.textContaining('no tiene nuestro programa'), findsOneWidget);
    expect(find.text('Cargarle el programa'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sin placa lo dice y no se rompe', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: PantallaEcu(
          prender: ({required enable}) async {},
          abrir: () async => throw const FallaDePuerto('No se ve la placa.'),
        ),
      ),
    );
    await t.tap(find.text('Leer los cuatro inyectores'));
    await t.pumpAndSettle();
    expect(find.text('No se ve la placa.'), findsOneWidget);
  });
}
