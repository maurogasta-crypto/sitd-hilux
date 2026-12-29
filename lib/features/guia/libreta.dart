/// La libreta: lo que se le hizo a la camioneta y cuándo toca de nuevo
/// (`sitd-64`).
///
/// Mauro: «quiero que sea un asistente de diagnóstico y una guía de
/// intervención». La guía dice qué hacer; esto recuerda qué se hizo. El próximo
/// servicio **no se guarda, se calcula**: la última vez más cada cuánto.
library;

import 'dart:convert';

import '../../core/db/base.dart';
import '../combustible/registro_cargas.dart';
import '../odometro/factor.dart';
import '../odometro/registro.dart';
import 'guia.dart';

/// Cómo salió un punto de la lista.
enum Salio { sinMirar, bien, mal }

/// Un renglón de la lista de una intervención.
class Punto {
  final String que;

  /// La ficha que explica cómo se mira; vacío si no hay.
  final String ficha;
  final Salio salio;
  final String nota;
  const Punto(
    this.que, {
    this.ficha = '',
    this.salio = Salio.sinMirar,
    this.nota = '',
  });

  Punto con({Salio? salio, String? nota}) => Punto(
    que,
    ficha: ficha,
    salio: salio ?? this.salio,
    nota: nota ?? this.nota,
  );

  Map<String, Object?> aMapa() => {
    'q': que,
    if (ficha.isNotEmpty) 'id': ficha,
    if (salio != Salio.sinMirar) 'e': salio.name,
    if (nota.isNotEmpty) 'n': nota,
  };

  static Punto? deMapa(Object? m) => m is! Map || m['q'] == null
      ? null
      : Punto(
          '${m['q']}',
          ficha: '${m['id'] ?? ''}',
          salio:
              Salio.values.where((s) => s.name == m['e']).firstOrNull ??
              Salio.sinMirar,
          nota: '${m['n'] ?? ''}',
        );
}

/// Un servicio, un arreglo, una modificación o una medida anotada.
class Intervencion {
  final int id;
  final String ficha;
  final String titulo;
  final String tipo;
  final String sistema;

  /// Cuándo se empezó, en milisegundos.
  final int t;

  /// Cuándo se terminó; `null` mientras está abierta.
  final int? hecho;

  /// Lo que marcaba el tablero.
  final double? odo;
  final String nota;
  final List<Punto> puntos;
  final String resultado;

  const Intervencion({
    required this.id,
    required this.ficha,
    required this.titulo,
    required this.tipo,
    required this.t,
    this.sistema = '',
    this.hecho,
    this.odo,
    this.nota = '',
    this.puntos = const [],
    this.resultado = '',
  });

  bool get abierta => hecho == null;
  int get mirados => puntos.where((p) => p.salio != Salio.sinMirar).length;

  Map<String, Object?> aMapa() => {
    'ficha': ficha,
    'titulo': titulo,
    'tipo': tipo,
    't': t,
    'hecho': hecho,
    'odoTablero': odo,
    if (nota.isNotEmpty) 'nota': nota,
    if (puntos.isNotEmpty) 'puntos': [for (final p in puntos) p.aMapa()],
    if (resultado.isNotEmpty) 'resultado': resultado,
  };
}

/// Lo último que se sabe de los kilómetros del tablero, y con qué factor se
/// pasan los reales a los del tablero.
typedef Tablero = ({double? odo, double k});

class Libreta {
  final Base base;
  Libreta(this.base);

  static const _claveDuro = 'uso_duro';

  /// Tierra, carga, barro: los servicios vienen más seguido. Prendido de
  /// entrada: es una camioneta de trabajo.
  bool get usoDuro => base.leerAjuste(_claveDuro) != 'no';
  set usoDuro(bool si) => base.escribirAjuste(_claveDuro, si ? 'si' : 'no');

  static Intervencion _de(Map<String, Object?> f) {
    Object? puntos;
    try {
      puntos = jsonDecode('${f['puntos']}');
    } on FormatException {
      puntos = null;
    }
    return Intervencion(
      id: f['id']! as int,
      ficha: '${f['ficha']}',
      titulo: '${f['titulo']}',
      tipo: '${f['tipo']}',
      sistema: '${f['sistema']}',
      t: f['t']! as int,
      hecho: f['hecho'] as int?,
      odo: (f['odo'] as num?)?.toDouble(),
      nota: '${f['nota']}',
      puntos: [
        for (final p in (puntos is List ? puntos : const [])) ?Punto.deMapa(p),
      ],
      resultado: '${f['resultado']}',
    );
  }

  List<Intervencion> _leer(String donde, [List<Object?> con = const []]) => [
    for (final f in base.db.select(
      'SELECT * FROM intervenciones $donde ORDER BY COALESCE(hecho, t) DESC, '
      'id DESC',
      con,
    ))
      _de(f),
  ];

  List<Intervencion> todas() => _leer('');
  List<Intervencion> abiertas() => _leer('WHERE hecho IS NULL');
  List<Intervencion> deFicha(String id) => _leer('WHERE ficha = ?', [id]);
  Intervencion? porId(int id) => _leer('WHERE id = ?', [id]).firstOrNull;
  Intervencion? abiertaDe(String ficha) =>
      _leer('WHERE ficha = ? AND hecho IS NULL', [ficha]).firstOrNull;

  /// La última vez que se terminó. Una nota suelta no es haberlo hecho.
  Intervencion? ultimaDe(String ficha) => _leer(
    "WHERE ficha = ? AND hecho IS NOT NULL AND tipo <> 'nota'",
    [ficha],
  ).firstOrNull;

  /// Dos en el mismo milisegundo se confundirían al sumar un respaldo.
  int _instante(int t) {
    var x = t;
    while (base.db.select('SELECT 1 FROM intervenciones WHERE t = ?', [
      x,
    ]).isNotEmpty) {
      x++;
    }
    return x;
  }

  int _nueva(
    Ficha f, {
    int? hecho,
    double? odo,
    String nota = '',
    String? tipo,
    List<Punto> puntos = const [],
  }) {
    base.db.execute(
      'INSERT INTO intervenciones '
      '(ficha, titulo, tipo, sistema, t, hecho, odo, nota, puntos) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        f.id,
        f.codigo.isEmpty ? f.titulo : '${f.codigo} · ${f.titulo}',
        tipo ?? f.tipo,
        f.sistema,
        _instante(DateTime.now().millisecondsSinceEpoch),
        hecho,
        odo,
        nota,
        jsonEncode([for (final p in puntos) p.aMapa()]),
      ],
    );
    return base.db.lastInsertRowId;
  }

  /// Abre una intervención con la lista de la ficha. Si ya hay una abierta,
  /// es ésa: no se empieza dos veces lo mismo.
  int empezar(Ficha f) =>
      abiertaDe(f.id)?.id ??
      _nueva(f, puntos: [for (final (q, id) in f.lista) Punto(q, ficha: id)]);

  /// Algo que ya estaba hecho antes de tener la libreta.
  int yaEstaba(Ficha f, {required int hecho, double? odo, String nota = ''}) =>
      _nueva(f, hecho: hecho, odo: odo, nota: nota);

  /// Una medida o una observación sobre una ficha.
  int anotar(Ficha f, String nota, {double? odo}) => _nueva(
    f,
    hecho: DateTime.now().millisecondsSinceEpoch,
    odo: odo,
    nota: nota,
    tipo: 'nota',
  );

  void guardarPuntos(int id, List<Punto> puntos) =>
      base.db.execute('UPDATE intervenciones SET puntos = ? WHERE id = ?', [
        jsonEncode([for (final p in puntos) p.aMapa()]),
        id,
      ]);

  void guardarNota(int id, String nota) => base.db.execute(
    'UPDATE intervenciones SET nota = ? WHERE id = ?',
    [nota, id],
  );

  void terminar(int id, {double? odo, String resultado = '', int? hecho}) =>
      base.db.execute(
        'UPDATE intervenciones SET hecho = ?, odo = ?, resultado = ? '
        'WHERE id = ?',
        [hecho ?? DateTime.now().millisecondsSinceEpoch, odo, resultado, id],
      );

  void reabrir(int id) => base.db.execute(
    'UPDATE intervenciones SET hecho = NULL WHERE id = ?',
    [id],
  );

  void borrar(int id) =>
      base.db.execute('DELETE FROM intervenciones WHERE id = ?', [id]);

  /// Lo que marca hoy el tablero: la última lectura escrita (una carga, un
  /// viaje o esta libreta) más lo que el GPS midió desde entonces.
  Tablero tablero() {
    final viajes = RegistroDeViajes(base);
    final k = factorRobusto(viajes.paresDeCalibracion())?.k ?? 1.0;
    final l = [
      ...viajes.lecturasDeTableroDesde(0),
      for (final c in RegistroDeCargas(base).todas())
        (t: c.t, odo: c.odoTablero),
      for (final i in todas())
        if (i.odo != null && i.hecho != null) (t: i.hecho!, odo: i.odo!),
    ];
    if (l.isEmpty) return (odo: null, k: k);
    final u = l.reduce(
      (a, b) => b.t > a.t || (b.t == a.t && b.odo > a.odo) ? b : a,
    );
    return (odo: u.odo + viajes.metrosDesde(u.t) / 1000 / k, k: k);
  }

  Proximo? proximo(Ficha f, Tablero tab, {DateTime? ahora}) {
    final c = f.cada?.con(usoDuro: usoDuro);
    if (c == null) return null;
    return calcularProximo(
      c,
      ultima: ultimaDe(f.id),
      tablero: tab,
      ahora: ahora ?? DateTime.now(),
    );
  }
}

enum Toca { sinFecha, vencido, pronto, bien }

/// Cuándo toca de nuevo un servicio.
class Proximo {
  final Toca toca;

  /// Lo que tiene que marcar el tablero, y cuánto falta (negativo: se pasó).
  final double? odo;
  final double? faltanKm;
  final DateTime? fecha;
  const Proximo(this.toca, {this.odo, this.faltanKm, this.fecha});
}

/// Lo que se cumpla primero: los kilómetros o los meses. [c] viene en
/// kilómetros reales y el tablero marca otros: por eso se dividen por `k`.
Proximo calcularProximo(
  Cada c, {
  required Intervencion? ultima,
  required Tablero tablero,
  required DateTime ahora,
}) {
  final hecho = ultima?.hecho;
  if (hecho == null) return const Proximo(Toca.sinFecha);
  final cuando = DateTime.fromMillisecondsSinceEpoch(hecho);
  final fecha = c.meses == null
      ? null
      : DateTime(cuando.year, cuando.month + c.meses!, cuando.day);
  final cadaTablero = c.km == null ? null : c.km! / tablero.k;
  final odo = cadaTablero == null || ultima!.odo == null
      ? null
      : ultima.odo! + cadaTablero;
  final faltan = odo == null || tablero.odo == null ? null : odo - tablero.odo!;
  // Sin kilómetros ni meses con qué comparar no se dice «está bien».
  if (fecha == null && faltan == null) return Proximo(Toca.sinFecha, odo: odo);
  final dias = fecha?.difference(ahora).inDays;
  final vencido =
      (faltan != null && faltan <= 0) ||
      (fecha != null && !fecha.isAfter(ahora));
  final pronto =
      (faltan != null && faltan <= cadaTablero! * .1) ||
      (dias != null && dias <= 30);
  return Proximo(
    vencido ? Toca.vencido : (pronto ? Toca.pronto : Toca.bien),
    odo: odo,
    faltanKm: faltan,
    fecha: fecha,
  );
}
