/// La guía de la camioneta: fichas, páginas y figuras del manual (`sitd-62`).
///
/// Mauro: «sistematizar la totalidad del manual… para tener una guía de
/// diagnóstico completa para mi camioneta».
///
/// **Acá no hay una sola línea del manual**: este repositorio es público y el
/// manual tiene dueño. Esto sabe la FORMA de los datos y cómo buscarlos; el
/// contenido baja de la base privada (`almacen.dart`).
///
/// Las relaciones no se guardan, se calculan: una ficha cita páginas, y sus
/// figuras son las que esas páginas traen.
library;

import 'dart:convert';

String _s(Object? x) => x == null ? '' : '$x';
List<String> _lista(Object? x) => [
  for (final v in (x is List ? x : const [])) _s(v),
];

/// Para qué se abre la guía (`sitd-64`, Mauro: «un asistente de diagnóstico y
/// una guía de intervención»). Las tres primeras son puertas de la portada; lo
/// demás se consulta.
enum Modo {
  diagnostico,
  servicio,
  cambio,
  consulta;

  static Modo de(String s) =>
      values.where((m) => m.name == s).firstOrNull ?? consulta;
}

/// Un tipo de ficha. **Viene de la base** (`clases` del índice): uno nuevo no
/// pide una app nueva.
class Clase {
  final String id;
  final String nombre;
  final String icono;
  final Modo modo;
  const Clase(this.id, this.nombre, this.icono, this.modo);
}

/// Los de antes de que la base los trajera, para una copia guardada vieja.
const _clasesDeAntes = [
  Clase('sintoma', 'Síntomas', 'sintoma', Modo.diagnostico),
  Clase('codigo', 'Códigos de falla', 'codigo', Modo.diagnostico),
  Clase('paso', 'Paso a paso', 'paso', Modo.consulta),
  Clase('valor', 'Valores normales', 'valor', Modo.consulta),
  Clase('dato', 'Datos que da la ECU', 'dato', Modo.consulta),
  Clase('terminal', 'Patas de la ECU', 'terminal', Modo.consulta),
  Clase('prueba', 'Pruebas que mueven algo', 'prueba', Modo.consulta),
];

/// Cada cuánto se hace un servicio. Los kilómetros son REALES.
class Cada {
  final double? km;
  final int? meses;

  /// Lo mismo con uso duro (tierra, carga, barro); `null` si no cambia.
  final Cada? duro;
  const Cada({this.km, this.meses, this.duro});

  static Cada? deMapa(Object? m) {
    if (m is! Map) return null;
    final km = m['km'], meses = m['meses'];
    if (km is! num && meses is! num) return null;
    return Cada(
      km: km is num ? km.toDouble() : null,
      meses: meses is num ? meses.toInt() : null,
      duro: deMapa(m['duro']),
    );
  }

  Cada con({required bool usoDuro}) => usoDuro ? duro ?? this : this;
}

/// Algo de la camioneta explicado por nosotros, con la página que lo respalda.
class Ficha {
  final String id;
  final String tipo;
  final String sistema;
  final String titulo;
  final String codigo;
  final String original;
  final String patas;
  final String color;
  final List<String> texto;
  final List<(String, String)> filas;
  final List<String> causas;
  final List<String> pasos;
  final List<String> ver;
  final List<String> paginas;

  /// Lo que hay que saber ANTES de empezar.
  final List<String> avisos;
  final Cada? cada;

  /// Repuestos y líquidos, con su cantidad.
  final List<String> lleva;
  final List<String> herramientas;

  /// Qué medir, en orden, y la ficha que lo explica (o vacío).
  final List<(String, String)> medir;
  final List<String> comprobar;

  /// Qué otros sistemas se mueven: (sistema, qué le pasa).
  final List<(String, String)> toca;

  /// Cómo se vuelve atrás.
  final List<String> vuelta;

  /// De una modificación: «Hecho», «En marcha», «Idea».
  final String estado;

  /// Criterio nuestro: no todo lo que dice está en el manual.
  final bool nuestra;

  /// Mueve algo en el motor: se explica, y la app no la hace.
  final bool bloqueada;

  const Ficha({
    required this.id,
    required this.tipo,
    required this.titulo,
    this.sistema = '',
    this.codigo = '',
    this.original = '',
    this.patas = '',
    this.color = '',
    this.texto = const [],
    this.filas = const [],
    this.causas = const [],
    this.pasos = const [],
    this.ver = const [],
    this.paginas = const [],
    this.avisos = const [],
    this.cada,
    this.lleva = const [],
    this.herramientas = const [],
    this.medir = const [],
    this.comprobar = const [],
    this.toca = const [],
    this.vuelta = const [],
    this.estado = '',
    this.nuestra = false,
    this.bloqueada = false,
  });

  /// Lo que se va tildando al intervenir: (qué, ficha que lo explica).
  List<(String, String)> get lista {
    final p = [
      ...medir,
      for (final x in pasos) (x, ''),
      for (final x in comprobar) (x, ''),
    ];
    return p.isNotEmpty ? p : [for (final x in causas) (x, '')];
  }

  /// `null` si no se entiende: una ficha rota no rompe a las otras.
  static Ficha? deMapa(Object? m) {
    if (m is! Map) return null;
    if (m['tipo'] == null || m['id'] == null || m['titulo'] == null) {
      return null;
    }
    List<(String, String)> pares(Object? l) => [
      for (final f in (l is List ? l : const []))
        if (f is List && f.length >= 2) (_s(f[0]), _s(f[1])),
    ];
    return Ficha(
      id: _s(m['id']),
      tipo: _s(m['tipo']),
      sistema: _s(m['sistema']),
      titulo: _s(m['titulo']),
      codigo: _s(m['codigo']),
      original: _s(m['original']),
      patas: _s(m['patas']),
      color: _s(m['color']),
      texto: _lista(m['texto']),
      filas: pares(m['filas']),
      causas: _lista(m['causas']),
      pasos: _lista(m['pasos']),
      ver: _lista(m['ver']),
      paginas: _lista(m['pag']),
      avisos: _lista(m['avisos']),
      cada: Cada.deMapa(m['cada']),
      lleva: _lista(m['lleva']),
      herramientas: _lista(m['herramientas']),
      medir: pares(m['medir']),
      comprobar: _lista(m['comprobar']),
      toca: pares(m['toca']),
      vuelta: _lista(m['vuelta']),
      estado: _s(m['estado']),
      nuestra: m['nuestra'] == true,
      bloqueada: m['bloqueada'] == true,
    );
  }
}

/// Un dibujo del manual: dónde está en su página, de 0 a 1.
class Figura {
  final String numero;
  final String pagina;
  final double x0, y0, x1, y1;
  final String tipo;
  final List<String> temas;
  final String leyendas;

  /// Lo escrito en el dibujo, en castellano; vacío si no se tradujo.
  final String enCastellano;

  const Figura({
    required this.numero,
    required this.pagina,
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    this.tipo = 'dibujo',
    this.temas = const [],
    this.leyendas = '',
    this.enCastellano = '',
  });

  static Figura? deMapa(Object? m, String pagina, [Object? es]) {
    if (m is! Map) return null;
    final r = m['r'];
    if (r is! List || r.length != 4 || r.any((v) => v is! num)) return null;
    final [x0, y0, x1, y1] = [for (final v in r) (v as num).toDouble()];
    if (x1 <= x0 || y1 <= y0) return null;
    return Figura(
      numero: _s(m['c']),
      pagina: pagina,
      x0: x0,
      y0: y0,
      x1: x1,
      y1: y1,
      tipo: _s(m['q']),
      temas: _lista(m['k']),
      leyendas: _s(m['d']),
      enCastellano: es is Map ? _s(es[m['c']]) : '',
    );
  }
}

class Pagina {
  /// «05-73»: el capítulo y la página, como los imprime el manual.
  final String numero;
  final String sistema;
  final List<String> titulos;
  final List<String> temas;
  final List<Figura> figuras;

  /// En el idioma del manual: es lo que se cita y lo que consulta la IA.
  final String texto;

  /// El segundo respaldo, en castellano de taller: es lo que se muestra.
  final List<String> titulosEs;
  final String textoEs;

  /// La huella de la página dibujada en castellano; vacía si no hay.
  final String es;

  const Pagina({
    required this.numero,
    this.sistema = '',
    this.titulos = const [],
    this.temas = const [],
    this.figuras = const [],
    this.texto = '',
    this.titulosEs = const [],
    this.textoEs = '',
    this.es = '',
  });

  static Pagina? deMapa(Object? m, [Map<Object?, Object?>? es]) {
    if (m is! Map || m['p'] == null) return null;
    final n = _s(m['p']);
    return Pagina(
      numero: n,
      sistema: _s(m['s']),
      titulos: _lista(m['t']),
      temas: _lista(m['k']),
      figuras: [
        for (final g in (m['g'] is List ? m['g'] as List : const []))
          ?Figura.deMapa(g, n, es?['g']),
      ],
      texto: _s(m['x']),
      titulosEs: _lista(es?['t']),
      textoEs: _s(es?['x']),
      es: _s(es?['h']),
    );
  }

  int get capitulo => int.tryParse(numero.split('-').first) ?? 0;
  List<String> get titulosAVer => titulosEs.isEmpty ? titulos : titulosEs;
  int get hoja => int.tryParse(numero.split('-').last) ?? 0;
}

/// Lo que encontró una búsqueda, de lo más parecido a lo menos.
class Hallazgos {
  final List<Ficha> fichas;
  final List<Figura> figuras;
  final List<Pagina> paginas;

  const Hallazgos({
    this.fichas = const [],
    this.figuras = const [],
    this.paginas = const [],
  });

  bool get nada => fichas.isEmpty && figuras.isEmpty && paginas.isEmpty;
}

class Guia {
  final List<Ficha> fichas;
  final List<Pagina> paginas;

  /// El glosario: del inglés del manual al castellano, para que «inyector»
  /// encuentre las páginas que dicen «injector».
  final Map<String, String> terminos;
  final Map<String, String> tiposDeFigura;

  /// Los sistemas de las fichas y su nombre, en el orden en que se listan.
  /// Viene de la base: un sistema nuevo no pide una app nueva.
  final Map<String, String> nombres;

  /// Los tipos de ficha, en el orden en que se listan.
  final List<Clase> clases;

  final Map<String, Ficha> _porId;
  final Map<String, Pagina> _porNumero;
  final Map<String, List<Ficha>> _citan = {};
  final Map<String, List<Ficha>> _porCodigo = {};

  /// El texto ya pasado a minúsculas y sin tildes: se arma una vez.
  late final List<(Ficha, String, String)> _fichasLlanas = [
    for (final f in fichas)
      (
        f,
        _llano('${f.titulo} ${f.codigo} ${f.original}'),
        _llano(
          [
            f.patas,
            f.color,
            ...f.texto,
            for (final (a, b) in f.filas) '$a $b',
            ...f.causas,
            ...f.pasos,
            ...f.avisos,
            ...f.lleva,
            ...f.herramientas,
            for (final (a, _) in f.medir) a,
            ...f.comprobar,
            for (final (_, b) in f.toca) b,
            ...f.vuelta,
            ...f.paginas,
          ].join(' '),
        ),
      ),
  ];
  late final List<(Pagina, String, String, String, String)> _paginasLlanas = [
    for (final p in paginas)
      (
        p,
        _llano('${p.numero} ${p.titulos.join(' ')} ${p.titulosEs.join(' ')}'),
        _llano(p.sistema),
        _llano(
          p.figuras
              .map((g) => '${g.numero} ${g.leyendas} ${g.enCastellano}')
              .join(' '),
        ),
        _llano('${p.texto} ${p.textoEs}'),
      ),
  ];
  late final Map<Figura, String> _figurasLlanas = {
    for (final p in paginas)
      for (final g in p.figuras)
        g: _llano(
          '${g.numero} ${nombreDeTipo(g.tipo)} ${g.leyendas} ${g.enCastellano}',
        ),
  };

  Guia({
    this.fichas = const [],
    this.paginas = const [],
    this.terminos = const {},
    this.tiposDeFigura = const {},
    this.nombres = const {},
    this.clases = _clasesDeAntes,
  }) : _porId = {for (final f in fichas) f.id: f},
       _porNumero = {for (final p in paginas) p.numero: p} {
    for (final f in fichas) {
      for (final p in f.paginas) {
        (_citan[p] ??= []).add(f);
      }
      if (f.codigo.isNotEmpty) (_porCodigo[f.codigo] ??= []).add(f);
    }
  }

  /// Pasa todo el texto a llano. Son varios MB: se llama en el otro hilo, para
  /// que la primera búsqueda no trabe la pantalla.
  void preparar() {
    _fichasLlanas.length;
    _paginasLlanas.length;
    _figurasLlanas.length;
  }

  Clase claseDe(Ficha f) =>
      clases.where((c) => c.id == f.tipo).firstOrNull ??
      Clase(f.tipo, 'Otras', '', Modo.consulta);
  List<Clase> deModo(Modo m) => [
    for (final c in clases)
      if (c.modo == m) c,
  ];

  /// El nombre de un sistema por su id.
  String sistema(String id) => nombres[id] ?? id;

  bool get vacia => fichas.isEmpty && paginas.isEmpty;
  Ficha? ficha(String id) => _porId[id];
  Pagina? pagina(String numero) => _porNumero[numero];

  /// La ficha de un código. Si lo tienen dos sistemas (P0500: motor y crucero),
  /// la del que va primero en [nombres].
  Ficha? codigo(String c) =>
      _enOrden(_porCodigo[c.toUpperCase()] ?? const []).firstOrNull;
  String nombreDeSistema(Ficha f) => nombres[f.sistema] ?? f.sistema;

  List<Ficha> _enOrden(List<Ficha> l) => [
    for (final s in nombres.keys)
      for (final f in l)
        if (f.sistema == s) f,
    for (final f in l)
      if (!nombres.containsKey(f.sistema)) f,
  ];

  /// Las de un tipo, separadas por sistema.
  Map<String, List<Ficha>> porSistema(String t) {
    final m = <String, List<Ficha>>{};
    for (final f in _enOrden(deTipo(t))) {
      (m[nombreDeSistema(f)] ??= []).add(f);
    }
    return m;
  }

  List<Ficha> citan(String pagina) => _citan[pagina] ?? const [];
  List<Ficha> deTipo(String t) => [
    for (final f in fichas)
      if (f.tipo == t) f,
  ];

  List<Figura> figurasDe(Ficha f) => [
    for (final p in f.paginas) ...?_porNumero[p]?.figuras,
  ];

  String nombreDeTipo(String t) => tiposDeFigura[t] ?? t;

  /// La página de al lado, o `null` si no la tenemos.
  Pagina? vecina(Pagina p, int paso) {
    final c = p.numero.split('-').first;
    return _porNumero['$c-${p.hoja + paso}'];
  }

  /// Los sistemas del manual, en orden, con sus páginas.
  Map<String, List<Pagina>> get sistemas {
    final m = <String, List<Pagina>>{};
    for (final p in paginas) {
      (m[p.sistema] ??= []).add(p);
    }
    return m;
  }

  /// Una palabra y las inglesas que el glosario le da.
  List<String> variantes(String palabra) {
    var w = _llano(palabra);
    // El plural sobra: se busca por cómo empieza la palabra.
    if (w.length > 5 && w.endsWith('es')) {
      w = w.substring(0, w.length - 2);
    } else if (w.length > 4 && w.endsWith('s')) {
      w = w.substring(0, w.length - 1);
    }
    return [
      w,
      if (w.length > 3)
        for (final e in terminos.entries)
          if (_llano(e.value).split(' ').any((x) => x.startsWith(w)))
            _llano(e.key),
    ];
  }

  /// Tienen que estar TODAS las palabras; lo del título pesa más que lo del
  /// texto.
  Hallazgos buscar(String que) {
    final q = [
      for (final w in que.trim().split(RegExp(r'\s+')))
        if (w.isNotEmpty) variantes(w),
    ];
    if (q.isEmpty) return const Hallazgos();
    final f = <(int, Ficha)>[], g = <(int, Figura)>[], p = <(int, Pagina)>[];
    for (final (x, titulo, resto) in _fichasLlanas) {
      final n = _puntos(q, [(9, titulo), (4, resto)]);
      if (n > 0) f.add((n, x));
    }
    for (final (x, titulo, sistema, figuras, texto) in _paginasLlanas) {
      final n = _puntos(q, [
        (8, titulo),
        (5, sistema),
        (3, figuras),
        (1, texto),
      ]);
      if (n > 0) p.add((n, x));
      for (final fig in x.figuras) {
        final m = _puntos(q, [
          (8, _figurasLlanas[fig]!),
          (4, titulo),
          (4, sistema),
        ]);
        if (m > 0) g.add((m, fig));
      }
    }
    return Hallazgos(
      fichas: _ordenar(f),
      figuras: _ordenar(g),
      paginas: _ordenar(p),
    );
  }

  /// Por puntaje; a igual puntaje, en el orden del manual.
  static List<T> _ordenar<T>(List<(int, T)> l) {
    final i = [for (var k = 0; k < l.length; k++) k]
      ..sort((a, b) => l[a].$1 != l[b].$1 ? l[b].$1 - l[a].$1 : a - b);
    return [for (final k in i) l[k].$2];
  }

  static int _puntos(List<List<String>> q, List<(int, String)> capas) {
    var n = 0;
    for (final formas in q) {
      var v = 0;
      for (final (peso, texto) in capas) {
        if (formas.any((w) => empiezaUnaPalabra(texto, w))) {
          v = peso;
          break;
        }
      }
      if (v == 0) return 0;
      n += v;
    }
    return n;
  }

  /// Arma la guía con los textos tal como están en la base.
  factory Guia.deJson({
    required String? indice,
    required Iterable<String> partes,
    Iterable<String> textos = const [],
    Iterable<String> castellano = const [],
  }) {
    final i = indice == null ? null : jsonDecode(indice);
    Map<String, String> mapa(Object? m) => {
      if (m is Map)
        for (final e in m.entries) _s(e.key): _s(e.value),
    };
    List<Object?> lista(String t) {
      final l = jsonDecode(t);
      return l is List ? l : const [];
    }

    final es = {
      for (final t in castellano)
        for (final p in lista(t))
          if (p is Map) _s(p['p']): p,
    };
    final clases = [
      for (final c
          in (i is Map && i['clases'] is List ? i['clases'] as List : const []))
        if (c is List && c.length >= 4)
          Clase(_s(c[0]), _s(c[1]), _s(c[2]), Modo.de(_s(c[3]))),
    ];
    return Guia(
      fichas: [
        for (final p in partes)
          for (final f in lista(p)) ?Ficha.deMapa(f),
      ],
      paginas: [
        for (final t in textos)
          for (final p in lista(t))
            ?Pagina.deMapa(p, p is Map ? es[_s(p['p'])] : null),
      ]..sort((a, b) => (a.capitulo - b.capitulo) * 10000 + a.hoja - b.hoja),
      terminos: mapa(i is Map ? i['terminos'] : null),
      tiposDeFigura: mapa(i is Map ? i['tipos'] : null),
      nombres: mapa(i is Map ? i['nombres'] : null),
      clases: clases.isEmpty ? _clasesDeAntes : clases,
    );
  }
}

const _conTilde = 'áéíóúüñàèìòùâêîôûãõç–−';
const _sinTilde = 'aeiouunaeiouaeiouaoc--';

final Map<int, int> _llanas = {
  for (var i = 0; i < _conTilde.length; i++)
    _conTilde.codeUnitAt(i): _sinTilde.codeUnitAt(i),
};

String _llano(String s) {
  final c = s.toLowerCase().codeUnits;
  return String.fromCharCodes([
    for (final x in c) x < 128 ? x : _llanas[x] ?? x,
  ]);
}

/// Si [w] está en [texto] al principio de una palabra: «riel» no tiene que
/// encontrar «material».
bool empiezaUnaPalabra(String texto, String w) {
  if (w.isEmpty) return false;
  for (var i = texto.indexOf(w); i >= 0; i = texto.indexOf(w, i + 1)) {
    if (i == 0) return true;
    final c = texto.codeUnitAt(i - 1);
    final letra = (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c > 191;
    if (!letra) return true;
  }
  return false;
}
