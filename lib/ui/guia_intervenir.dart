part of 'pantalla_guia.dart';

// Las pantallas de hacer (`sitd-64`): la ficha con lo que lleva, la lista que se
// va tildando, el servicio con cuándo toca y la libreta. Todo sale de las fichas
// de la base y de la libreta del teléfono: acá no hay contenido.

String _dia(int ms) {
  final f = DateTime.fromMillisecondsSinceEpoch(ms);
  String d(int n) => '$n'.padLeft(2, '0');
  return '${d(f.day)}/${d(f.month)}/${f.year}';
}

/// Con el punto de los miles, como se lee un tablero: `187.400`.
String _km(double x) => '${x.round()}'.replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => '.',
);

double? _leerKm(String s) =>
    double.tryParse(s.replaceAll('.', '').replaceAll(',', '.').trim());

/// «Vencido», «falta poco», o cuándo toca, dicho corto.
String _cuandoToca(Proximo p) {
  final cuando = [
    if (p.faltanKm case final f?)
      f <= 0 ? 'se pasó por ${_km(-f)} km' : 'faltan ${_km(f)} km',
    if (p.fecha case final f?)
      '${f.isAfter(DateTime.now()) ? 'para' : 'era para'} el '
          '${_dia(f.millisecondsSinceEpoch)}'
    else if (p.odo != null && p.faltanKm == null)
      'a los ${_km(p.odo!)} km',
  ].join(', o ');
  return switch (p.toca) {
    Toca.sinFecha => 'No sé cuándo se hizo',
    Toca.vencido => 'Toca ya: $cuando',
    Toca.pronto => 'Falta poco: $cuando',
    Toca.bien => 'Está bien: $cuando',
  };
}

(IconData, Color) _senal(Toca t, ColorScheme c) => switch (t) {
  Toca.sinFecha => (Icons.help_outline, c.outline),
  Toca.vencido => (Icons.error_outline, c.error),
  Toca.pronto => (Icons.schedule, c.tertiary),
  Toca.bien => (Icons.check_circle_outline, c.primary),
};

Iterable<Ficha> _losQueTocan(Guia g) sync* {
  for (final c in g.deModo(Modo.servicio)) {
    for (final f in g.deTipo(c.id)) {
      if (f.cada != null) yield f;
    }
  }
}

String _resumenDeServicio(Guia g, Libreta l) {
  final tab = l.tablero();
  final n = <Toca, int>{};
  for (final f in _losQueTocan(g)) {
    final t = l.proximo(f, tab)!.toca;
    n[t] = (n[t] ?? 0) + 1;
  }
  final s = [
    if (n[Toca.vencido] case final x?) x == 1 ? '1 toca ya' : '$x tocan ya',
    if (n[Toca.pronto] case final x?)
      x == 1 ? '1 está cerca' : '$x están cerca',
    if (n[Toca.sinFecha] case final x?) '$x sin fecha',
  ].join(' · ');
  return s.isEmpty ? 'Está todo al día.' : s;
}

/// Una ficha entera: qué saber antes, cómo se hace, qué se mueve y lo que se
/// anotó.
class _PantallaFicha extends StatefulWidget {
  final Ficha f;
  final _Contexto c;
  const _PantallaFicha(this.f, this.c);

  @override
  State<_PantallaFicha> createState() => _PantallaFichaState();
}

class _PantallaFichaState extends State<_PantallaFicha> {
  Ficha get f => widget.f;
  _Contexto get c => widget.c;

  Future<void> _ir(Widget que) async {
    await _abrir(context, que);
    if (mounted) setState(() {});
  }

  Future<void> _yaEstaba(Libreta l) async {
    final r = await _pedirCuando(
      context,
      titulo: 'Ya estaba hecho',
      dice: 'Con la fecha y los kilómetros de ese día se calcula cuándo toca.',
      odo: null,
      conNota: 'Quién lo hizo, qué se puso…',
    );
    if (r == null) return;
    l.yaEstaba(f, hecho: r.t, odo: r.odo, nota: r.texto);
    if (mounted) setState(() {});
  }

  Future<void> _anotar(Libreta l) async {
    final t = await _pedirTexto(
      context,
      titulo: 'Anotar lo que medí',
      ayuda: 'Por ejemplo: 7,8 V en ralentí, en caliente',
    );
    if (t == null || t.isEmpty) return;
    l.anotar(f, t, odo: l.tablero().odo);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final l = c.libreta;
    final clase = c.guia.claseDe(f);
    final figuras = c.guia.figurasDe(f);
    final anotado = l?.deFicha(f.id) ?? const <Intervencion>[];
    final abierta = anotado.where((i) => i.abierta).firstOrNull;
    final seHace = clase.modo != Modo.consulta && !f.bloqueada;
    final proximo = l?.proximo(f, l.tablero());

    Widget titulo(String s) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(s, style: t.textTheme.titleMedium),
    );
    Widget renglon(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('•  '),
          Expanded(child: Text(s)),
        ],
      ),
    );
    List<Widget> lista(String s, List<String> l) => [
      if (l.isNotEmpty) ...[titulo(s), for (final x in l) renglon(x)],
    ];
    List<Widget> numerada(String s, List<String> l) => [
      if (l.isNotEmpty) ...[
        titulo(s),
        for (final (i, x) in l.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('${i + 1}. $x'),
          ),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: Text(f.codigo.isEmpty ? clase.nombre : f.codigo)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          Text(f.titulo, style: t.textTheme.headlineSmall),
          if (f.original.isNotEmpty)
            Text('En inglés: ${f.original}', style: t.textTheme.bodySmall),
          if (f.patas.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                [
                  f.patas,
                  if (f.color.isNotEmpty) 'cable ${f.color}',
                ].join(' · '),
                style: t.textTheme.titleSmall,
              ),
            ),
          if (f.estado.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Chip(label: Text(f.estado)),
              ),
            ),
          if (f.bloqueada)
            Card(
              color: t.colorScheme.tertiaryContainer,
              margin: const EdgeInsets.only(top: 12),
              child: const ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text('Bloqueada'),
                subtitle: Text(
                  'Mueve algo en el motor. La app la explica y no la hace.',
                ),
              ),
            ),
          if (f.avisos.isNotEmpty)
            Card(
              color: t.colorScheme.errorContainer,
              margin: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Antes de empezar', style: t.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    for (final x in f.avisos) renglon(x),
                  ],
                ),
              ),
            ),
          if (f.cada != null) _cada(t, f.cada!, proximo),
          if (l != null && seHace && f.lista.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.playlist_add_check),
                    label: Text(
                      abierta == null
                          ? 'Empezar'
                          : 'Seguir (${abierta.mirados} de '
                                '${abierta.puntos.length})',
                    ),
                    onPressed: () =>
                        _ir(_PantallaIntervencion(l.empezar(f), c)),
                  ),
                  if (clase.modo != Modo.diagnostico)
                    OutlinedButton(
                      onPressed: () => unawaited(_yaEstaba(l)),
                      child: const Text('Ya estaba hecho'),
                    ),
                ],
              ),
            ),
          for (final x in f.texto)
            Padding(padding: const EdgeInsets.only(top: 10), child: Text(x)),
          if (f.filas.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final (a, b) in f.filas) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(a, style: t.textTheme.bodySmall)),
                    const SizedBox(width: 12),
                    Expanded(child: Text(b, style: t.textTheme.titleSmall)),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
          ],
          ...lista('Qué lleva', f.lleva),
          ...lista('Herramientas', f.herramientas),
          if (f.medir.isNotEmpty) ...[
            titulo(
              clase.modo == Modo.diagnostico ? 'Qué mirar, en orden' : 'Medir',
            ),
            for (final (i, (que, id)) in f.medir.indexed)
              _ConFicha('${i + 1}. $que', c.guia.ficha(id), c),
          ],
          ...lista('Qué puede ser', f.causas),
          ...numerada('Cómo se hace', f.pasos),
          ...lista('Para darlo por bueno', f.comprobar),
          if (f.toca.isNotEmpty) ...[
            titulo('Qué más se mueve'),
            for (final (s, que) in f.toca)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.guia.sistema(s), style: t.textTheme.titleSmall),
                    Text(que),
                  ],
                ),
              ),
          ],
          ...lista('Cómo se vuelve atrás', f.vuelta),
          if (f.ver.isNotEmpty) ...[
            titulo('Mirá también'),
            Wrap(
              spacing: 8,
              children: [
                for (final id in f.ver)
                  if (c.guia.ficha(id) case final o?)
                    ActionChip(
                      label: Text(o.codigo.isEmpty ? o.titulo : o.codigo),
                      onPressed: () => _ir(_PantallaFicha(o, c)),
                    ),
              ],
            ),
          ],
          if (l != null) ...[
            if (anotado.isNotEmpty) titulo('Lo que anotaste'),
            for (final i in anotado)
              _FilaDeIntervencion(
                i,
                c,
                sinTitulo: true,
                alVolver: () => setState(() {}),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.edit_note),
                label: const Text('Anotar lo que medí'),
                onPressed: () => unawaited(_anotar(l)),
              ),
            ),
          ],
          titulo('En el manual'),
          if (f.nuestra)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                f.paginas.isEmpty
                    ? 'No está en el manual: es criterio nuestro.'
                    : 'Parte es criterio nuestro; del manual sale esto:',
                style: t.textTheme.bodySmall,
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              for (final x in f.paginas)
                ActionChip(
                  avatar: const Icon(Icons.menu_book_outlined, size: 18),
                  label: Text(x),
                  onPressed: () => _abrir(context, _PantallaPagina(x, c)),
                ),
            ],
          ),
          if (figuras.isNotEmpty) ...[
            titulo('Dibujos'),
            for (final g in figuras.take(12))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.image_outlined),
                title: Text(_tituloDe(g, c.guia)),
                subtitle: Text('${g.numero} · página ${g.pagina}'),
                onTap: () => _abrir(context, _PantallaFigura(g, c)),
              ),
          ],
        ],
      ),
    );
  }

  Widget _cada(ThemeData t, Cada cada, Proximo? p) {
    final a = cada.con(usoDuro: c.libreta?.usoDuro ?? false);
    final dice = [
      if (a.km != null) '${_km(a.km!)} km',
      if (a.meses != null)
        a.meses! % 12 == 0
            ? (a.meses == 12 ? '1 año' : '${a.meses! ~/ 12} años')
            : '${a.meses} meses',
    ].join(' o ');
    final (icono, color) = _senal(p?.toca ?? Toca.sinFecha, t.colorScheme);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icono, color: color),
      title: Text('Cada $dice'),
      subtitle: Text(p == null ? 'Lo que se cumpla primero.' : _cuandoToca(p)),
    );
  }
}

/// Un renglón que, si tiene ficha, la abre.
class _ConFicha extends StatelessWidget {
  final String que;
  final Ficha? ficha;
  final _Contexto c;
  const _ConFicha(this.que, this.ficha, this.c);

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: ficha == null
        ? null
        : () => _abrir(context, _PantallaFicha(ficha!, c)),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(que)),
          if (ficha != null) const Icon(Icons.chevron_right),
        ],
      ),
    ),
  );
}

/// Los servicios, los que tocan primero arriba.
class _PantallaServicio extends StatefulWidget {
  final _Contexto c;
  const _PantallaServicio(this.c);

  @override
  State<_PantallaServicio> createState() => _PantallaServicioState();
}

class _PantallaServicioState extends State<_PantallaServicio> {
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), c = widget.c, l = c.libreta;
    final tab = l?.tablero();
    final tocan = [
      for (final f in _losQueTocan(c.guia)) (f, l?.proximo(f, tab!)),
    ];
    const orden = [Toca.vencido, Toca.pronto, Toca.sinFecha, Toca.bien];
    final resto = [
      for (final k in c.guia.deModo(Modo.servicio))
        for (final f in c.guia.deTipo(k.id))
          if (f.cada == null) f,
    ];
    Widget fila(Ficha f, Proximo? p) {
      final (icono, color) = p == null
          ? (Icons.build_outlined, t.colorScheme.outline)
          : _senal(p.toca, t.colorScheme);
      return ListTile(
        leading: Icon(icono, color: color),
        title: Text(f.titulo),
        subtitle: p == null ? null : Text(_cuandoToca(p)),
        onTap: () async {
          await _abrir(context, _PantallaFicha(f, c));
          if (mounted) setState(() {});
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Servicio')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          if (l != null) ...[
            SwitchListTile(
              title: const Text('Uso duro: tierra, carga, barro'),
              subtitle: const Text('Varios servicios vienen a la mitad'),
              value: l.usoDuro,
              onChanged: (si) => setState(() => l.usoDuro = si),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                tab!.odo == null
                    ? 'Todavía no sé cuánto marca el tablero: se toma de una '
                          'carga de combustible, de un viaje o de lo que anotes '
                          'acá.'
                    : 'El tablero anda por los ${_km(tab.odo!)} km.',
                style: t.textTheme.bodySmall,
              ),
            ),
          ],
          for (final f in resto) fila(f, null),
          if (tocan.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text('Lo que se repite', style: t.textTheme.titleMedium),
            ),
          if (l == null)
            for (final (f, _) in tocan) fila(f, null)
          else
            for (final o in orden)
              for (final (f, p) in tocan)
                if (p!.toca == o) fila(f, p),
        ],
      ),
    );
  }
}

class _FilaDeIntervencion extends StatelessWidget {
  final Intervencion i;
  final _Contexto c;
  final bool sinTitulo;
  final VoidCallback alVolver;
  const _FilaDeIntervencion(
    this.i,
    this.c, {
    this.sinTitulo = false,
    required this.alVolver,
  });

  @override
  Widget build(BuildContext context) {
    final cuando = [
      if (i.abierta) 'Abierta desde el ${_dia(i.t)}' else _dia(i.hecho!),
      if (i.odo != null) '${_km(i.odo!)} km',
    ].join(' · ');
    final dice = [
      if (i.puntos.isNotEmpty) '${i.mirados} de ${i.puntos.length} mirados',
      if (i.resultado.isNotEmpty) i.resultado,
      if (i.nota.isNotEmpty) i.nota,
    ].join(' · ');
    return ListTile(
      contentPadding: sinTitulo ? EdgeInsets.zero : null,
      leading: Icon(
        i.abierta
            ? Icons.pending_actions
            : _iconoDe(i.tipo == 'nota' ? 'valor' : i.tipo),
      ),
      title: Text(sinTitulo ? cuando : i.titulo),
      subtitle: Text(
        [if (!sinTitulo) cuando, if (dice.isNotEmpty) dice].join('\n'),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () async {
        await _abrir(context, _PantallaIntervencion(i.id, c));
        alVolver();
      },
    );
  }
}

class _PantallaLibreta extends StatefulWidget {
  final _Contexto c;
  const _PantallaLibreta(this.c);

  @override
  State<_PantallaLibreta> createState() => _PantallaLibretaState();
}

class _PantallaLibretaState extends State<_PantallaLibreta> {
  @override
  Widget build(BuildContext context) {
    final todas = widget.c.libreta!.todas();
    return Scaffold(
      appBar: AppBar(title: const Text('Libreta')),
      body: todas.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Todavía no hay nada. Se llena sola al tocar «Empezar», «Ya '
                  'estaba hecho» o «Anotar lo que medí» en una ficha.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                for (final i in todas)
                  _FilaDeIntervencion(
                    i,
                    widget.c,
                    alVolver: () => setState(() {}),
                  ),
              ],
            ),
    );
  }
}

/// Una intervención: la lista que se va tildando. Cada toque se guarda.
class _PantallaIntervencion extends StatefulWidget {
  final int id;
  final _Contexto c;
  const _PantallaIntervencion(this.id, this.c);

  @override
  State<_PantallaIntervencion> createState() => _PantallaIntervencionState();
}

class _PantallaIntervencionState extends State<_PantallaIntervencion> {
  Libreta get l => widget.c.libreta!;

  void _punto(Intervencion i, int n, Punto p) {
    l.guardarPuntos(i.id, [
      for (final (k, x) in i.puntos.indexed) k == n ? p : x,
    ]);
    setState(() {});
  }

  Future<void> _notaDe(Intervencion i, int n) async {
    final t = await _pedirTexto(
      context,
      titulo: 'Qué encontré',
      ayuda: 'Lo que medí o lo que vi',
      viene: i.puntos[n].nota,
    );
    if (t != null) _punto(i, n, i.puntos[n].con(nota: t));
  }

  Future<void> _nota(Intervencion i) async {
    final t = await _pedirTexto(
      context,
      titulo: 'Nota',
      ayuda: 'Repuestos, marca, quién lo hizo, qué quedó pendiente…',
      viene: i.nota,
    );
    if (t == null) return;
    l.guardarNota(i.id, t);
    if (mounted) setState(() {});
  }

  Future<void> _terminar(Intervencion i) async {
    final faltan = i.puntos.length - i.mirados;
    final r = await _pedirCuando(
      context,
      titulo: 'Terminar',
      dice: faltan == 0
          ? 'Con los kilómetros se calcula cuándo toca de nuevo.'
          : 'Quedan $faltan sin mirar; se puede terminar igual.',
      odo: l.tablero().odo,
      conNota: 'Cómo quedó',
    );
    if (r == null) return;
    l.terminar(i.id, hecho: r.t, odo: r.odo, resultado: r.texto);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _borrar(Intervencion i) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('¿Borrarla de la libreta?'),
        content: Text('${i.titulo}\nSe borra con todo lo anotado.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(x).pop(false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(x).pop(true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    if (si != true || !mounted) return;
    Navigator.of(context).pop();
    l.borrar(i.id);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final i = l.porId(widget.id);
    if (i == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Ya no está en la libreta.')),
      );
    }
    final f = widget.c.guia.ficha(i.ficha);
    Widget boton(int n, Salio s, IconData icono, Color color, String dice) {
      final p = i.puntos[n], puesto = p.salio == s;
      return IconButton(
        tooltip: dice,
        isSelected: puesto,
        icon: Icon(icono, color: puesto ? color : t.colorScheme.outline),
        onPressed: i.abierta
            ? () => _punto(i, n, p.con(salio: puesto ? Salio.sinMirar : s))
            : null,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          i.abierta ? '${i.mirados} de ${i.puntos.length}' : _dia(i.hecho!),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (q) {
              if (q == 'borrar') {
                unawaited(_borrar(i));
              } else {
                l.reabrir(i.id);
                setState(() {});
              }
            },
            itemBuilder: (_) => [
              if (!i.abierta && i.puntos.isNotEmpty)
                const PopupMenuItem(value: 'abrir', child: Text('Reabrir')),
              const PopupMenuItem(value: 'borrar', child: Text('Borrar')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          Text(i.titulo, style: t.textTheme.titleLarge),
          if (i.odo != null) Text('${_km(i.odo!)} km en el tablero'),
          if (i.resultado.isNotEmpty) Text(i.resultado),
          if (f != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _abrir(context, _PantallaFicha(f, widget.c)),
                child: const Text('Ver la ficha'),
              ),
            ),
          for (final (n, p) in i.puntos.indexed) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('${n + 1}. ${p.que}'),
            ),
            if (p.nota.isNotEmpty) Text(p.nota, style: t.textTheme.titleSmall),
            Row(
              children: [
                boton(
                  n,
                  Salio.bien,
                  Icons.check_circle,
                  t.colorScheme.primary,
                  'Está bien',
                ),
                boton(
                  n,
                  Salio.mal,
                  Icons.cancel,
                  t.colorScheme.error,
                  'Está mal',
                ),
                if (i.abierta)
                  IconButton(
                    tooltip: 'Anotar',
                    icon: const Icon(Icons.edit_note),
                    onPressed: () => unawaited(_notaDe(i, n)),
                  ),
                const Spacer(),
                if (widget.c.guia.ficha(p.ficha) case final o?)
                  TextButton(
                    onPressed: () =>
                        _abrir(context, _PantallaFicha(o, widget.c)),
                    child: const Text('Cómo se mira'),
                  ),
              ],
            ),
          ],
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_note),
            title: Text(i.nota.isEmpty ? 'Agregar una nota' : i.nota),
            onTap: () => unawaited(_nota(i)),
          ),
          if (i.abierta)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.icon(
                icon: const Icon(Icons.done_all),
                label: const Text('Terminar'),
                onPressed: () => unawaited(_terminar(i)),
              ),
            ),
        ],
      ),
    );
  }
}

Future<String?> _pedirTexto(
  BuildContext context, {
  required String titulo,
  required String ayuda,
  String viene = '',
}) => showDialog<String>(
  context: context,
  builder: (_) => _DialogoDeTexto(titulo: titulo, ayuda: ayuda, viene: viene),
);

class _DialogoDeTexto extends StatefulWidget {
  final String titulo, ayuda, viene;
  const _DialogoDeTexto({
    required this.titulo,
    required this.ayuda,
    required this.viene,
  });

  @override
  State<_DialogoDeTexto> createState() => _DialogoDeTextoState();
}

class _DialogoDeTextoState extends State<_DialogoDeTexto> {
  late final _t = TextEditingController(text: widget.viene);

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.titulo),
    content: TextField(
      controller: _t,
      autofocus: true,
      minLines: 1,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(hintText: widget.ayuda, hintMaxLines: 3),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_t.text.trim()),
        child: const Text('Guardar'),
      ),
    ],
  );
}

typedef _Cuando = ({int t, double? odo, String texto});

Future<_Cuando?> _pedirCuando(
  BuildContext context, {
  required String titulo,
  required String dice,
  required double? odo,
  required String conNota,
}) => showDialog<_Cuando>(
  context: context,
  builder: (_) =>
      _DialogoDeCuando(titulo: titulo, dice: dice, odo: odo, conNota: conNota),
);

/// La fecha, los kilómetros del tablero y una nota.
class _DialogoDeCuando extends StatefulWidget {
  final String titulo, dice, conNota;
  final double? odo;
  const _DialogoDeCuando({
    required this.titulo,
    required this.dice,
    required this.odo,
    required this.conNota,
  });

  @override
  State<_DialogoDeCuando> createState() => _DialogoDeCuandoState();
}

class _DialogoDeCuandoState extends State<_DialogoDeCuando> {
  late final _odo = TextEditingController(
    text: widget.odo == null ? '' : '${widget.odo!.round()}',
  );
  final _nota = TextEditingController();
  DateTime _fecha = DateTime.now();
  String? _mal;

  @override
  void dispose() {
    _odo.dispose();
    _nota.dispose();
    super.dispose();
  }

  Future<void> _elegir() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2008),
      lastDate: DateTime.now(),
    );
    if (d != null) setState(() => _fecha = d);
  }

  void _guardar() {
    final s = _odo.text.trim(), n = _leerKm(s);
    if (s.isNotEmpty && (n == null || n <= 0)) {
      setState(() => _mal = 'Sólo el número, como lo marca el tablero');
      return;
    }
    Navigator.of(
      context,
    ).pop((t: _fecha.millisecondsSinceEpoch, odo: n, texto: _nota.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.titulo),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.dice),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.event),
          label: Text(_dia(_fecha.millisecondsSinceEpoch)),
          onPressed: () => unawaited(_elegir()),
        ),
        TextField(
          controller: _odo,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Kilómetros del tablero',
            helperText: 'Si no lo sabés, dejalo vacío',
            errorText: _mal,
          ),
        ),
        TextField(
          controller: _nota,
          minLines: 1,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: widget.conNota),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _guardar, child: const Text('Guardar')),
    ],
  );
}
