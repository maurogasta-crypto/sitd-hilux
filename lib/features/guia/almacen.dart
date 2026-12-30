import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'guia.dart';

/// Cómo se pide un documento a la base. Es `ServicioNube.leer`.
typedef Lector =
    Future<({Map<String, dynamic>? campos, String? falla, int? codigo})>
    Function(String ruta);

/// Ancho dividido alto de una página, leído del propio PNG (`sitd-66`).
///
/// No todas miden lo mismo: el manual es A4, los libros del motor y de la
/// caja son carta, y parte de los planos eléctricos va acostada. Si los bytes
/// no son un PNG, la de siempre: A4.
double formaDeHoja(Uint8List png) {
  if (png.length < 24 || png[0] != 0x89 || png[1] != 0x50) return 595 / 842;
  final d = ByteData.sublistView(png);
  final ancho = d.getUint32(16), alto = d.getUint32(20);
  return ancho == 0 || alto == 0 ? 595 / 842 : ancho / alto;
}

/// La copia de la guía en el teléfono (`sitd-62`).
///
/// Se baja una vez, entrando con la cuenta de Mauro, y queda guardada: donde
/// se rompe una camioneta no suele haber señal. Al abrir se mira si cambió
/// algo —un documento chico con la huella de cada parte— y se baja sólo eso.
///
/// Las páginas en imagen se bajan **de a una, al abrirlas**, y quedan. El que
/// quiera tener el libro entero lo pide, y son unos 80 MB.
///
/// Cada página está dos veces (`sitd-64`, Mauro: «una visualización traducida
/// al español con los términos y jergas de Uruguay o Argentina»): `e-05-73`, en
/// castellano de taller, que es la que se muestra, y `p-05-73`, la original.
class AlmacenDeGuia {
  final Directory carpeta;
  final Lector? leer;

  AlmacenDeGuia({required this.carpeta, this.leer});

  File _archivo(String n) => File(p.join(carpeta.path, n));

  String? _texto(String n) {
    final f = _archivo(n);
    try {
      return f.existsSync() ? f.readAsStringSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Escribe al lado y renombra: si se corta a la mitad, queda lo de antes.
  void _guardar(String n, List<int> bytes) {
    carpeta.createSync(recursive: true);
    final t = _archivo('$n.nuevo')..writeAsBytesSync(bytes, flush: true);
    t.renameSync(_archivo(n).path);
  }

  static List<({String id, String huella})> _partes(String? json, String cual) {
    if (json == null) return const [];
    try {
      final m = jsonDecode(json);
      final l = m is Map ? m[cual] : null;
      return [
        for (final x in (l is List ? l : const []))
          if (x is Map && x['id'] != null)
            (id: '${x['id']}', huella: '${x['h']}'),
      ];
    } on FormatException {
      return const [];
    }
  }

  /// Lo guardado, sin tocar la red. Se arma en otro hilo: son varios MB.
  Future<Guia> cargar() async {
    final iGuia = _texto('guia-indice.json'), iManual = _texto('indice.json');
    final partes = [
      for (final x in _partes(iGuia, 'partes')) ?_texto('${x.id}.json'),
    ];
    List<Uint8List> gz(String cual) => [
      for (final x in _partes(iManual, cual))
        if (_archivo('${x.id}.gz').existsSync())
          _archivo('${x.id}.gz').readAsBytesSync(),
    ];
    return compute(_armar, (
      // El de la guía manda: es el que se actualiza con las fichas.
      iGuia ?? iManual,
      partes,
      gz('textos'),
      gz('castellano'),
    ));
  }

  /// Baja lo que cambió. Devuelve si hay algo nuevo y qué falló.
  Future<({bool cambio, String? falla})> sincronizar() async {
    final l = leer;
    if (l == null) {
      return (cambio: false, falla: 'La nube no está configurada.');
    }
    var cambio = false;
    String? falla;
    for (final (coleccion, indice, cual) in const [
      ('analisis', 'guia-indice', ['partes']),
      ('manual', 'indice', ['textos', 'castellano']),
    ]) {
      final r = await l('$coleccion/$indice');
      final nuevo = _cadena(r.campos, 'json');
      if (nuevo == null) {
        falla ??= r.falla ?? 'La base no trae la guía.';
        continue;
      }
      final viejo = _texto('$indice.json');
      if (nuevo == viejo) continue;
      List<({String id, String huella})> todas(String? j) => [
        for (final c in cual) ..._partes(j, c),
      ];
      final antes = {for (final x in todas(viejo)) x.id: x.huella};
      final esTexto = coleccion == 'manual';
      var entero = true;
      for (final x in todas(nuevo)) {
        final n = '${x.id}.${esTexto ? 'gz' : 'json'}';
        if (antes[x.id] == x.huella && _archivo(n).existsSync()) continue;
        final d = await l('$coleccion/${x.id}');
        final b = esTexto
            ? _bytes(d.campos, 'gz')
            : switch (_cadena(d.campos, 'json')) {
                final t? => utf8.encode(t),
                null => null,
              };
        if (b == null) {
          falla ??= d.falla ?? 'Faltó una parte de la guía.';
          entero = false;
          continue;
        }
        _guardar(n, b);
        cambio = true;
      }
      // El índice va último: si faltó algo, la próxima se vuelve a mirar.
      if (entero) {
        _guardar('$indice.json', utf8.encode(nuevo));
        cambio = true;
      }
    }
    return (cambio: cambio, falla: falla);
  }

  /// [es] es la huella de la página en castellano; vacía, la original. Va en el
  /// nombre: si una traducción se corrige, se baja otra vez sólo ésa.
  File _deLaPagina(String numero, String es) =>
      _archivo(es.isEmpty ? 'p-$numero.png' : 'e-$numero-$es.png');

  bool tienePagina(String numero, {String es = ''}) =>
      _deLaPagina(numero, es).existsSync();

  /// La imagen de una página: la guardada, o la baja y la guarda.
  Future<({Uint8List? png, String? falla})> pagina(
    String numero, {
    String es = '',
  }) async {
    final f = _deLaPagina(numero, es);
    if (f.existsSync()) return (png: await f.readAsBytes(), falla: null);
    final r = await leer?.call('manual/${es.isEmpty ? 'p' : 'e'}-$numero');
    final b = _bytes(r?.campos, 'png');
    if (b == null) {
      return (png: null, falla: r?.falla ?? 'La nube no está configurada.');
    }
    if (es.isNotEmpty) _borrarViejas(numero);
    _guardar(p.basename(f.path), b);
    return (png: b, falla: null);
  }

  void _borrarViejas(String numero) {
    if (!carpeta.existsSync()) return;
    for (final f in carpeta.listSync().whereType<File>()) {
      if (p.basename(f.path).startsWith('e-$numero-')) f.deleteSync();
    }
  }

  /// Todas las páginas, para usarlas sin señal. Se puede cortar y seguir.
  Future<({int bajadas, String? falla})> bajarTodas(
    Iterable<Pagina> paginas, {
    required bool Function(int hechas, int total) sigue,
  }) async {
    final faltan = [
      for (final x in paginas)
        if (!tienePagina(x.numero, es: x.es)) x,
    ];
    var n = 0;
    while (n < faltan.length) {
      if (!sigue(n, faltan.length)) return (bajadas: n, falla: null);
      final tanda = faltan.skip(n).take(6);
      final r = await Future.wait([
        for (final x in tanda) pagina(x.numero, es: x.es),
      ]);
      final mala = r.where((x) => x.png == null).firstOrNull;
      n += r.where((x) => x.png != null).length;
      if (mala != null) return (bajadas: n, falla: mala.falla);
    }
    sigue(n, faltan.length);
    return (bajadas: n, falla: null);
  }

  static String? _cadena(Map<String, dynamic>? campos, String cual) {
    final v = campos?[cual];
    return v is Map ? v['stringValue'] as String? : null;
  }

  static Uint8List? _bytes(Map<String, dynamic>? campos, String cual) {
    final v = campos?[cual];
    final b = v is Map ? v['bytesValue'] : null;
    return b is String ? base64Decode(b) : null;
  }
}

Guia _armar((String?, List<String>, List<Uint8List>, List<Uint8List>) x) {
  String abrir(Uint8List b) => utf8.decode(gzip.decode(b));
  return Guia.deJson(
    indice: x.$1,
    partes: x.$2,
    textos: [for (final b in x.$3) abrir(b)],
    castellano: [for (final b in x.$4) abrir(b)],
  )..preparar();
}
