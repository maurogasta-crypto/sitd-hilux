import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../features/calibracion/calibracion.dart';
import '../features/ecu/bloques.dart';
import '../features/ecu/buscar.dart';
import '../features/ecu/cargador.dart';
import '../features/ecu/codigos.dart';
import '../features/ecu/ecu_simulada.dart';
import '../features/ecu/fuente_ecu.dart';
import '../features/ecu/lectura.dart';
import '../features/ecu/placa.dart';
import '../features/ecu/puerto.dart';
import '../features/ecu/puerto_ble.dart';

/// La ECU desde el teléfono, con la placa por USB (`sitd-61`) o por Bluetooth
/// (`sitd-67`): si está enchufada va por el cable, y si no, por el aire.
///
/// Hace lo que antes pedía una computadora: cargarle el programa a la placa,
/// leer los cuatro inyectores, anotar todo lo que la ECU sabe contestar y
/// encontrar en qué dato viene una señal. Lo leído con la placa se guarda como
/// calibración `ecu`; lo simulado se dice y **no se guarda**: un número
/// inventado en la base es peor que ninguno.
class PantallaEcu extends StatefulWidget {
  /// Dónde se guarda. Sin él la pantalla sólo muestra.
  final RegistroDeCalibraciones? registro;

  /// Cómo llegar a la placa para leer: el cable o Bluetooth, lo que haya.
  final Future<PuertoSerie> Function() abrir;

  /// Cargarle el programa y vincular un teléfono: eso, sólo con el cable.
  final Future<PuertoSerie> Function() abrirCable;
  final Future<PuertoSerie> Function(String direccion) vincular;

  /// Que la pantalla no se apague mientras trabaja. El banco pone otra.
  final Future<void> Function({required bool enable}) prender;

  /// Abre la guía buscando un código. Sin él, el código se muestra y ya.
  final void Function(BuildContext context, String codigo)? alTocarCodigo;

  const PantallaEcu({
    super.key,
    this.registro,
    this.alTocarCodigo,
    this.abrir = abrirLaPlaca,
    this.abrirCable = PuertoUsb.abrir,
    this.vincular = PuertoBle.vincular,
    this.prender = WakelockPlus.toggle,
  });

  @override
  State<PantallaEcu> createState() => _PantallaEcuState();
}

class _PantallaEcuState extends State<PantallaEcu> {
  static const _vueltas = 10;

  /// Lo que está haciendo, o `null` si está libre.
  String? _haciendo;
  double? _parte;
  String? _mensaje;
  bool _ofrecerCarga = false;

  LecturaDeEcu? _lectura;
  bool _simulada = false;
  List<Cambio>? _cambios;
  CodigosDeFalla? _codigos;
  final _senal = TextEditingController(text: 'el freno');

  @override
  void dispose() {
    _senal.dispose();
    super.dispose();
  }

  void _va(String que, [double? parte]) {
    if (mounted) {
      setState(() {
        _haciendo = que;
        _parte = parte;
      });
    }
  }

  /// Una cosa por vez, con la pantalla prendida y los errores en castellano.
  Future<void> _hacer(String que, Future<String?> Function() trabajo) async {
    if (_haciendo != null) return;
    setState(() {
      _haciendo = que;
      _parte = null;
      _mensaje = null;
      _ofrecerCarga = false;
      _lectura = null;
      _simulada = false;
      _cambios = null;
      _codigos = null;
    });
    _pantallaPrendida(true);
    String? dice;
    try {
      dice = await trabajo();
    } on FallaDePuerto catch (e) {
      dice = e.dice;
    } on Exception catch (e) {
      dice = 'No salió: $e';
    }
    _pantallaPrendida(false);
    if (mounted) {
      setState(() {
        _haciendo = null;
        _mensaje = dice;
      });
    }
  }

  /// No se espera: si el teléfono no contesta, la lectura sigue igual.
  void _pantallaPrendida(bool si) =>
      unawaited(widget.prender(enable: si).catchError((Object _) {}));

  /// Abre la placa y corre [trabajo] con la ECU ya conectada.
  Future<String?> _conLaEcu(
    Future<String?> Function(FuenteDeEcu ecu) trabajo,
  ) async {
    _va('Buscando la placa…');
    final placa = await Placa.encontrar(widget.abrir);
    try {
      if (!placa.lista) {
        if (!placa.porCable) {
          return placa.programa == null
              ? 'La placa está ocupada. Esperá un momento y probá otra vez.'
              : 'La placa tiene un programa de otra versión '
                    '(${placa.programa}). Enchufala con el cable para '
                    'cargarle el nuevo.';
        }
        _ofrecerCarga = true;
        return placa.programa == null
            ? 'La placa está enchufada y no tiene nuestro programa.'
            : 'La placa tiene un programa de otra versión '
                  '(${placa.programa}).';
      }
      _va('Saludando a la ECU… puede tardar un minuto');
      final dice = await trabajo(placa.ecu);
      // Sin esto, un corte se leería como que la ECU no contesta.
      return placa.canal.cortado
          ? 'Se cortó la conexión con la placa en el medio. Mirá que tenga '
                'corriente y probá otra vez.'
          : dice;
    } finally {
      await placa.cerrar();
    }
  }

  static const _nadie =
      'La ECU no contestó a ninguno de los saludos. Mirá que el contacto esté '
      'puesto y el conector bien metido.';

  void _guardar(int inicio, Map<String, dynamic> datos) {
    widget.registro?.guardar(
      Calibracion(
        tipo: 'ecu',
        inicio: inicio,
        fin: DateTime.now().millisecondsSinceEpoch,
        datos: datos,
      ),
    );
  }

  Iterable<Map<String, dynamic>> get _guardadas =>
      (widget.registro?.ultimas(tipo: 'ecu') ?? const []).map((c) => c.datos);

  /// La escala que se comprobó con el motor apagado, si ya se comprobó.
  bool? get _escala {
    for (final d in _guardadas) {
      if (d['escala'] is bool) return d['escala'] as bool;
    }
    return null;
  }

  Future<String?> _leer(FuenteDeEcu ecu, {required bool simulada}) async {
    final inicio = DateTime.now().millisecondsSinceEpoch;
    final l = await leerInyectores(
      ecu,
      vueltas: _vueltas,
      alAvanzar: (n) => _va('Leyendo $n de $_vueltas…', n / _vueltas),
    );
    if (l == null) return _nadie;
    // Con el motor apagado los cuatro tienen que andar cerca de cero: es la
    // única forma de saber si esta ECU usa la escala de sus parientes.
    final apagado = l.valores[Dato.rpm] == 0;
    final escala = apagado
        ? escalaDeLaCorreccion(l.crudosDeLaCorreccion)
        : null;
    if (!simulada) {
      _guardar(inicio, {'que': 'inyectores', ...l.aMapa(), 'escala': ?escala});
    }
    _lectura = l;
    _simulada = simulada;
    if (!apagado) return null;
    return switch (escala) {
      true =>
        'Motor apagado y los cuatro cerca de cero: la escala está comprobada. '
            'Ahora arrancalo, dejalo calentar y leé de nuevo.',
      false =>
        'Motor apagado y los cuatro lejos de cero: esta ECU usa otra escala. '
            'Quedó guardado para corregir la cuenta.',
      null => 'Motor apagado: esta lectura no alcanza para saber la escala.',
    };
  }

  Future<String?> _leerCodigos(FuenteDeEcu ecu, {bool simulada = false}) async {
    final inicio = DateTime.now().millisecondsSinceEpoch;
    if (await ecu.conectar() == null) return _nadie;
    _va('Preguntando por los códigos de falla…');
    final c = await leerCodigos(ecu);
    if (!simulada) _guardar(inicio, {'que': 'codigos', ...c.aMapa()});
    if (c.callada) {
      return 'La ECU no contestó a esa pregunta. Los códigos también se leen '
          'sin aparato: está en la guía, en «Paso a paso».';
    }
    _codigos = c;
    _simulada = simulada;
    return c.guardados.isEmpty && c.pendientes.isEmpty
        ? 'La ECU no tiene ningún código guardado.'
        : null;
  }

  Future<Map<String, String>> _relevar(FuenteDeEcu ecu) async {
    final inicio = DateTime.now().millisecondsSinceEpoch;
    final todo = await relevar(
      ecu,
      alAvanzar: (n) => _va('Anotando lo que sabe la ECU… $n pedidos'),
    );
    if (todo.isNotEmpty) {
      _guardar(inicio, {'que': 'relevamiento', 'respuestas': todo});
    }
    return todo;
  }

  Future<String?> _anotarTodo(FuenteDeEcu ecu) async {
    if (await ecu.conectar() == null) return _nadie;
    final todo = await _relevar(ecu);
    return 'La ECU contestó ${todo.length} pedidos. Quedaron guardados.';
  }

  Future<String?> _buscar(FuenteDeEcu ecu) async {
    if (await ecu.conectar() == null) return _nadie;
    final inicio = DateTime.now().millisecondsSinceEpoch;
    final que = _senal.text.trim();
    Map<String, String>? sabe;
    for (final d in _guardadas) {
      final r = d['respuestas'];
      if (r is Map) {
        sabe = r.map((k, v) => MapEntry('$k', '$v'));
        break;
      }
    }
    final pedidos = pedidosEnVivo(sabe ?? await _relevar(ecu));
    _va('Leyendo todo, sin tocar nada…');
    final antes = await fotos(ecu, pedidos);
    if (!await _avisar('Ahora poné o pisá $que, y dejalo así.')) return null;
    _va('Leyendo todo con $que puesto. No lo sueltes…');
    final puesto = await fotos(ecu, pedidos);
    if (!await _avisar('Ya podés soltar $que.')) return null;
    _va('Leyendo todo otra vez…');
    final despues = await fotos(ecu, pedidos);
    final c = _cambios = queCambio(antes, puesto, despues);
    _guardar(inicio, {
      'que': 'senal',
      'senal': que,
      'cambios': [for (final x in c) x.aMapa()],
    });
    return c.isEmpty
        ? 'Nada cambió con $que. O la ECU no lo muestra, o no llegó a estar '
              'puesto toda la lectura.'
        : 'Esto cambió con $que y volvió al soltarlo:';
  }

  Future<bool> _avisar(String que, {String listo = 'Listo'}) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            content: Text(que),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Dejar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(listo),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<String?> _cargar() async {
    _va('Bajando el programa…');
    final dir = await getApplicationDocumentsDirectory();
    final programa = await traerPrograma(File(p.join(dir.path, 'placa.bin')));
    _va('Buscando la placa…');
    final puerto = await widget.abrirCable();
    try {
      await Cargador(
        puerto,
      ).cargar(programa, alAvanzar: (x) => _va('Cargando… no desenchufes', x));
      _va('Comprobando que arranque…');
      // Sin cerrar el canal: cerrarlo cierra el puerto, y eso es del finally.
      final sello = await quePrograma(CanalPorPuerto(puerto));
      return sello == null
          ? 'Se cargó bien, pero la placa no dijo nada al arrancar. '
                'Desenchufala, enchufala y probá leer.'
          : 'Listo: la placa tiene $sello.';
    } finally {
      await puerto.cerrar();
    }
  }

  Future<String?> _vincular() async {
    _va('Buscando la placa por el cable…');
    final placa = await Placa.encontrar(widget.abrirCable);
    try {
      if (!placa.lista) {
        _ofrecerCarga = true;
        return 'Primero hay que cargarle el programa nuevo a la placa.';
      }
      final para = await pedirClave(placa.canal);
      if (para == null) {
        return 'La placa arrancó sin Bluetooth. Desenchufala, enchufala de '
            'nuevo y probá otra vez.';
      }
      if (!await _avisar(
        'La clave es ${para.clave}.\n\nAndroid te la va a pedir en un cartel '
        'o en un aviso de arriba. También queda copiada, para pegarla. No '
        'desenchufes la placa.',
        listo: 'Seguir',
      )) {
        return null;
      }
      await Clipboard.setData(ClipboardData(text: para.clave));
      _va('Vinculando… la clave es ${para.clave}');
      final aire = CanalPorPuerto(await widget.vincular(para.direccion));
      try {
        final sello = await quePrograma(aire);
        return sello == null
            ? 'Quedó vinculada, pero no contestó por Bluetooth. Probá leer sin '
                  'el cable.'
            : 'Listo: este teléfono ya le habla a la placa sin cable. Podés '
                  'desenchufarla.';
      } finally {
        await aire.cerrar();
      }
    } finally {
      await placa.cerrar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final libre = _haciendo == null;
    final l = _lectura;
    return PopScope(
      // Irse a mitad de una carga deja la placa sin programa.
      canPop: libre,
      child: Scaffold(
        appBar: AppBar(title: const Text('Leer la ECU')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Text(
              'La ECU le agrega o le saca combustible a cada cilindro para que '
              'el motor gire parejo. Ese número dice cuál rinde distinto, y el '
              'manual le pone límites: de -3 a 3 mm³.',
              style: t.bodyMedium,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: libre
                  ? () => _hacer(
                      'Leyendo…',
                      () => _conLaEcu((e) => _leer(e, simulada: false)),
                    )
                  : null,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Leer los cuatro inyectores'),
            ),
            const SizedBox(height: 4),
            FilledButton.tonalIcon(
              onPressed: libre
                  ? () => _hacer('Leyendo…', () => _conLaEcu(_leerCodigos))
                  : null,
              icon: const Icon(Icons.warning_amber),
              label: const Text('Leer los códigos de falla'),
            ),
            if (!libre) ...[
              const SizedBox(height: 16),
              Text(_haciendo!),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _parte),
            ],
            if (_mensaje != null) ...[
              const SizedBox(height: 16),
              Text(_mensaje!, style: t.titleSmall),
            ],
            if (_ofrecerCarga) ...[
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: libre ? () => _hacer('Cargando…', _cargar) : null,
                icon: const Icon(Icons.download),
                label: const Text('Cargarle el programa'),
              ),
            ],
            if (l != null) ..._resultado(l, t),
            if (_codigos case final x?) ..._losCodigos(x, t),
            for (final x in _cambios ?? const <Cambio>[]) Text('• $x'),
            const SizedBox(height: 24),
            const Divider(),
            Text('La placa', style: t.titleMedium),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: libre ? () => _hacer('Cargando…', _cargar) : null,
              icon: const Icon(Icons.download),
              label: const Text('Cargar el programa a la placa'),
            ),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              onPressed: libre ? () => _hacer('Vinculando…', _vincular) : null,
              icon: const Icon(Icons.bluetooth),
              label: const Text('Vincular con este teléfono'),
            ),
            Text(
              'Una vez por teléfono, con el cable. Después la placa queda fija '
              'en la camioneta y se lee sin cable.',
              style: t.bodySmall,
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: libre
                  ? () => _hacer('Anotando…', () => _conLaEcu(_anotarTodo))
                  : null,
              icon: const Icon(Icons.list_alt),
              label: const Text('Anotar todo lo que sabe la ECU'),
            ),
            const SizedBox(height: 16),
            Text('Encontrar una señal', style: t.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Lee todo con la cosa suelta, puesta y suelta otra vez, y dice '
              'qué dato la siguió. Con el contacto puesto y el motor apagado.',
              style: t.bodySmall,
            ),
            TextField(
              controller: _senal,
              enabled: libre,
              decoration: const InputDecoration(
                labelText: 'Qué: el freno, el acelerador, el aire…',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: libre
                  ? () => _hacer('Buscando…', () => _conLaEcu(_buscar))
                  : null,
              icon: const Icon(Icons.search),
              label: const Text('Buscarla'),
            ),
            const SizedBox(height: 16),
            const Divider(),
            TextButton(
              onPressed: libre
                  ? () => _hacer('Leyendo…', () async {
                      final ecu = EcuSimulada();
                      try {
                        final dice = await _leer(ecu, simulada: true);
                        await _leerCodigos(ecu, simulada: true);
                        return dice;
                      } finally {
                        await ecu.cerrar();
                      }
                    })
                  : null,
              child: const Text('Probar con una ECU simulada'),
            ),
            Text(
              'La placa sólo lee: ni ella ni la app pueden mandarle una orden '
              'al motor.',
              style: t.bodySmall?.copyWith(color: c.outline),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _losCodigos(CodigosDeFalla x, TextTheme t) => [
    const SizedBox(height: 16),
    for (final (titulo, l) in [
      ('Códigos guardados', x.guardados),
      ('Vistos una vez, esperando repetirse', x.pendientes),
    ])
      if (l.isNotEmpty) ...[
        Text(titulo, style: t.titleSmall),
        for (final c in l)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.warning_amber),
            title: Text(c),
            subtitle: widget.alTocarCodigo == null
                ? null
                : const Text('Ver qué es y cómo se revisa'),
            onTap: widget.alTocarCodigo == null
                ? null
                : () => widget.alTocarCodigo!(context, c),
          ),
      ],
    if (x.sinComprobar && x.guardados.isNotEmpty)
      Text(
        'La ECU contestó en el idioma propio de Toyota y esa cuenta todavía no '
        'está comprobada en esta camioneta: confirmalos con los parpadeos.',
        style: t.bodySmall,
      ),
  ];

  List<Widget> _resultado(LecturaDeEcu l, TextTheme t) {
    final v = juzgar(l, escala: _simulada ? true : _escala);
    return [
      if (_simulada)
        Card(
          color: Theme.of(context).colorScheme.tertiaryContainer,
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'SIMULADA: son números inventados, para ver cómo es. No se '
              'guardan.',
            ),
          ),
        ),
      const SizedBox(height: 16),
      for (var i = 0; i < 4; i++)
        if (l.valores[correcciones[i]] != null)
          _Cilindro(
            numero: i + 1,
            valor: l.valores[correcciones[i]]!,
            revisar: v.aRevisar.contains(i + 1),
          ),
      const SizedBox(height: 12),
      for (final d in Dato.values.where((d) => !correcciones.contains(d)))
        if (l.valores[d] != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(child: Text(d.nombre)),
                Text(
                  '${_coma(l.valores[d]!, d.decimales)} ${d.unidad}',
                  style: t.titleSmall,
                ),
              ],
            ),
          ),
      const SizedBox(height: 12),
      for (final x in v.vale ? v.dice : v.porQueNo)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(x)),
      const SizedBox(height: 8),
      Text(
        'Contestó al saludo ${l.arranque.numero}: ${l.arranque.nombre}.',
        style: t.bodySmall,
      ),
    ];
  }
}

String _coma(double x, int decimales) =>
    x.toStringAsFixed(decimales).replaceAll('.', ',');

/// Un cilindro con su barra: el centro es cero y las marcas son los límites.
class _Cilindro extends StatelessWidget {
  final int numero;
  final double valor;
  final bool revisar;

  const _Cilindro({
    required this.numero,
    required this.valor,
    required this.revisar,
  });

  static const _tope = 6.0;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = revisar ? c.error : c.primary;
    double x(double mm) => (mm.clamp(-_tope, _tope) / _tope + 1) / 2;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 86, child: Text('Cilindro $numero')),
          Expanded(
            child: SizedBox(
              height: 18,
              child: LayoutBuilder(
                builder: (context, m) {
                  final a = m.maxWidth;
                  final desde = x(valor < 0 ? valor : 0) * a;
                  final hasta = x(valor < 0 ? 0 : valor) * a;
                  Widget marca(double mm) => Positioned(
                    left: x(mm) * a - 0.5,
                    top: 0,
                    bottom: 0,
                    child: ColoredBox(
                      color: c.outline,
                      child: const SizedBox(width: 1),
                    ),
                  );
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(color: c.surfaceContainerHighest),
                      ),
                      Positioned(
                        left: desde,
                        width: hasta - desde,
                        top: 4,
                        bottom: 4,
                        child: ColoredBox(color: color),
                      ),
                      marca(-correccionMaxima),
                      marca(0),
                      marca(correccionMaxima),
                    ],
                  );
                },
              ),
            ),
          ),
          SizedBox(
            width: 92,
            child: Text(
              '${valor > 0 ? '+' : ''}${_coma(valor, 1)} mm³',
              textAlign: TextAlign.end,
              style: TextStyle(color: revisar ? c.error : null),
            ),
          ),
        ],
      ),
    );
  }
}
