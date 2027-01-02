import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sitd_hilux/core/aparato.dart';
import 'package:sitd_hilux/core/db/base.dart';
import 'package:sitd_hilux/features/odometro/muestra.dart';
import 'package:sitd_hilux/features/odometro/registro.dart';
import 'package:sitd_hilux/features/odometro/servicio.dart';
import 'package:sitd_hilux/features/respaldo/importar.dart';

// sitd-69: el viaje a medio camino de otro teléfono no es de éste.
void main() {
  const dia = 86400000;
  late Directory dir;
  late Base viva;
  late RegistroDeViajes registro;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('ajeno');
    viva = Base.abrir('${dir.path}/viva.db');
    viva.escribirAjuste(claveDelTelefono, 'Redmi');
    registro = RegistroDeViajes(viva);
  });
  tearDown(() {
    registro.cerrarRecursos();
    viva.cerrar();
    dir.deleteSync(recursive: true);
  });

  void puntos(RegistroDeViajes r, int viaje, int desde, int n) {
    for (var i = 0; i < n; i++) {
      r.guardarPunto(
        viaje,
        Muestra(
          t: desde + i * 1000,
          lat: 0,
          lon: i * 1e-4,
          velocidad: 11,
          precision: 3,
        ),
      );
    }
  }

  String respaldo(String nombre, int n, {int? fin, String tel = 'Note 9'}) {
    final ruta = '${dir.path}/$nombre.db';
    final b = Base.abrir(ruta);
    final r = RegistroDeViajes(b);
    final v = r.abrir(inicio: 1000, telefono: tel);
    puntos(r, v, 1000, n);
    if (fin != null) r.cerrar(v, fin: fin);
    r.cerrarRecursos();
    b.cerrar();
    return ruta;
  }

  Sumado sumar(String ruta) =>
      sumarRespaldo(viva: viva, ruta: ruta, carpetaDeTrabajo: dir.path);

  test('entra cerrado en su último punto y no se retoma', () {
    expect(sumar(respaldo('a', 10)).viajes, 1);
    expect(registro.ultimos().single.fin, 10000);
    expect(registro.abierto, isNull);
  });

  test('cuando llega entero reemplaza al pedazo, y una sola vez', () {
    sumar(respaldo('a', 10));
    final entero = respaldo('b', 30, fin: 31000);
    expect(sumar(entero).viajes, 1);
    final v = registro.ultimos().single;
    expect((v.fin, registro.puntosDe(v.id).length), (31000, 30));
    expect(sumar(entero).nadaNuevo, isTrue);
    expect(sumar(respaldo('c', 10)).nadaNuevo, isTrue);
  });

  test('lo que midió este teléfono no lo pisa nadie', () {
    final v = registro.abrir(inicio: 1000, telefono: 'Redmi');
    puntos(registro, v, 1000, 5);
    expect(sumar(respaldo('a', 30, tel: 'Redmi')).viajesRepetidos, 1);
    expect(registro.abierto!.id, v);
    expect(registro.puntosDe(v).length, 5);
  });

  test('el que ya había entrado abierto se cierra; el propio se retoma', () {
    final ajeno = registro.abrir(inicio: 1000, telefono: 'Note 9');
    puntos(registro, ajeno, 1000, 10);
    final tocado = registro.abrir(inicio: 500, telefono: 'Note 9');
    registro.cerrar(tocado, fin: 90 * dia);
    final propio = registro.abrir(inicio: 200, telefono: 'Redmi');
    expect(registro.cerrarAjenos(), unorderedEquals([ajeno, tocado]));
    expect(registro.porId(ajeno)!.fin, 10000);
    expect(registro.porId(tocado)!.fin, 500);
    expect(registro.abierto!.id, propio);
    expect(registro.cerrarAjenos(), isEmpty);
  });

  test('en pausa no hay velocidad, y una vieja no cuenta', () {
    const m = Muestra(t: 1000, lat: 0, lon: 0, velocidad: 29, precision: 3);
    const e = EstadoViaje(viaje: 1, ultima: m);
    expect(e.velocidadKmh, isNull);
    final anda = e.copiar(midiendo: true);
    expect(anda.velocidadFresca(5000), closeTo(104.4, .01));
    expect(anda.velocidadFresca(60000), isNull);
  });
}
