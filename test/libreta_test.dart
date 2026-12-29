import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/core/db/base.dart';
import 'package:sitd_hilux/features/guia/almacen.dart';
import 'package:sitd_hilux/features/guia/guia.dart';
import 'package:sitd_hilux/features/guia/libreta.dart';
import 'package:sitd_hilux/features/odometro/registro.dart';
import 'package:sitd_hilux/features/respaldo/importar.dart';
import 'package:sitd_hilux/ui/pantalla_guia.dart';

/// La libreta (`sitd-64`). Las fichas de acá son inventadas.
const _aceite = Ficha(
  id: 's-uno',
  tipo: 'servicio',
  titulo: 'Cambiar el aceite inventado',
  cada: Cada(km: 10000, meses: 12, duro: Cada(km: 5000, meses: 6)),
  pasos: ['Vaciar', 'Llenar'],
  comprobar: ['Que no pierda'],
);

int _ms(int a, int m, int d) => DateTime(a, m, d).millisecondsSinceEpoch;

void main() {
  late Base base;
  late Libreta l;
  setUp(() {
    base = Base.abrir(':memory:');
    l = Libreta(base);
  });
  tearDown(() => base.cerrar());

  group('cuándo toca', () {
    Proximo p({
      int? hecho,
      double? odo,
      double? hoy,
      double k = 1,
      Cada c = const Cada(km: 10000, meses: 12),
    }) => calcularProximo(
      c,
      ultima: hecho == null
          ? null
          : Intervencion(
              id: 1,
              ficha: 'x',
              titulo: 'x',
              tipo: 'servicio',
              t: hecho,
              hecho: hecho,
              odo: odo,
            ),
      tablero: (odo: hoy, k: k),
      ahora: DateTime(2026, 6, 1),
    );

    test('sin la última vez no inventa', () {
      expect(p(hoy: 100000).toca, Toca.sinFecha);
      final sinTablero = p(
        hecho: _ms(2026, 5, 1),
        c: const Cada(km: 10000),
        hoy: 100000,
      );
      expect(sinTablero.toca, Toca.sinFecha);
    });

    test('lo que se cumpla primero: los kilómetros o los meses', () {
      final mayo = _ms(2026, 5, 1);
      expect(p(hecho: mayo, odo: 90000, hoy: 95000).toca, Toca.bien);
      expect(p(hecho: mayo, odo: 90000, hoy: 99500).toca, Toca.pronto);
      expect(p(hecho: mayo, odo: 90000, hoy: 100000).toca, Toca.vencido);
      expect(
        p(hecho: _ms(2025, 5, 20), odo: 90000, hoy: 91000).toca,
        Toca.vencido,
      );
      expect(
        p(hecho: _ms(2025, 6, 20), odo: 90000, hoy: 91000).toca,
        Toca.pronto,
      );
    });

    test('el tablero marca menos de lo que anda: se avisa antes', () {
      final x = p(hecho: _ms(2026, 5, 1), odo: 90000, hoy: 90000, k: 1.05);
      expect(x.odo, closeTo(99523.8, .1));
    });
  });

  test('empezar dos veces es la misma, y lo tildado queda', () {
    final id = l.empezar(_aceite);
    expect(l.empezar(_aceite), id);
    var i = l.porId(id)!;
    expect(i.puntos.map((p) => p.que), ['Vaciar', 'Llenar', 'Que no pierda']);
    l.guardarPuntos(id, [
      i.puntos[0].con(salio: Salio.bien),
      i.puntos[1].con(salio: Salio.mal, nota: 'Faltó'),
      i.puntos[2],
    ]);
    i = l.porId(id)!;
    expect(i.mirados, 2);
    expect(i.puntos[1].nota, 'Faltó');
    expect(l.ultimaDe('s-uno'), isNull);
    l.terminar(id, odo: 100000, resultado: 'Bien', hecho: _ms(2026, 5, 1));
    expect(l.abiertas(), isEmpty);
    expect(l.ultimaDe('s-uno')!.odo, 100000);
    expect(l.empezar(_aceite), isNot(id));
  });

  test('una nota no cuenta como haberlo hecho', () {
    l.anotar(_aceite, 'Está negro');
    expect(l.deFicha('s-uno').single.nota, 'Está negro');
    expect(l.ultimaDe('s-uno'), isNull);
  });

  test('uso duro de entrada: viene a la mitad, y se puede apagar', () {
    l.yaEstaba(_aceite, hecho: _ms(2026, 5, 1), odo: 90000);
    const Tablero tab = (odo: 94000, k: 1);
    final hoy = DateTime(2026, 6, 1);
    expect(l.proximo(_aceite, tab, ahora: hoy)!.odo, 95000);
    l.usoDuro = false;
    expect(Libreta(base).usoDuro, isFalse);
    expect(l.proximo(_aceite, tab, ahora: hoy)!.odo, 100000);
  });

  test('el tablero de hoy sale de la última lectura que haya', () {
    expect(l.tablero().odo, isNull);
    l.yaEstaba(_aceite, hecho: _ms(2026, 5, 1), odo: 90000);
    expect(l.tablero().odo, 90000);
    RegistroDeViajes(base).abrir(inicio: _ms(2026, 5, 9), odoTablero: 91000);
    expect(l.tablero().odo, closeTo(91000, 1));
  });

  test('sumar un respaldo trae la libreta una sola vez', () {
    final dir = Directory.systemTemp.createTempSync('libreta');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ruta = '${dir.path}/otra.sqlite';
    final otra = Base.abrir(ruta);
    Libreta(otra).yaEstaba(_aceite, hecho: _ms(2026, 5, 1), odo: 90000);
    otra.cerrar();
    sumarRespaldo(viva: base, ruta: ruta, carpetaDeTrabajo: dir.path);
    sumarRespaldo(viva: base, ruta: ruta, carpetaDeTrabajo: dir.path);
    expect(l.todas().single.odo, 90000);
  });

  testWidgets('empezar, tildar, terminar: y sabe cuándo toca', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('libreta');
    addTearDown(() => dir.deleteSync(recursive: true));
    final indice = jsonEncode({
      'clases': [
        ['servicio', 'Servicios', 'servicio', 'servicio'],
      ],
      'partes': [
        {'id': 'guia-x', 'h': '1'},
      ],
    });
    final ficha = jsonEncode([
      {
        'id': 's-uno',
        'tipo': 'servicio',
        'titulo': 'Cambiar el aceite inventado',
        'cada': {'km': 10000, 'meses': 12},
        'avisos': ['Está caliente.'],
        'lleva': ['3 litros de nada'],
        'pasos': ['Vaciar', 'Llenar'],
        'nuestra': true,
      },
    ]);
    Future<({Map<String, dynamic>? campos, String? falla, int? codigo})> leer(
      String ruta,
    ) async => (
      campos: {
        'json': {'stringValue': ruta == 'analisis/guia-x' ? ficha : indice},
      },
      falla: null,
      codigo: 200,
    );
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
          almacen: () async => AlmacenDeGuia(carpeta: dir, leer: leer),
          libreta: l,
        ),
      ),
    );
    await espera();
    await t.tap(find.text('Servicio'));
    await t.pumpAndSettle();
    expect(find.text('No sé cuándo se hizo'), findsOneWidget);
    await t.tap(find.text('Cambiar el aceite inventado'));
    await t.pumpAndSettle();
    expect(find.text('Antes de empezar'), findsOneWidget);
    expect(find.text('Está caliente.'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('No está en el manual: es criterio nuestro.'),
      200,
    );
    await t.scrollUntilVisible(find.text('Empezar'), -200);
    await t.tap(find.text('Empezar'));
    await t.pumpAndSettle();
    expect(find.text('0 de 2'), findsOneWidget);
    await t.tap(find.byTooltip('Está bien').first);
    await t.pumpAndSettle();
    expect(find.text('1 de 2'), findsOneWidget);
    await t.tap(find.text('Terminar'));
    await t.pumpAndSettle();
    expect(find.textContaining('Quedan 1 sin mirar'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '187.400');
    await t.tap(find.text('Guardar'));
    await t.pumpAndSettle();
    expect(l.ultimaDe('s-uno')!.odo, 187400);
    expect(find.textContaining('Está bien: faltan 10.000 km'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('El tablero anda por los 187.400 km.'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('Libreta'));
    await t.pumpAndSettle();
    expect(find.text('Cambiar el aceite inventado'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
