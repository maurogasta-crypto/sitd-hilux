import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/features/ecu/placa.dart';
import 'package:sitd_hilux/features/ecu/puerto.dart';
import 'package:sitd_hilux/features/ecu/puerto_ble.dart';
import 'package:sitd_hilux/ui/pantalla_ecu.dart';

// sitd-67: la placa sin cable.

/// Una placa de mentira: contesta V, E y C igual que `placa/src/main.cpp`.
class _Placa implements PuertoSerie {
  @override
  final bool esCable;
  final String? programa;

  /// Lo que contesta a la E.
  final String clave;

  /// Al saludar a la ECU, se corta.
  final bool seCorta;
  final _sale = StreamController<List<int>>.broadcast();
  final escrito = <String>[];
  int reinicios = 0;
  bool cerrada = false;

  _Placa({
    required this.esCable,
    this.programa = programaDeLaPlaca,
    this.clave = 'E 012345 a0:b1:c2:d3:e4:f5',
    this.seCorta = false,
  });

  void _decir(String s) => _sale.add(utf8.encode('$s\r\n'));

  @override
  Stream<List<int>> get bytes => _sale.stream;

  @override
  Future<void> lineas({required bool dtr, required bool rts}) async {
    if (rts) return;
    reinicios++;
    if (programa != null) _decir('# $programa lista.');
  }

  @override
  Future<void> escribir(List<int> datos) async {
    final r = utf8.decode(datos).trim();
    escrito.add(r);
    if (programa == null) return;
    if (r == 'V') _decir('V $programa');
    if (r == 'E') _decir(esCable ? clave : 'X');
    if (r == 'C') seCorta ? unawaited(_sale.close()) : _decir('C 0');
  }

  @override
  Future<void> cerrar() async {
    cerrada = true;
    if (!_sale.isClosed) await _sale.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'los tres números del servicio son los mismos en la placa y en la app',
    () {
      final h = File('placa/lib/enlace/enlace.h').readAsStringSync();
      final k = File(
        'android/app/src/main/kotlin/uy/gasta/sitd_hilux/PuertoBle.kt',
      ).readAsStringSync();
      final forma = RegExp(r'"(7d1a[0-9a-f-]{32})"');
      List<String> de(String s) => [for (final m in forma.allMatches(s)) m[1]!];
      expect(de(h), hasLength(3));
      expect(de(k), de(h));
    },
  );

  test('no pide buscar aparatos', () {
    final m = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(m, contains('permission.BLUETOOTH_CONNECT'));
    expect(m, isNot(contains('permission.BLUETOOTH_SCAN')));
  });

  test('en la placa, la clave sólo sale por el cable', () {
    final c = File('placa/src/main.cpp').readAsStringSync();
    expect(
      c,
      matches(
        RegExp(
          r"'E'\) \{\s+if \(quien == &Serial\)\s+radio::vincular\(Serial\);",
        ),
      ),
    );
  });

  group('qué camino toma', () {
    final cable = _Placa(esCable: true);
    final aire = _Placa(esCable: false);
    Future<PuertoSerie> nada() async => throw const NadaEnchufado('No se ve.');

    test('el cable, si está enchufado', () async {
      expect(
        await abrirLaPlaca(
          cable: () async => cable,
          vinculada: () async => true,
          bluetooth: () async => aire,
        ),
        cable,
      );
    });

    test('Bluetooth, si no hay cable y está vinculada', () async {
      expect(
        await abrirLaPlaca(
          cable: nada,
          vinculada: () async => true,
          bluetooth: () async => aire,
        ),
        aire,
      );
    });

    test('sin ninguno de los dos dice cómo se vincula', () async {
      await expectLater(
        abrirLaPlaca(
          cable: nada,
          vinculada: () async => false,
          bluetooth: () async => aire,
        ),
        throwsA(
          isA<FallaDePuerto>().having(
            (f) => f.dice,
            'dice',
            contains('vinculala'),
          ),
        ),
      );
    });

    test('un cable que falla no se tapa con Bluetooth', () async {
      await expectLater(
        abrirLaPlaca(
          cable: () async => throw const FallaDePuerto('Falta el permiso'),
          vinculada: () async => true,
          bluetooth: () async => aire,
        ),
        throwsA(isA<FallaDePuerto>()),
      );
    });
  });

  test('por Bluetooth pregunta el programa sin reiniciar la placa', () async {
    final p = _Placa(esCable: false);
    final reloj = Stopwatch()..start();
    expect((await Placa.encontrar(() async => p)).lista, isTrue);
    expect(reloj.elapsedMilliseconds, lessThan(1000));
    expect(p.reinicios, 0);
    expect(p.escrito, ['V']);
  });

  test('entiende la clave, y que no haya', () async {
    Future<ParaVincular?> con(String r) =>
        pedirClave(CanalPorPuerto(_Placa(esCable: true, clave: r)));
    expect(await con('E 012345 a0:b1:c2:d3:e4:f5'), (
      clave: '012345',
      direccion: 'A0:B1:C2:D3:E4:F5',
    ));
    expect(await con('E 0'), isNull);
    expect(await con('E 12345 a0:b1:c2:d3:e4:f5'), isNull);
  });

  group('el puerto', () {
    const ordenes = MethodChannel('uy.gasta.sitd_hilux/ble');
    const permisos = MethodChannel('flutter.baseflow.com/permissions/methods');
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pedido = <MethodCall>[];
    late String contesta;
    late int permiso;
    late MockStreamHandlerEventSink llega;

    setUp(() {
      pedido.clear();
      contesta = 'abierto';
      permiso = 1;
      m.setMockMethodCallHandler(permisos, (c) async {
        return {for (final x in c.arguments as List) x: permiso};
      });
      m.setMockMethodCallHandler(ordenes, (c) async {
        pedido.add(c);
        return c.method == 'abrir' || c.method == 'vincular' ? contesta : null;
      });
      m.setMockStreamHandler(
        const EventChannel('uy.gasta.sitd_hilux/ble_bytes'),
        MockStreamHandler.inline(onListen: (_, s) => llega = s),
      );
    });
    tearDown(() {
      m.setMockMethodCallHandler(permisos, null);
      m.setMockMethodCallHandler(ordenes, null);
    });

    test('van y vienen renglones, y un corte se nota', () async {
      final c = CanalPorPuerto(await PuertoBle.abrir());
      final vio = <String>[];
      final fin = c.renglones.forEach(vio.add);
      c.mandar('V');
      llega.success(Uint8List.fromList(utf8.encode('V pla')));
      llega.success(Uint8List.fromList(utf8.encode('ca-3\r\n')));
      await pumpEventQueue();
      expect(vio, ['V placa-3']);
      expect(utf8.decode(pedido.last.arguments as Uint8List), 'V\n');
      expect(c.cortado, isFalse);
      llega.endOfStream();
      await fin;
      expect(c.cortado, isTrue);
    });

    test('cada motivo tiene su explicación', () async {
      final dichos = <String>{};
      for (final r in [
        'sin vincular',
        'apagado',
        'permiso',
        'lejos',
        'olvidada',
        'clave',
        'otra',
        'cerrado',
      ]) {
        contesta = r;
        try {
          await PuertoBle.vincular('A0:B1:C2:D3:E4:F5');
          fail('abrió con «$r»');
        } on FallaDePuerto catch (e) {
          expect(e.dice, isNot(startsWith('No se pudo por Bluetooth:')));
          dichos.add(e.dice);
        }
      }
      expect(dichos, hasLength(8));
    });

    test('sin el permiso no toca el Bluetooth', () async {
      permiso = 0;
      await expectLater(PuertoBle.abrir(), throwsA(isA<FallaDePuerto>()));
      expect(pedido, isEmpty);
    });
  });

  group('la pantalla', () {
    Future<void> abrir(
      WidgetTester t, {
      required PuertoSerie placa,
      PuertoSerie? aire,
      List<String>? direcciones,
    }) async {
      await t.binding.setSurfaceSize(const Size(360, 1300));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          home: PantallaEcu(
            prender: ({required enable}) async {},
            abrir: () async => placa,
            abrirCable: () async => placa,
            vincular: (d) async {
              direcciones?.add(d);
              return aire!;
            },
          ),
        ),
      );
    }

    Future<void> tocar(WidgetTester t, String que) async {
      await t.runAsync(() async {
        await t.tap(find.text(que));
        await Future<void>.delayed(const Duration(milliseconds: 600));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('vincular: da la clave, la prueba y suelta todo', (t) async {
      final cable = _Placa(esCable: true);
      final aire = _Placa(esCable: false);
      final d = <String>[];
      await abrir(t, placa: cable, aire: aire, direcciones: d);
      await tocar(t, 'Vincular con este teléfono');
      expect(find.textContaining('La clave es 012345'), findsOneWidget);
      expect(d, isEmpty);
      await tocar(t, 'Seguir');
      expect(d, ['A0:B1:C2:D3:E4:F5']);
      expect(find.textContaining('sin cable. Podés'), findsOneWidget);
      expect((cable.cerrada, aire.cerrada), (true, true));
      expect(t.takeException(), isNull);
    });

    testWidgets('otra versión, sin cable: pide el cable y no ofrece cargar', (
      t,
    ) async {
      await abrir(t, placa: _Placa(esCable: false, programa: 'placa-9'));
      await tocar(t, 'Leer los cuatro inyectores');
      expect(find.textContaining('Enchufala con el cable'), findsOneWidget);
      expect(find.text('Cargarle el programa'), findsNothing);
    });

    testWidgets('si se corta, no le echa la culpa a la ECU', (t) async {
      await abrir(t, placa: _Placa(esCable: false, seCorta: true));
      await tocar(t, 'Leer los cuatro inyectores');
      expect(find.textContaining('Se cortó la conexión'), findsOneWidget);
      expect(find.textContaining('no contestó a ninguno'), findsNothing);
    });
  });
}
