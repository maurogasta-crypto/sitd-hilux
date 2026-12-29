import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../features/guia/almacen.dart';
import '../features/guia/guia.dart';
import '../features/guia/libreta.dart';
import '../features/nube/servicio_nube.dart';

part 'guia_intervenir.dart';

/// Dónde queda la guía en el teléfono, con la base de Mauro atrás.
Future<AlmacenDeGuia> almacenDeGuia(ServicioNube? nube) async {
  final dir = await getApplicationSupportDirectory();
  return AlmacenDeGuia(
    carpeta: Directory(p.join(dir.path, 'guia')),
    leer: nube?.leer,
  );
}

Future<void> _abrir(BuildContext context, Widget que) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => que));

/// La guía de la camioneta (`sitd-62`): un buscador arriba y, abajo, tres
/// puertas (`sitd-64`) —qué le pasa, servicio, modificar algo—, lo que quedó
/// abierto, la libreta, y para consultar, las fichas y el manual.
class PantallaGuia extends StatefulWidget {
  final Future<AlmacenDeGuia> Function() almacen;

  /// Con qué arranca el buscador: un código de falla, por ejemplo.
  final String buscar;

  /// Lo que se le hizo a la camioneta. Sin libreta la guía se lee igual.
  final Libreta? libreta;

  const PantallaGuia({
    super.key,
    required this.almacen,
    this.buscar = '',
    this.libreta,
  });

  PantallaGuia.deLaNube(
    ServicioNube? nube, {
    super.key,
    this.buscar = '',
    this.libreta,
  }) : almacen = (() => almacenDeGuia(nube));

  @override
  State<PantallaGuia> createState() => _PantallaGuiaState();
}

class _PantallaGuiaState extends State<PantallaGuia> {
  AlmacenDeGuia? _almacen;
  Guia _guia = Guia();
  bool _trabajando = true;
  String? _falla;
  String? _bajando;
  bool _cortar = false;

  late final _texto = TextEditingController(text: widget.buscar);
  Timer? _espera;
  Hallazgos? _hay;

  @override
  void initState() {
    super.initState();
    unawaited(_empezar());
  }

  @override
  void dispose() {
    _espera?.cancel();
    _cortar = true;
    _texto.dispose();
    super.dispose();
  }

  Future<void> _empezar() async {
    final a = _almacen = await widget.almacen();
    final g = await a.cargar();
    if (!mounted) return;
    setState(() => _guia = g);
    _buscar();
    await _sincronizar();
  }

  Future<void> _sincronizar() async {
    final a = _almacen;
    if (a == null) return;
    setState(() => _trabajando = true);
    final r = await a.sincronizar();
    final g = r.cambio ? await a.cargar() : null;
    if (!mounted) return;
    setState(() {
      _trabajando = false;
      _falla = r.falla;
      if (g != null) _guia = g;
    });
    if (g != null) _buscar();
  }

  void _buscar() {
    final q = _texto.text.trim();
    setState(() => _hay = q.length < 2 ? null : _guia.buscar(q));
  }

  void _escribio(String _) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 250), _buscar);
  }

  Future<void> _bajarTodas() async {
    final a = _almacen;
    if (a == null) return;
    _cortar = false;
    setState(() => _bajando = 'Bajando el manual…');
    final r = await a.bajarTodas(
      _guia.paginas,
      sigue: (n, total) {
        if (mounted) {
          setState(() => _bajando = 'Bajando el manual: $n de $total');
        }
        return mounted && !_cortar;
      },
    );
    if (!mounted) return;
    setState(() {
      _bajando = null;
      if (r.falla != null) _falla = r.falla;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          r.falla == null
              ? 'Quedaron guardadas ${r.bajadas} páginas más.'
              : 'Se bajaron ${r.bajadas} y se cortó: ${r.falla}',
        ),
      ),
    );
  }

  _Contexto get _c => _Contexto(_guia, _almacen!, widget.libreta);

  /// Abre y, al volver, repinta: lo tildado cambia la portada.
  Future<void> _ir(Widget que) async {
    await _abrir(context, que);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Guía de la camioneta'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (q) =>
                unawaited(q == 'todo' ? _bajarTodas() : _sincronizar()),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'nuevo', child: Text('Buscar novedades')),
              PopupMenuItem(
                value: 'todo',
                child: Text('Guardar todas las páginas en el teléfono'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _texto,
              onChanged: _escribio,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'P0093, ralentí, pedal, A99771, 05-73…',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Borrar',
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _texto.clear();
                    _buscar();
                  },
                ),
              ),
            ),
          ),
          if (_trabajando) const LinearProgressIndicator(minHeight: 2),
          if (_bajando != null)
            ListTile(
              dense: true,
              leading: const Icon(Icons.download),
              title: Text(_bajando!),
              trailing: TextButton(
                onPressed: () => _cortar = true,
                child: const Text('Parar'),
              ),
            ),
          if (_falla != null && !_trabajando)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                _guia.vacia
                    ? 'No se pudo traer la guía. $_falla'
                    : 'Se muestra lo guardado. $_falla',
                style: t.textTheme.bodySmall?.copyWith(
                  color: t.colorScheme.error,
                ),
              ),
            ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
              children: _almacen == null
                  ? const []
                  : _hay == null
                  ? _portada(t)
                  : _resultados(_hay!, t),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _portada(ThemeData t) {
    final l = widget.libreta;
    final abiertas = l?.abiertas() ?? const <Intervencion>[];
    Widget seccion(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Text(s, style: t.textTheme.titleMedium),
    );
    Widget puerta(Modo m, IconData icono, String titulo, String dice) =>
        _guia.deModo(m).every((c) => _guia.deTipo(c.id).isEmpty)
        ? const SizedBox.shrink()
        : Card(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: Icon(icono, size: 32),
              title: Text(titulo, style: t.textTheme.titleLarge),
              subtitle: Text(dice),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _ir(
                m == Modo.servicio
                    ? _PantallaServicio(_c)
                    : _Lista(titulo: titulo, hijos: _deModo(m, t)),
              ),
            ),
          );
    return [
      puerta(
        Modo.diagnostico,
        Icons.troubleshoot,
        '¿Qué le pasa?',
        'Un síntoma o un código, y qué mirar en orden.',
      ),
      puerta(
        Modo.servicio,
        Icons.build_outlined,
        'Servicio',
        l == null || _guia.vacia
            ? 'Qué toca, con qué y cómo.'
            : _resumenDeServicio(_guia, l),
      ),
      puerta(
        Modo.cambio,
        Icons.construction,
        'Modificar algo',
        'Lo que ya tiene, lo que querés hacerle y qué más se mueve.',
      ),
      if (abiertas.isNotEmpty) ...[
        seccion('Quedó abierto'),
        for (final i in abiertas)
          _FilaDeIntervencion(i, _c, alVolver: () => setState(() {})),
      ],
      if (l != null)
        ListTile(
          leading: const Icon(Icons.history_edu),
          title: const Text('Libreta'),
          subtitle: const Text('Todo lo que le hiciste y lo que anotaste'),
          onTap: () => _ir(_PantallaLibreta(_c)),
        ),
      if (_guia.deModo(Modo.consulta).any((c) => _guia.deTipo(c.id).isNotEmpty))
        seccion('Para consultar'),
      for (final c in _guia.deModo(Modo.consulta))
        if (_guia.deTipo(c.id) case final f when f.isNotEmpty)
          ListTile(
            leading: Icon(_iconoDe(c.icono)),
            title: Text(c.nombre),
            trailing: Text('${f.length}'),
            onTap: () => _ir(_Lista(titulo: c.nombre, hijos: _deClase(c, t))),
          ),
      if (_guia.paginas.isNotEmpty) ...[
        seccion('El manual'),
        for (final e in _guia.sistemas.entries)
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(e.key),
            trailing: Text('${e.value.length} pág.'),
            onTap: () => _ir(
              _Lista(
                titulo: e.key,
                hijos: [for (final x in e.value) _FilaDePagina(x, _c)],
              ),
            ),
          ),
      ],
    ];
  }

  List<Widget> _deModo(Modo m, ThemeData t) => [
    for (final c in _guia.deModo(m))
      if (_guia.deTipo(c.id).isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: Text(c.nombre, style: t.textTheme.titleLarge),
        ),
        ..._deClase(c, t),
      ],
  ];

  List<Widget> _deClase(Clase c, ThemeData t) {
    final s = _guia.porSistema(c.id);
    return [
      for (final e in s.entries) ...[
        if (s.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(e.key, style: t.textTheme.titleMedium),
          ),
        for (final f in e.value) _FilaDeFicha(f, _c),
      ],
    ];
  }

  List<Widget> _resultados(Hallazgos h, ThemeData t) => [
    if (h.nada)
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'Nada con «${_texto.text.trim()}». Probá con una sola palabra.',
        ),
      ),
    if (h.fichas.isNotEmpty)
      ..._grupo(t, 'Fichas', h.fichas, (f) => _FilaDeFicha(f, _c), 8),
    if (h.figuras.isNotEmpty)
      ..._grupo(t, 'Dibujos', h.figuras, (g) => _FilaDeFigura(g, _c), 6),
    if (h.paginas.isNotEmpty)
      ..._grupo(t, 'Páginas', h.paginas, (x) => _FilaDePagina(x, _c), 12),
  ];

  List<Widget> _grupo<T>(
    ThemeData t,
    String titulo,
    List<T> l,
    Widget Function(T) fila,
    int tope,
  ) => [
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text('$titulo · ${l.length}', style: t.textTheme.titleMedium),
    ),
    for (final x in l.take(tope)) fila(x),
    if (l.length > tope)
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: TextButton(
            onPressed: () => _abrir(
              context,
              _Lista(titulo: titulo, hijos: [for (final x in l) fila(x)]),
            ),
            child: Text('Ver los ${l.length}'),
          ),
        ),
      ),
  ];
}

/// Lo que toda pantalla de la guía necesita.
class _Contexto {
  final Guia guia;
  final AlmacenDeGuia almacen;
  final Libreta? libreta;
  const _Contexto(this.guia, this.almacen, this.libreta);
}

/// El dibujito de un tipo. El nombre viene de la base; uno que esta versión no
/// conoce lleva uno común.
IconData _iconoDe(String t) => switch (t) {
  'codigo' => Icons.warning_amber,
  'sintoma' => Icons.sick_outlined,
  'servicio' => Icons.build_outlined,
  'cambio' => Icons.construction,
  'mapa' => Icons.hub_outlined,
  'paso' => Icons.checklist,
  'valor' => Icons.straighten,
  'dato' => Icons.speed,
  'terminal' => Icons.cable,
  'prueba' => Icons.lock_outline,
  _ => Icons.article_outlined,
};

class _Lista extends StatelessWidget {
  final String titulo;
  final List<Widget> hijos;
  const _Lista({required this.titulo, required this.hijos});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(titulo)),
    body: ListView.builder(
      padding: const EdgeInsets.only(bottom: 40),
      itemCount: hijos.length,
      itemBuilder: (_, i) => hijos[i],
    ),
  );
}

class _FilaDeFicha extends StatelessWidget {
  final Ficha ficha;
  final _Contexto c;
  const _FilaDeFicha(this.ficha, this.c);

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(_iconoDe(c.guia.claseDe(ficha).icono)),
    title: Text(
      ficha.codigo.isEmpty ? ficha.titulo : '${ficha.codigo} · ${ficha.titulo}',
    ),
    subtitle: Text(
      [
        ficha.patas.isEmpty ? c.guia.claseDe(ficha).nombre : ficha.patas,
        if (ficha.estado.isNotEmpty) ficha.estado,
      ].join(' · '),
    ),
    onTap: () => _abrir(context, _PantallaFicha(ficha, c)),
  );
}

class _FilaDeFigura extends StatelessWidget {
  final Figura figura;
  final _Contexto c;
  const _FilaDeFigura(this.figura, this.c);

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.image_outlined),
    title: Text(_tituloDe(figura, c.guia)),
    subtitle: Text('${figura.numero} · página ${figura.pagina}'),
    onTap: () => _abrir(context, _PantallaFigura(figura, c)),
  );
}

String _mayuscula(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String _tituloDe(Figura g, Guia guia) => [
  _mayuscula(guia.nombreDeTipo(g.tipo)),
  if (g.temas.isNotEmpty)
    g.temas.take(3).join(', ')
  else
    ?guia.pagina(g.pagina)?.sistema,
].join(' · ');

class _FilaDePagina extends StatelessWidget {
  final Pagina pagina;
  final _Contexto c;
  const _FilaDePagina(this.pagina, this.c);

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Text(pagina.numero, style: Theme.of(context).textTheme.titleSmall),
    title: Text(
      pagina.temas.isEmpty
          ? pagina.sistema
          : _mayuscula(pagina.temas.take(3).join(', ')),
    ),
    subtitle: pagina.titulosAVer.isEmpty
        ? null
        : Text(
            pagina.titulosAVer.take(2).join(' / '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
    onTap: () => _abrir(context, _PantallaPagina(pagina.numero, c)),
  );
}

/// La imagen de una página, entera o recortada a un dibujo.
class _Imagen extends StatefulWidget {
  final String pagina;
  final Figura? figura;
  final AlmacenDeGuia almacen;

  /// La huella de la página en castellano; vacía, la original.
  final String es;
  const _Imagen(
    this.pagina,
    this.almacen, {
    super.key,
    this.figura,
    this.es = '',
  });

  @override
  State<_Imagen> createState() => _ImagenState();
}

class _ImagenState extends State<_Imagen> {
  late Future<({Uint8List? png, String? falla})> _png = _pedir();

  Future<({Uint8List? png, String? falla})> _pedir() =>
      widget.almacen.pagina(widget.pagina, es: widget.es);

  @override
  void didUpdateWidget(_Imagen vieja) {
    super.didUpdateWidget(vieja);
    if (vieja.pagina != widget.pagina || vieja.es != widget.es) {
      _png = _pedir();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _png,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final png = s.data?.png;
      if (png == null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.data?.falla ?? 'No se pudo abrir la página.',
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => setState(() => _png = _pedir()),
                  child: const Text('Probar otra vez'),
                ),
              ],
            ),
          ),
        );
      }
      final g = widget.figura;
      return InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: ColoredBox(
            color: Colors.white,
            child: AspectRatio(
              // Una hoja mide 595 × 842.
              aspectRatio: g == null
                  ? 595 / 842
                  : (g.x1 - g.x0) * 595 / ((g.y1 - g.y0) * 842),
              child: g == null
                  ? Image.memory(png, fit: BoxFit.contain)
                  : _Recorte(png, g),
            ),
          ),
        ),
      );
    },
  );
}

class _Recorte extends StatelessWidget {
  final Uint8List png;
  final Figura g;
  const _Recorte(this.png, this.g);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, m) {
      final ancho = m.maxWidth / (g.x1 - g.x0);
      final alto = m.maxHeight / (g.y1 - g.y0);
      return ClipRect(
        child: Stack(
          children: [
            Positioned(
              left: -g.x0 * ancho,
              top: -g.y0 * alto,
              width: ancho,
              height: alto,
              child: Image.memory(png, fit: BoxFit.fill),
            ),
          ],
        ),
      );
    },
  );
}

/// Entre la página en castellano, que es la que se muestra, y la original.
class _Idioma extends StatelessWidget {
  final bool original;
  final VoidCallback alTocar;
  const _Idioma({required this.original, required this.alTocar});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.translate, size: 18),
    label: Text(original ? 'Ver en castellano' : 'Ver el original en inglés'),
    onPressed: alTocar,
  );
}

class _PantallaFigura extends StatefulWidget {
  final Figura g;
  final _Contexto c;
  const _PantallaFigura(this.g, this.c);

  @override
  State<_PantallaFigura> createState() => _PantallaFiguraState();
}

class _PantallaFiguraState extends State<_PantallaFigura> {
  bool _original = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.g, c = widget.c;
    final es = c.guia.pagina(g.pagina)?.es ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Text(g.numero),
        actions: [
          TextButton(
            onPressed: () => _abrir(context, _PantallaPagina(g.pagina, c)),
            child: Text('Página ${g.pagina}'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _Imagen(
              g.pagina,
              c.almacen,
              figura: g,
              es: _original ? '' : es,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Text(_tituloDe(g, c.guia)),
          ),
          if (es.isNotEmpty)
            _Idioma(
              original: _original,
              alTocar: () => setState(() => _original = !_original),
            ),
        ],
      ),
    );
  }
}

class _PantallaPagina extends StatefulWidget {
  final String numero;
  final _Contexto c;
  const _PantallaPagina(this.numero, this.c);

  @override
  State<_PantallaPagina> createState() => _PantallaPaginaState();
}

class _PantallaPaginaState extends State<_PantallaPagina> {
  late String _numero = widget.numero;
  bool _original = false;

  @override
  Widget build(BuildContext context) {
    final g = widget.c.guia;
    final x = g.pagina(_numero);
    final antes = x == null ? null : g.vecina(x, -1);
    final despues = x == null ? null : g.vecina(x, 1);
    final citan = g.citan(_numero);
    return Scaffold(
      appBar: AppBar(
        title: Text('Página $_numero'),
        actions: [
          IconButton(
            tooltip: 'Anterior',
            icon: const Icon(Icons.chevron_left),
            onPressed: antes == null
                ? null
                : () => setState(() => _numero = antes.numero),
          ),
          IconButton(
            tooltip: 'Siguiente',
            icon: const Icon(Icons.chevron_right),
            onPressed: despues == null
                ? null
                : () => setState(() => _numero = despues.numero),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _Imagen(
              _numero,
              widget.c.almacen,
              key: ValueKey(_numero),
              es: _original ? '' : x?.es ?? '',
            ),
          ),
          if (x != null && x.es.isNotEmpty)
            _Idioma(
              original: _original,
              alTocar: () => setState(() => _original = !_original),
            ),
          if (citan.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final f in citan)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(f.codigo.isEmpty ? f.titulo : f.codigo),
                        onPressed: () =>
                            _abrir(context, _PantallaFicha(f, widget.c)),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
