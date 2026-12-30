import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sitd_hilux/features/ecu/codigos.dart';
import 'package:sitd_hilux/features/ecu/ecu_simulada.dart';
import 'package:sitd_hilux/features/ecu/fuente_ecu.dart';
import 'package:sitd_hilux/features/ecu/kwp.dart';
import 'package:sitd_hilux/features/guia/almacen.dart';
import 'package:sitd_hilux/features/guia/guia.dart';
import 'package:sitd_hilux/features/nube/credencial.dart';
import 'package:sitd_hilux/features/nube/subida.dart';
import 'package:sitd_hilux/ui/pantalla_guia.dart';

/// La guía (`sitd-62`). **Todo lo de acá es inventado**: el manual no entra a
/// este repositorio, tampoco en una prueba.
final _fichas = [
  {
    'id': 'c-P1',
    'tipo': 'codigo',
    'sistema': 'motor',
    'titulo': 'Se perdió la señal del cuentavueltas',
    'codigo': 'P9991',
    'texto': ['Un texto de prueba.'],
    'filas': [
      ['Lo normal', '7 a 9 V'],
    ],
    'causas': ['El cable'],
    'pasos': ['Mirar', 'Medir'],
    'ver': ['v-uno', 'no-existe'],
    'pag': ['90-2'],
  },
  {
    'id': 'v-uno',
    'tipo': 'valor',
    'titulo': 'Presión del riel',
    'texto': ['Con material limpio.'],
    'pag': ['90-1'],
  },
  {
    'id': 'a-uno',
    'tipo': 'prueba',
    'titulo': 'Mover la mariposa',
    'bloqueada': true,
    'pag': ['90-3'],
  },
  {'id': 'z', 'titulo': 'No se entiende: no dice qué es'},
  {
    'id': 's-uno',
    'tipo': 'servicio',
    'sistema': 'motor',
    'titulo': 'Cambiar el aceite inventado',
    'cada': {
      'km': 10000,
      'meses': 12,
      'duro': {'km': 5000, 'meses': 6},
    },
    'lleva': ['3 litros de nada'],
    'avisos': ['Está caliente.'],
    'pasos': ['Vaciar', 'Llenar'],
    'comprobar': ['Que no pierda'],
    'nuestra': true,
  },
  {
    'id': 'm-uno',
    'tipo': 'cambio',
    'titulo': 'Ponerle algo',
    'estado': 'Idea',
    'medir': [
      ['La altura de prueba', 'v-uno'],
      ['El ancho', ''],
    ],
    'toca': [
      ['motor', 'Se mueve la zaranda'],
    ],
    'vuelta': ['Sacarlo'],
  },
];
final _paginas = [
  {
    'p': '90-10',
    's': 'Frenos',
    't': ['LAST PAGE'],
    'x': 'nothing here',
  },
  {
    'p': '90-2',
    's': 'Motor',
    't': ['TACHOMETER CIRCUIT'],
    'k': ['cuentavueltas'],
    'g': [
      {
        'c': 'Z99999',
        'r': [0.1, 0.1, 0.5, 0.4],
        'q': 'electrico',
        'k': ['cuentavueltas'],
        'd': 'ECM Meter',
      },
      {
        'c': 'roto',
        'r': [0.5, 0.1, 0.1, 0.4],
      },
    ],
    'x': 'Replace the injector.',
  },
  {
    'p': '90-1',
    's': 'Motor',
    't': ['FUEL'],
    'x': 'raw material',
  },
];

/// Las mismas, en castellano. La 90-10 no está: se muestra la original.
final _castellano = [
  {
    'p': '90-2',
    'h': 'abc12345',
    't': ['CIRCUITO DEL CUENTAVUELTAS'],
    'x': 'Cambiar el pico de prueba.',
    'g': {'Z99999': 'ECM Tablero'},
  },
];
final _indice = jsonEncode({
  'terminos': {'injector': 'inyector', 'tachometer': 'cuentavueltas'},
  'tipos': {'electrico': 'diagrama eléctrico'},
  'nombres': {'motor': 'Motor'},
  'clases': [
    ['codigo', 'Códigos de falla', 'codigo', 'diagnostico'],
    ['servicio', 'Servicios', 'servicio', 'servicio'],
    ['cambio', 'Modificaciones', 'cambio', 'cambio'],
    ['valor', 'Valores normales', 'valor', 'consulta'],
    ['prueba', 'Pruebas que mueven algo', 'prueba', 'consulta'],
  ],
  'partes': [
    {'id': 'guia-motor', 'h': 'a1'},
  ],
  'castellano': [
    {'id': 'es-texto-90-0', 'h': 'c1'},
  ],
  'textos': [
    {'id': 'texto-90-0', 'h': 'b1'},
  ],
});

Guia _guia() => Guia.deJson(
  indice: _indice,
  partes: [jsonEncode(_fichas)],
  textos: [jsonEncode(_paginas)],
  castellano: [jsonEncode(_castellano)],
);

/// Una base de mentira: anota lo que le piden.
class _Base {
  final pedidos = <String>[];
  final docs = <String, Map<String, dynamic>>{
    'analisis/guia-indice': {
      'json': {'stringValue': _indice},
    },
    'analisis/guia-motor': {
      'json': {'stringValue': jsonEncode(_fichas)},
    },
    'manual/indice': {
      'json': {'stringValue': _indice},
    },
    'manual/es-texto-90-0': {
      'gz': {
        'bytesValue': base64Encode(
          gzip.encode(utf8.encode(jsonEncode(_castellano))),
        ),
      },
    },
    'manual/texto-90-0': {
      'gz': {
        'bytesValue': base64Encode(
          gzip.encode(utf8.encode(jsonEncode(_paginas))),
        ),
      },
    },
  };
  bool sinReglas = false;

  Future<({Map<String, dynamic>? campos, String? falla, int? codigo})> leer(
    String ruta,
  ) async {
    pedidos.add(ruta);
    if (sinReglas && ruta.startsWith('manual/')) {
      return (campos: null, falla: 'no deja', codigo: 403);
    }
    final d = docs[ruta];
    return d == null
        ? (campos: null, falla: 'no está', codigo: 404)
        : (campos: d, falla: null, codigo: 200);
  }
}

class _Muda implements FuenteDeEcu {
  final Map<int, List<int>> dice;
  const _Muda(this.dice);
  @override
  Future<Arranque?> conectar() async => arranques.first;
  @override
  Future<List<int>?> pedir(List<int> datos) async => dice[datos.first];
  @override
  Future<void> cerrar() async {}
}

void main() {
  test('la forma de la hoja sale del PNG, y sin PNG es A4 (sitd-66)', () {
    Uint8List png(int ancho, int alto) {
      final b = Uint8List(24)
        ..[0] = 0x89
        ..[1] = 0x50;
      ByteData.sublistView(b)
        ..setUint32(16, ancho)
        ..setUint32(20, alto);
      return b;
    }

    expect(formaDeHoja(png(1275, 1650)), closeTo(0.7727, 0.001)); // carta
    expect(formaDeHoja(png(1773, 1240)), closeTo(1.43, 0.001)); // acostada
    expect(formaDeHoja(png(0, 0)), closeTo(0.7067, 0.001));
    expect(formaDeHoja(Uint8List(3)), closeTo(0.7067, 0.001));
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('guia'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('la forma', () {
    test('lo que no se entiende se saltea y no rompe', () {
      final g = _guia();
      expect(g.fichas.map((f) => f.id), [
        'c-P1',
        'v-uno',
        'a-uno',
        's-uno',
        'm-uno',
      ]);
      expect(g.pagina('90-2')!.figuras.map((f) => f.numero), ['Z99999']);
      expect(g.ficha('a-uno')!.bloqueada, isTrue);
    });

    test('las páginas van en el orden del libro, no del alfabeto', () {
      expect(_guia().paginas.map((p) => p.numero), ['90-1', '90-2', '90-10']);
      final g = _guia();
      expect(g.vecina(g.pagina('90-1')!, 1)!.numero, '90-2');
      expect(g.vecina(g.pagina('90-2')!, 1), isNull);
    });

    test('una ficha encuentra sus dibujos, y una página sus fichas', () {
      final g = _guia();
      expect(g.figurasDe(g.ficha('c-P1')!).single.numero, 'Z99999');
      expect(g.citan('90-2').single.codigo, 'P9991');
      expect(g.codigo('p9991')!.id, 'c-P1');
    });

    test(
      'por sistema, en el orden de la base; y un código repetido, el primero',
      () {
        Ficha f(String id, String s) => Ficha(
          id: id,
          tipo: 'codigo',
          sistema: s,
          titulo: id,
          codigo: 'P9992',
        );
        final g = Guia(
          nombres: const {'motor': 'Motor', 'otro': 'Otro'},
          fichas: [f('a', 'otro'), f('b', 'nuevo'), f('c', 'motor')],
        );
        expect(g.codigo('P9992')!.id, 'c');
        expect(g.porSistema('codigo').keys, ['Motor', 'Otro', 'nuevo']);
        expect(Guia(fichas: [f('a', 'x')]).codigo('P9992')!.id, 'a');
      },
    );
  });

  group('buscar', () {
    test('en castellano encuentra lo que el manual dice en inglés', () {
      expect(_guia().buscar('inyectores').paginas.single.numero, '90-2');
    });
    test('sin tildes y por el número de un dibujo', () {
      expect(_guia().buscar('presion').fichas.single.id, 'v-uno');
      expect(_guia().buscar('z99999').figuras.single.pagina, '90-2');
      expect(_guia().buscar('diagrama electrico').figuras, hasLength(1));
      expect(_guia().buscar('90-10').paginas.first.numero, '90-10');
    });
    test('tienen que estar todas las palabras', () {
      expect(_guia().buscar('presion embrague').nada, isTrue);
      expect(_guia().buscar('   ').nada, isTrue);
    });
    test('una palabra vale desde su principio', () {
      expect(empiezaUnaPalabra('material', 'riel'), isFalse);
      expect(empiezaUnaPalabra('material riel', 'riel'), isTrue);
      expect(empiezaUnaPalabra('(riel', 'riel'), isTrue);
      expect(empiezaUnaPalabra('', 'riel'), isFalse);
    });
  });

  group('la copia en el teléfono', () {
    test('baja todo una vez y después sólo mira los índices', () async {
      final b = _Base();
      final a = AlmacenDeGuia(carpeta: dir, leer: b.leer);
      expect((await a.cargar()).vacia, isTrue);
      expect(await a.sincronizar(), (cambio: true, falla: null));
      final g = await a.cargar();
      expect(g.fichas, hasLength(5));
      expect(g.paginas, hasLength(3));
      b.pedidos.clear();
      expect(await a.sincronizar(), (cambio: false, falla: null));
      expect(b.pedidos, ['analisis/guia-indice', 'manual/indice']);
    });

    test('sin las reglas nuevas hay fichas igual, y dice qué falta', () async {
      final b = _Base()..sinReglas = true;
      final a = AlmacenDeGuia(carpeta: dir, leer: b.leer);
      expect(await a.sincronizar(), (cambio: true, falla: 'no deja'));
      final g = await a.cargar();
      expect(g.fichas, hasLength(5));
      expect(g.paginas, isEmpty);
      expect(g.buscar('cuentavueltas').fichas, isNotEmpty);
    });

    test('si falta una parte, el índice no se da por bueno', () async {
      final b = _Base();
      final parte = b.docs.remove('manual/texto-90-0')!;
      final a = AlmacenDeGuia(carpeta: dir, leer: b.leer);
      expect((await a.sincronizar()).falla, 'no está');
      b.docs['manual/texto-90-0'] = parte;
      expect((await a.sincronizar()).cambio, isTrue);
      expect((await a.cargar()).paginas, hasLength(3));
    });

    test(
      'una página se baja una vez y queda; todas, se pueden cortar',
      () async {
        final b = _Base();
        for (var i = 0; i < 20; i++) {
          b.docs['manual/p-91-$i'] = {
            'png': {
              'bytesValue': base64Encode([i, 2, 3]),
            },
          };
        }
        final a = AlmacenDeGuia(carpeta: dir, leer: b.leer);
        expect((await a.pagina('91-3')).png, [3, 2, 3]);
        await a.pagina('91-3');
        expect(b.pedidos, ['manual/p-91-3']);
        final todas = [for (var i = 0; i < 20; i++) Pagina(numero: '91-$i')];
        final corte = await a.bajarTodas(todas, sigue: (n, _) => n < 6);
        expect(corte, (bajadas: 6, falla: null));
        final resto = await a.bajarTodas(todas, sigue: (_, _) => true);
        expect(resto, (bajadas: 13, falla: null));
        expect(todas.every((x) => a.tienePagina(x.numero)), isTrue);
        expect(
          (await a.bajarTodas(const [
            Pagina(numero: '91-99'),
          ], sigue: (_, _) => true)).falla,
          'no está',
        );
      },
    );

    test('la página en castellano y la original no se pisan, y una traducción '
        'corregida se baja de nuevo', () async {
      final b = _Base();
      Map<String, dynamic> png(int n) => {
        'png': {
          'bytesValue': base64Encode([n]),
        },
      };
      b.docs['manual/p-90-2'] = png(1);
      b.docs['manual/e-90-2'] = png(2);
      b.docs['manual/e-90-21'] = png(9);
      final a = AlmacenDeGuia(carpeta: dir, leer: b.leer);
      expect((await a.pagina('90-2', es: 'aa')).png, [2]);
      expect((await a.pagina('90-2')).png, [1]);
      expect((await a.pagina('90-21', es: 'zz')).png, [9]);
      b.docs['manual/e-90-2'] = png(3);
      expect((await a.pagina('90-2', es: 'aa')).png, [2]);
      expect(a.tienePagina('90-2', es: 'bb'), isFalse);
      expect((await a.pagina('90-2', es: 'bb')).png, [3]);
      expect(a.tienePagina('90-2', es: 'aa'), isFalse);
      expect(a.tienePagina('90-2'), isTrue);
      expect(a.tienePagina('90-21', es: 'zz'), isTrue);
    });
  });

  test('en castellano se muestra, y en el idioma del manual se cita', () {
    final g = _guia(), p = g.pagina('90-2')!;
    expect(p.titulosAVer, ['CIRCUITO DEL CUENTAVUELTAS']);
    expect(p.titulos, ['TACHOMETER CIRCUIT']);
    expect(p.es, 'abc12345');
    expect(p.figuras.single.enCastellano, 'ECM Tablero');
    expect(g.pagina('90-10')!.es, '');
    expect(g.pagina('90-10')!.titulosAVer, ['LAST PAGE']);
    expect(g.buscar('pico').paginas.single.numero, '90-2');
    expect(g.buscar('tablero').figuras.single.numero, 'Z99999');
    expect(g.buscar('replace').paginas.single.numero, '90-2');
  });

  test(
    'los tipos y los sistemas los manda la base; sin ellos, los de antes',
    () {
      final g = _guia();
      expect(g.deModo(Modo.servicio).single.nombre, 'Servicios');
      expect(g.sistema('motor'), 'Motor');
      expect(g.buscar('zaranda').fichas.single.id, 'm-uno');
      final vieja = Guia.deJson(
        indice: jsonEncode({'terminos': <String, String>{}}),
        partes: [jsonEncode(_fichas)],
      );
      expect(vieja.deModo(Modo.diagnostico), isNotEmpty);
      expect(vieja.claseDe(vieja.ficha('s-uno')!).modo, Modo.consulta);
      expect(g.ficha('m-uno')!.lista, [
        ('La altura de prueba', 'v-uno'),
        ('El ancho', ''),
      ]);
    },
  );

  test('leer un documento entra una sola vez para muchos', () async {
    var entradas = 0;
    final s = Subida(
      cliente: MockClient((r) async {
        if (r.url.host.contains('identitytoolkit')) {
          entradas++;
          return http.Response('{"idToken":"t"}', 200);
        }
        return r.url.path.endsWith('analisis/si')
            ? http.Response('{"fields":{"json":{"stringValue":"[]"}}}', 200)
            : http.Response('{}', r.url.path.contains('manual') ? 403 : 404);
      }),
    );
    const c = Credencial(proyecto: 'p', apiKey: 'k', mail: 'm', clave: 'c');
    final r = await s.leerDocumento(credencial: c, ruta: 'analisis/si');
    expect(r.campos!['json'], {'stringValue': '[]'});
    expect(
      (await s.leerDocumento(credencial: c, ruta: 'manual/x')).falla,
      contains('reglas'),
    );
    expect(
      (await s.leerDocumento(credencial: c, ruta: 'analisis/no')).codigo,
      404,
    );
    expect(entradas, 1);
  });

  group('los códigos de la ECU', () {
    test('dos bytes por código, con su letra y sin el relleno', () {
      expect(codigosEn(const [0x00, 0x93, 0x21, 0x38, 0x00, 0x00]), [
        'P0093',
        'P2138',
      ]);
      expect(codigosEn(const [0x40, 0x35, 0x91, 0x0a, 0xC1, 0x00]), [
        'C0035',
        'B110A',
        'U0100',
      ]);
      expect(codigosEn(const [0x01]), isEmpty);
    });
    test('pregunta normalizado, y si no, a la manera de Toyota', () async {
      final e = EcuSimulada();
      await e.conectar();
      expect((await leerCodigos(e)).guardados, ['P0093']);
      final t = await leerCodigos(
        const _Muda({
          0x13: [0x53, 0x12, 0x71],
        }),
      );
      expect(t.guardados, ['P1271']);
      expect(t.sinComprobar, isTrue);
      expect((await leerCodigos(const _Muda({}))).callada, isTrue);
    });
  });

  testWidgets('se busca, se abre la ficha y de ahí su dibujo y su página', (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final b = _Base();
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawColor(const Color(0xFFFFFFFF), BlendMode.src);
      final im = await r.endRecording().toImage(60, 85);
      final d = await im.toByteData(format: ui.ImageByteFormat.png);
      b.docs['manual/p-90-2'] = b.docs['manual/e-90-2'] = {
        'png': {'bytesValue': base64Encode(Uint8List.sublistView(d!))},
      };
    });
    Future<void> espera() async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await t.pump(const Duration(milliseconds: 300));
      }
    }

    await t.pumpWidget(
      MaterialApp(
        home: PantallaGuia(
          almacen: () async => AlmacenDeGuia(carpeta: dir, leer: b.leer),
        ),
      ),
    );
    await espera();
    expect(find.text('¿Qué le pasa?'), findsOneWidget);
    expect(find.text('Servicio'), findsOneWidget);
    expect(find.text('Libreta'), findsNothing);
    await t.scrollUntilVisible(
      find.text('Motor'),
      200,
      scrollable: find.byType(Scrollable).last,
    );

    await t.enterText(find.byType(TextField), 'cuentavueltas');
    await espera();
    expect(find.text('Fichas · 1'), findsOneWidget);
    expect(find.text('Dibujos · 1'), findsOneWidget);
    await t.tap(find.textContaining('P9991 · '));
    await t.pumpAndSettle();
    expect(find.text('7 a 9 V'), findsOneWidget);
    expect(find.text('Presión del riel'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('Z99999'), 200);
    await t.tap(find.textContaining('Z99999'));
    await espera();
    expect(find.byType(Image), findsOneWidget);
    await t.tap(find.text('Página 90-2'));
    await espera();
    expect(find.byType(InteractiveViewer), findsWidgets);
    expect(find.byType(ActionChip), findsWidgets);
    expect(t.takeException(), isNull);
  });
}
