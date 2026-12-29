import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/core/db/base.dart';
import 'package:sitd_hilux/features/calibracion/calibracion.dart';
import 'package:sitd_hilux/features/ecu/bloques.dart';
import 'package:sitd_hilux/features/ecu/ecu_simulada.dart';
import 'package:sitd_hilux/features/ecu/fuente_ecu.dart';
import 'package:sitd_hilux/features/ecu/kwp.dart';
import 'package:sitd_hilux/features/ecu/lectura.dart';
import 'package:sitd_hilux/ui/pantalla_ecu.dart';

// sitd-60: hablar con la ECU. Las tramas marcadas «captura» son de un Toyota
// diésel real leído con Techstream (hit-karlsruhe.de), no inventadas.

/// La placa de mentira: contesta renglones con una ECU simulada detrás.
class _Placa implements CanalDeTexto {
  final FuenteDeEcu ecu;
  final _sale = StreamController<String>.broadcast();
  final mandados = <String>[];
  bool muda = false;

  /// Un renglón que se cuela antes de la respuesta.
  String? antes;

  _Placa(this.ecu);

  @override
  Stream<String> get renglones => _sale.stream;

  @override
  void mandar(String r) {
    mandados.add(r);
    if (muda) return;
    () async {
      if (antes != null) _sale.add(antes!);
      if (r == 'C') {
        _sale.add('C ${(await ecu.conectar())?.numero ?? 0}');
      } else {
        final d = await ecu.pedir(deHexa(r.substring(2))!);
        _sale.add(d == null ? 'N' : 'R ${enHexa(d).replaceAll(' ', '')}');
      }
    }();
  }

  @override
  Future<void> cerrar() => _sale.close();
}

void main() {
  group('las tramas', () {
    test('captura: el saludo sale con su suma', () {
      expect(enHexa(const Trama(0x13, 0xF0, [0x81]).bytes), '81 13 F0 81 05');
      // El normalizado de fast init, que figura en la norma.
      expect(suma([0xC1, 0x33, 0xF1, 0x81]), 0x66);
    });

    test('captura: el eco se descarta y queda la respuesta', () {
      final eco = const Trama(0x13, 0xF0, [0x01, 0x9C]).bytes;
      final r = const Trama(0xF0, 0x13, [
        0x41,
        0x9C,
        0x48,
        0x39,
        0x41,
        0x40,
      ]).bytes;
      final d = desarmar([...eco, ...r], equipo: 0xF0);
      expect(d.tramas.single.datos.sublist(2), [0x48, 0x39, 0x41, 0x40]);
      expect(d.malas, 0);
    });

    test('un bit cambiado, una trama cortada o ruido no inventan un dato', () {
      final r = const Trama(0xF0, 0x13, [0x61, 0x05, 0x7C]).bytes;
      expect(desarmar([...r]..[4] ^= 1).tramas, isEmpty);
      expect(desarmar(r.sublist(0, r.length - 1)).tramas, isEmpty);
      expect(desarmar([0x00, 0xFF, 0x12, ...r]).tramas, hasLength(1));
      expect(desarmar(const []).tramas, isEmpty);
    });

    test('más de 63 datos llevan el largo aparte', () {
      final largos = List.generate(70, (i) => i);
      final t = Trama(0xF0, 0x13, largos);
      expect(t.bytes.first, 0x80);
      expect(desarmar(t.bytes).tramas.single.datos, largos);
    });

    test('una respuesta de otro pedido no pasa por ésta', () {
      const t = Trama(0xF0, 0x13, [0x61, 0x0C, 1, 2]);
      expect(t.contesta([0x21, 0x0C]), isTrue);
      expect(t.contesta([0x21, 0xAD]), isFalse);
      expect(const Trama(0, 0, [0x7F, 0x21, 0x12]).esNegativa, isTrue);
    });
  });

  group('sólo se lee', () {
    test('de los 256 servicios salen ocho', () {
      final abiertos = [
        for (var s = 0; s < 256; s++)
          if (sePuedePedir([s, 0])) s,
      ];
      expect(abiertos, serviciosDeLectura.keys);
    });

    test('mover piezas, borrar códigos y escribir no salen nunca', () async {
      final placa = _Placa(EcuSimulada());
      final ecu = EcuPorPlaca(placa);
      for (final s in [0x04, 0x10, 0x11, 0x14, 0x27, 0x2E, 0x30, 0x31, 0x3B]) {
        await expectLater(
          ecu.pedir([s, 0x25, 1, 1]),
          throwsA(isA<PedidoProhibido>()),
        );
      }
      expect(placa.mandados, isEmpty);
    });

    test('la placa y la app tienen la misma lista y los mismos saludos', () {
      final h = File('placa/lib/kline/kline.h').readAsStringSync();
      final lista = RegExp(r'DE_LECTURA\[\] = \{([^}]*)\}')
          .firstMatch(h)!
          .group(1)!;
      expect([
        for (final m in RegExp(r'0x(\w\w)').allMatches(lista))
          int.parse(m.group(1)!, radix: 16),
      ], serviciosDeLectura.keys);

      final filas = RegExp(
        r'\{(\d), (\d+), (true|false), (\d+), 0x(\w\w), 0x(\w\w)\}',
      ).allMatches(h).map((m) => [for (var i = 1; i <= 6; i++) m.group(i)!]);
      expect(filas, [
        for (final a in arranques)
          [
            '${a.numero}',
            '${a.baudios}',
            '${a.rapido}',
            '${a.bajoMs}',
            enHexa([a.direccion]),
            enHexa([a.equipo]),
          ],
      ]);
    });
  });

  test('la laptop lee la corrección igual que la app', () {
    final p = File('placa/laptop/hilux.py').readAsStringSync();
    expect(p, contains('ESCALA, CERO = $escalaCorreccion, 0x40'));
    expect(ceroCorreccion, 0x40);
    // La misma respuesta, con los cuatro donde dice la laptop.
    for (final b in [bloquesToyota.first, bloquesViejos.first]) {
      final donde = RegExp('"${b.clave}": (\\d+)').firstMatch(p)!.group(1)!;
      final datos = List.filled(23, 0x40);
      datos.setAll(int.parse(donde), [0x48, 0x39, 0x41, 0x40]);
      expect(b.traducir([0, 0, ...datos])[Dato.correccion1], 1.25);
    }
  });

  group('traducir', () {
    test('captura: 48 39 41 40 es la corrección de los cuatro', () {
      final b = bloquesViejos.first;
      final v = b.traducir([0x41, 0x9C, 0x48, 0x39, 0x41, 0x40]);
      expect(v[Dato.correccion1], closeTo(1.25, 0.01));
      expect(v[Dato.correccion2], closeTo(-1.09, 0.01));
      expect(v[Dato.correccion3], closeTo(0.16, 0.01));
      expect(v[Dato.correccion4], 0);
    });

    test('el bloque AD del 1KD: bytes 17 a 22', () {
      final d = List.filled(23, 0);
      d.setRange(17, 21, [0x40, 0x54, 0x2C, 0x40]);
      d.setRange(21, 23, [0x02, 0x00]);
      final v = bloquesToyota.first.traducir([0x61, 0xAD, ...d]);
      expect(v[Dato.correccion1], 0);
      expect(v[Dato.correccion2], closeTo(3.125, 1e-9));
      expect(v[Dato.correccion3], closeTo(-3.125, 1e-9));
      expect(v[Dato.volumen], closeTo(10, 0.01));
    });

    test('una respuesta corta no se completa con nada', () {
      for (final b in [...bloquesToyota, ...bloquesViejos]) {
        expect(b.traducir([0x61, b.pedido[1]]), isEmpty);
      }
    });

    test('las vueltas, la temperatura y el riel', () {
      expect(bloquesToyota[1].traducir([0x61, 0x0C, 0x0B, 0xB8]), {
        Dato.rpm: 750,
      });
      expect(bloquesToyota[2].traducir([0x61, 0x05, 0x7C]), {
        Dato.refrigerante: 84,
      });
      expect(bloquesToyota[3].traducir([0x61, 0x23, 0x0D, 0x48]), {
        Dato.riel: 34,
      });
    });

    test('captura: qué números dice tener', () {
      expect(losQueTiene(0, [0x08, 0x3B, 0, 0]), {
        0x05,
        0x0B,
        0x0C,
        0x0D,
        0x0F,
        0x10,
      });
      expect(losQueTiene(0x90, [0xFF, 0xF0]), {
        for (var n = 0x91; n <= 0x9C; n++) n,
      });
    });

    test('la escala se comprueba con el motor apagado', () {
      expect(escalaDeLaCorreccion([0x48, 0x39, 0x41, 0x40]), isTrue);
      expect(escalaDeLaCorreccion([0x80, 0x82, 0x7E, 0x80]), isFalse);
      expect(escalaDeLaCorreccion([0x40, 0x80, 0x40, 0x40]), isNull);
      expect(escalaDeLaCorreccion([0, 0, 0, 0]), isNull);
      expect(escalaDeLaCorreccion(const []), isNull);
    });
  });

  group('leer', () {
    for (final toyota in [true, false]) {
      test(
        'encuentra el dato con la numeración ${toyota ? '21' : '01'}',
        () async {
          final l = (await leerInyectores(EcuSimulada(toyota: toyota)))!;
          expect(l.familia, toyota ? 'toyota' : 'viejo');
          expect(l.valores[Dato.correccion3], closeTo(3.9, 0.2));
          expect(l.valores[Dato.volumen], closeTo(8.2, 0.05));
          expect(l.crudosDeLaCorreccion, hasLength(4));
          expect(juzgar(l, escala: true).aRevisar, [3]);
        },
      );
    }

    test('si nadie saluda, no hay lectura', () async {
      expect(await leerInyectores(EcuSimulada(arranque: null)), isNull);
    });

    test('el relevamiento trae lo que la ECU dice tener', () async {
      final ecu = EcuSimulada();
      await ecu.conectar();
      final r = await relevar(ecu);
      expect(r.keys, containsAll(['21AD', '210C', '2105', '2123', '010C']));
      expect(r['21AD'], startsWith('61 AD'));
      expect(r.containsKey('219C'), isFalse);
    });

    test('se guarda como calibración, con los crudos, y sube', () async {
      final base = Base.abrir(':memory:');
      addTearDown(base.cerrar);
      final l = (await leerInyectores(EcuSimulada()))!;
      final registro = RegistroDeCalibraciones(base);
      registro.guardar(
        Calibracion(tipo: 'ecu', inicio: 5, fin: 6, datos: l.aMapa()),
      );
      final c = registro.ultimas(tipo: 'ecu').single;
      expect((c.datos['crudos'] as Map)['21AD'], startsWith('61 AD'));
      expect(tiposDeCalibracion.keys, contains('ecu'));
      expect(
        reporteDeCalibracion(c, sello: 's', ahora: 7)['calibracion'],
        containsPair('tipo', 'ecu'),
      );
    });
  });

  group('lo que se dice', () {
    Future<Veredicto> de(EcuSimulada e, {bool? escala = true}) async =>
        juzgar((await leerInyectores(e))!, escala: escala);

    test('dentro de los límites', () async {
      final v = await de(EcuSimulada(correccion: const [1, -1, 0.5, -0.5]));
      expect(v.vale, isTrue);
      expect(v.aRevisar, isEmpty);
    });

    test('señala el cilindro y no culpa al inyector', () async {
      final v = await de(EcuSimulada());
      expect(v.aRevisar, [3]);
      expect(v.dice.join(' '), contains('No alcanza para culpar al inyector'));
    });

    test('frío, acelerado o con otra escala, no se compara', () async {
      expect((await de(EcuSimulada(refrigerante: 40))).vale, isFalse);
      expect((await de(EcuSimulada(rpm: 950))).vale, isFalse);
      expect((await de(EcuSimulada(), escala: false)).vale, isFalse);
    });

    test('sin haber comprobado la escala, lo avisa', () async {
      final v = await de(EcuSimulada(), escala: null);
      expect(v.dice.first, contains('motor apagado'));
    });

    test('los cuatro normales con mucho volumen: los cuatro tapados', () async {
      final v = await de(
        EcuSimulada(correccion: const [0, 0, 0, 0], volumen: 14),
      );
      expect(v.dice.join(' '), contains('los cuatro inyectores tapados'));
    });
  });

  group('a través de la placa', () {
    test('lee lo mismo que directo', () async {
      final ecu = EcuPorPlaca(_Placa(EcuSimulada(arranque: 2)));
      final l = (await leerInyectores(ecu, vueltas: 3))!;
      expect(l.arranque.numero, 2);
      expect(l.valores[Dato.correccion3], closeTo(3.9, 0.2));
      expect(l.sinRespuesta, 0);
    });

    test('los comentarios se saltean y lo atrasado se descarta', () async {
      final placa = _Placa(EcuSimulada())..antes = '# hola';
      final ecu = EcuPorPlaca(placa);
      expect(await ecu.conectar(), isNotNull);
      expect(await ecu.pedir([0x21, 0x05]), [0x61, 0x05, 0x7C]);
      placa.antes = 'R 610C0BB8';
      expect(await ecu.pedir([0x21, 0x05]), isNull);
    });

    test('dos pedidos juntos van de a uno', () async {
      final ecu = EcuPorPlaca(_Placa(EcuSimulada()));
      await ecu.conectar();
      final r = await Future.wait([
        ecu.pedir([0x21, 0x05]),
        ecu.pedir([0x21, 0x0D]),
      ]);
      expect(r[0]!.first, 0x61);
      expect(r[0]![1], 0x05);
      expect(r[1]![1], 0x0D);
    });

    test('una placa muda no cuelga la app', () async {
      final ecu = EcuPorPlaca(
        _Placa(EcuSimulada())..muda = true,
        espera: const Duration(milliseconds: 20),
        esperaDeConexion: const Duration(milliseconds: 20),
      );
      expect(await ecu.conectar(), isNull);
      expect(await ecu.pedir([0x21, 0xAD]), isNull);
    });
  });

  testWidgets('la pantalla lo muestra y dice que es simulado', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 1100));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(home: PantallaEcu(prender: ({required enable}) async {})),
    );
    await t.tap(find.text('Probar con una ECU simulada'));
    await t.pumpAndSettle();
    expect(find.textContaining('SIMULADA'), findsOneWidget);
    expect(find.text('Cilindro 3'), findsOneWidget);
    expect(find.textContaining('No alcanza para culpar'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
