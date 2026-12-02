import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/core/actualizar.dart';
import 'package:sitd_hilux/core/version.dart';
import 'package:sitd_hilux/ui/aviso_version.dart';

void main() {
  test('el sello sale del título del release', () {
    expect(numeroDeSello('sitd-57'), 57);
    expect(numeroDeSello('sitd-58 · corrida 101'), 58);
    expect(numeroDeSello('otra cosa'), isNull);
  });

  test('sólo se ofrece lo MÁS nuevo', () {
    expect(hayVersionNueva('sitd-57', 'sitd-58 · corrida 101'), isTrue);
    expect(hayVersionNueva('sitd-58', 'sitd-58 · corrida 101'), isFalse);
    expect(hayVersionNueva('sitd-60', 'sitd-58 · corrida 101'), isFalse);
    expect(hayVersionNueva('sitd-57', null), isFalse);
  });

  test('el workflow sigue titulando «\$SELLO · corrida N»', () {
    final w = File('.github/workflows/apk.yml').readAsStringSync();
    expect(w.contains(r'--title "$SELLO · corrida $CORRIDA"'), isTrue);
  });

  testWidgets('con una versión más nueva publicada aparece «Actualizar»', (
    t,
  ) async {
    final siguiente = 'sitd-${numeroDeSello(selloApp)! + 1} · corrida 9';
    await t.pumpWidget(
      MaterialApp(
        home: AvisoDeVersion(
          mirar: () async => siguiente,
          child: const Text('pantalla'),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Actualizar'), findsOneWidget);
    expect(find.text('pantalla'), findsOneWidget);
  });

  testWidgets('con la misma versión no aparece nada', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: AvisoDeVersion(
          mirar: () async => '$selloApp · corrida 9',
          child: const Text('pantalla'),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Actualizar'), findsNothing);
  });
}
