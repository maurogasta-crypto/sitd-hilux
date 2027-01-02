import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/core/bitacora.dart';
import 'package:sitd_hilux/core/db/base.dart';
import 'package:sitd_hilux/features/audio/compuerta.dart';
import 'package:sitd_hilux/features/audio/registro_audio.dart';
import 'package:sitd_hilux/features/audio/servicio_audio.dart';
import 'package:sitd_hilux/features/odometro/registro.dart';

// sitd-68: el micrófono abierto sólo cuando sirve, y nada sale por Google.
void main() {
  late Base base;
  late int viaje, t;
  late double? kmh;
  late bool musica, llamada, deja, falla;
  late List<StreamController<List<int>>> abiertos;
  late List<String> pedidos;
  late ServicioAudio s;

  setUp(() {
    base = Base.abrir(':memory:');
    viaje = RegistroDeViajes(base).abrir(inicio: 1);
    t = 0;
    kmh = 0;
    musica = llamada = falla = false;
    deja = true;
    abiertos = [];
    pedidos = [];
    s = ServicioAudio(
      registro: RegistroDeAudio(base),
      abrir: () {
        if (falla) throw StateError('tomado por otra app');
        final c = StreamController<List<int>>();
        abiertos.add(c);
        return c.stream;
      },
      ocupado: () async => (musica: musica, llamada: llamada),
      velocidadKmh: () => kmh,
      sostener: () async => pedidos.add('sostener'),
      sostenido: () async => deja,
      soltar: () async => pedidos.add('soltar'),
      reloj: () => t,
    );
  });
  tearDown(() async {
    await s.detener();
    base.cerrar();
  });

  Future<void> pasan(int segundos) async {
    t += segundos * 1000;
    await s.revisar();
    await pumpEventQueue();
  }

  Future<void> arrancar() async {
    s.arrancar(viaje);
    await pumpEventQueue();
  }

  test('parado no se abre, aunque el viaje quede abierto un día', () async {
    await arrancar();
    for (var h = 0; h < 24; h++) {
      await pasan(3600);
    }
    expect(abiertos, isEmpty);
    expect(s.resumen, contains('espera a que andes'));
  });

  test('se abre andando, aguanta un semáforo y se cierra al parar', () async {
    await arrancar();
    kmh = 60;
    await pasan(5);
    expect(s.escuchando, isTrue);
    kmh = 0;
    await pasan(50);
    expect(s.escuchando, isTrue);
    await pasan(10);
    expect(s.escuchando, isFalse);
    expect(abiertos.single.hasListener, isFalse);
    kmh = 60;
    await pasan(5);
    expect(abiertos, hasLength(2));
  });

  test('una llamada lo cierra en el acto y vuelve después', () async {
    kmh = 60;
    await arrancar();
    expect(s.escuchando, isTrue);
    llamada = true;
    await pasan(1);
    expect(s.escuchando, isFalse);
    expect(abiertos.single.hasListener, isFalse);
    llamada = false;
    await pasan(5);
    expect(s.escuchando, isTrue);
  });

  test('con música se cierra al minuto', () async {
    kmh = 60;
    await arrancar();
    musica = true;
    await pasan(30);
    expect(s.escuchando, isTrue);
    await pasan(30);
    expect(s.escuchando, isFalse);
    expect(s.resumen, contains('audio sonando'));
  });

  test('pide seguir atrás al empezar y lo suelta al terminar', () async {
    await arrancar();
    expect(pedidos, ['sostener']);
    await s.detener();
    await s.detener();
    expect(pedidos, ['sostener', 'soltar']);
    kmh = 60;
    await pasan(5);
    expect(abiertos, isEmpty);
  });

  test('si falla no insiste para siempre', () async {
    falla = true;
    kmh = 60;
    await arrancar();
    for (var i = 0; i < 10; i++) {
      await pasan(5);
    }
    expect(s.escuchando, isFalse);
    expect(pedidos.last, 'soltar');
  });

  test('deja dicho por qué no guardó', () async {
    final dichos = <String>[];
    final antes = bitacora.alDisco;
    bitacora.alDisco = (a) => dichos.add(a.texto);
    addTearDown(() => bitacora.alDisco = antes);
    deja = false;
    kmh = 60;
    await arrancar();
    for (var i = 0; i < 11; i++) {
      abiertos.single.add(List.filled(8000, 0));
      await pumpEventQueue();
    }
    await s.detener();
    expect(dichos.join('\n'), contains('oye sólo a la vista'));
    expect(
      dichos.last,
      allOf(contains('0 ventanas'), contains(MotivoAudio.silencio.texto)),
    );
  });

  test('Android: ni copia en Google ni pase a otro teléfono', () {
    final m = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(m, contains('android:allowBackup="false"'));
    final x = File('android/app/src/main/res/xml/respaldo.xml')
        .readAsStringSync();
    for (final d in ['root', 'file', 'database', 'sharedpref', 'external']) {
      expect('<exclude domain="$d" path="." />'.allMatches(x), hasLength(2));
    }
    expect(x, isNot(contains('<include')));
  });

  test('Android: el servicio no lo puede llamar otra aplicación', () {
    final m = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final oido = RegExp(r'<service\s[^>]*\.Oido"[^>]*/>')
        .firstMatch(m)!
        .group(0)!;
    expect(oido, contains('android:exported="false"'));
    expect(oido, contains('android:stopWithTask="true"'));
    expect(oido, contains('foregroundServiceType="microphone"'));
    final k = File('android/app/src/main/kotlin/uy/gasta/sitd_hilux/Oido.kt')
        .readAsStringSync();
    expect(k, isNot(contains('.startForegroundService(')));
  });
}
