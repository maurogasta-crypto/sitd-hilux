import 'dart:async';

import '../../core/bitacora.dart';
import '../grabacion/grabacion.dart';
import 'compuerta.dart';
import 'regimen.dart';
import 'registro_audio.dart';
import 'tacometro.dart';

/// Lo que hay sonando en el teléfono, según el sistema.
typedef Ocupado = ({bool musica, bool llamada});

/// Escucha el micrófono durante un viaje y guarda una ventana cada tanto
/// (`sitd-37`, etapa E). Es el hermano de `ServicioVibracion`, con dos
/// diferencias que no son de forma:
///
///  - **Pasa por la compuerta** (`compuerta.dart`) antes de guardar: música,
///    llamada, velocidad, nivel. Lo que no pasa se cuenta por motivo.
///  - **GUARDA un segundo de cada [cadaCuantos]**: un viaje de cinco horas
///    con una ventana por segundo serían 18.000 filas y un reporte que no
///    entra en un documento. Una cada cinco segundos son 720 por hora.
///  - **Pero ESCUCHA todos los segundos para el tacómetro** (`sitd-39`):
///    hasta `sitd-38` procesaba sólo el que guardaba, y la pantalla mostraba
///    un número cada cinco segundos —cuando lo mostraba—. Ahora cada segundo
///    alimenta a [tacometro], que decide la marcha con las últimas escuchas
///    juntas; lo que se guarda en la base no cambia. Un segundo de FFT en el
///    Helio G85 son milisegundos.
///
/// **El micrófono está abierto sólo cuando sirve** (`sitd-68`): andando a más
/// de [kmhMinimoParaEscuchar], sin música ni llamada, o si alguien pidió una
/// grabación. Se cierra al minuto de dejar de servir, y EN EL ACTO con una
/// llamada. El 1-ene-2027 un viaje quedó abierto 22 horas con la camioneta
/// parada: eso no puede ser un micrófono abierto 22 horas.
///
/// El sonido no sale de la memoria —cada trozo se resume y se suelta— salvo
/// los 10 s de una grabación pedida (`sitd-55`, ver `grabacion.dart`).
class ServicioAudio {
  final RegistroDeAudio registro;

  /// Abre el micrófono: trozos de un segundo de PCM de 16 bits.
  final Stream<List<int>> Function() abrir;

  /// Pregunta si hay música o una llamada. Si no contesta, se toma como que
  /// sí: lo que no se sabe cuenta como «no escuchar».
  final Future<Ocupado> Function() ocupado;

  /// Seguir oyendo con la aplicación atrás (`Oido.kt`). Opcionales: sin esto,
  /// o si Android dice que no, se oye sólo con la aplicación a la vista.
  final Future<void> Function()? sostener;
  final Future<bool> Function()? sostenido;
  final Future<void> Function()? soltar;

  final double? Function() velocidadKmh;
  final int cadaCuantos;

  /// Las grabaciones de 10 s (`sitd-55`): cada segundo que se escucha pasa
  /// por acá, y junta sólo si hay una pedida. Opcional: sin él, nada cambia.
  final Grabador? grabador;
  final int Function() ahora;

  int guardadas = 0;
  final Map<MotivoAudio, int> descartes = {};

  /// La marcha que se oye y las RPM que da el GPS con ella (`sitd-39`).
  final Tacometro tacometro = Tacometro();

  /// Lo último que se escuchó con RPM (también sin marcha), para la pantalla.
  double? ultimaRpm;
  int? ultimaMarcha;
  int? ultimaRpmT;

  int? _viaje;
  int _trozos = 0;
  double? _kmhAnterior;
  StreamSubscription<List<int>>? _suscripcion;
  bool _ocupadoProcesando = false;

  /// Lo último que dijo el sistema de música y llamadas: una grabación se
  /// junta con cada trozo aunque el procesado esté ocupado, y no puede
  /// esperar la pregunta.
  Ocupado _ultimoOcupado = (musica: true, llamada: true);

  ServicioAudio({
    required this.registro,
    required this.abrir,
    required this.ocupado,
    required this.velocidadKmh,
    this.sostener,
    this.sostenido,
    this.soltar,
    this.cadaCuantos = 5,
    this.grabador,
    int Function()? reloj,
  }) : ahora = reloj ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Cada cuánto se mira si hay que abrir o cerrar.
  static const Duration cadaRevision = Duration(seconds: 5);

  /// Cuánto se lo deja abierto sin que sirva: un semáforo no lo cierra.
  static const int msSinServir = 60000;

  /// Cuántas veces puede fallar antes de dejarlo por este viaje.
  static const int fallasToleradas = 3;

  Timer? _revisor;
  bool _revisando = false;
  int _sirvioEn = 0;
  int _fallas = 0;
  int _segundosAbierto = 0;
  bool? _deFondo;
  String _porQueCerrado = 'espera a que andes';

  /// Si el micrófono está abierto en este momento.
  bool get escuchando => _suscripcion != null;

  void arrancar(int viaje) {
    if (_viaje != null) return;
    _viaje = viaje;
    _ultimoOcupado = (musica: true, llamada: true);
    grabador?.empezarViaje(viaje);
    tacometro.olvidar();
    guardadas = 0;
    descartes.clear();
    _fallas = 0;
    _segundosAbierto = 0;
    _deFondo = null;
    _porQueCerrado = 'espera a que andes';
    // Ahora y no al abrir el micrófono: Android lo concede sólo con la
    // aplicación a la vista, y al tocar «Empezar» lo está.
    unawaited(_intentar(sostener));
    _revisor = Timer.periodic(cadaRevision, (_) => revisar());
    unawaited(revisar());
  }

  static Future<void> _intentar(Future<void> Function()? f) async {
    try {
      await f?.call();
    } catch (_) {
      // Sin canal se oye igual que antes: con la aplicación a la vista.
    }
  }

  /// Abre el micrófono si sirve, lo cierra si dejó de servir.
  Future<void> revisar() async {
    final viaje = _viaje;
    if (viaje == null || _revisando) return;
    _revisando = true;
    try {
      Ocupado o;
      try {
        o = await ocupado();
      } catch (_) {
        o = (musica: true, llamada: true);
      }
      if (_viaje != viaje) return;
      _ultimoOcupado = o;
      final kmh = velocidadKmh();
      final anda = kmh != null && kmh >= kmhMinimoParaEscuchar;
      final pedida = grabador?.pedidaAMano ?? false;
      final t = ahora();
      if (!o.llamada && !o.musica && (anda || pedida)) {
        _sirvioEn = t;
        if (!escuchando) _abrir();
        return;
      }
      _porQueCerrado = o.llamada
          ? 'hay una llamada'
          : o.musica
          ? 'hay audio sonando'
          : 'espera a que andes';
      if (escuchando && (o.llamada || t - _sirvioEn >= msSinServir)) _cerrar();
    } finally {
      _revisando = false;
    }
  }

  void _abrir() {
    _trozos = 0;
    _kmhAnterior = null;
    try {
      _suscripcion = abrir().listen(_recibir, onError: _fallo);
    } catch (e) {
      _fallo(e);
      return;
    }
    if (_deFondo == null) unawaited(_anotarApertura());
  }

  /// Una vez por viaje: que se abrió, y si Android deja oír con la app atrás.
  Future<void> _anotarApertura() async {
    _deFondo = false;
    try {
      _deFondo = await sostenido?.call() ?? false;
    } catch (_) {}
    bitacora.anotar(
      Origen.sistema,
      'Micrófono abierto (guarda una ventana cada $cadaCuantos s). '
      '${_deFondo! ? 'Sigue con la aplicación atrás.' : 'Android no lo deja seguir con la aplicación atrás: oye sólo a la vista.'}',
    );
  }

  void _cerrar() {
    final s = _suscripcion;
    _suscripcion = null;
    unawaited(s?.cancel());
  }

  /// Un micrófono que falla no puede tirar abajo el viaje: lo que no se puede
  /// perder es la odometría. Se prueba de nuevo, pero no para siempre.
  void _fallo(Object e) {
    _cerrar();
    _fallas++;
    bitacora.anotar(Origen.sistema, 'El micrófono falló ($_fallas): $e');
    if (_fallas >= fallasToleradas) unawaited(detener());
  }

  /// Igual que la vibración: primero se sueltan los campos, después se espera.
  Future<void> detener() async {
    final s = _suscripcion;
    final habia = _viaje != null;
    _suscripcion = null;
    _viaje = null;
    _revisor?.cancel();
    _revisor = null;
    _porQueCerrado = 'apagado';
    grabador?.terminarViaje();
    // Hasta `sitd-67` los motivos vivían sólo en la pantalla: un viaje entero
    // sin sonido no dejó dicho por qué.
    if (habia) bitacora.anotar(Origen.sistema, 'Micrófono: $cuenta.');
    await s?.cancel();
    if (habia) await _intentar(soltar);
  }

  /// Qué pasó con el sonido del viaje, para la bitácora.
  String get cuenta {
    final d = descartes.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return 'abierto ${(_segundosAbierto / 60).round()} min, '
        '$guardadas ventanas guardadas'
        '${d.isEmpty ? '' : '; descartadas: ${d.map((e) => '${e.value} (${e.key.texto})').join(', ')}'}';
  }

  Future<void> _recibir(List<int> pcm) async {
    final viaje = _viaje;
    if (viaje == null) return;
    final kmh = velocidadKmh();
    final alEmpezar = _kmhAnterior;
    _kmhAnterior = kmh;
    _trozos++;
    _segundosAbierto++;
    final toca = (_trozos - 1) % cadaCuantos == 0;
    grabador?.trozo(
      pcm,
      t: ahora(),
      kmh: kmh,
      marcha: tacometro.marcha,
      musica: _ultimoOcupado.musica,
      llamada: _ultimoOcupado.llamada,
    );
    if (_ocupadoProcesando) return;
    _ocupadoProcesando = true;
    try {
      Ocupado o;
      try {
        o = await ocupado();
      } catch (_) {
        o = (musica: true, llamada: true);
      }
      _ultimoOcupado = o;
      final lectura = leerMotor(pcm, kmh: kmh);
      final t = ahora();
      // El tacómetro escucha todos los segundos, salvo con música o llamada:
      // lo que suena ahí no es el motor.
      if (!o.musica && !o.llamada && _viaje == viaje) {
        tacometro.escuchar(t, kmh, lectura.porMarcha);
      }
      if (!toca) return;
      final motivo = compuerta(
        musica: o.musica,
        llamada: o.llamada,
        kmh: kmh,
        kmhAlEmpezar: alEmpezar,
        nivelDb: lectura.nivelDb,
        saturadas: lectura.saturadas,
      );
      if (motivo != MotivoAudio.abre || _viaje != viaje) {
        descartes[motivo] = (descartes[motivo] ?? 0) + 1;
        return;
      }
      registro.guardar(viaje, VentanaAudio.de(lectura, t: t, kmh: kmh!));
      guardadas++;
      if (lectura.rpm != null) {
        ultimaRpm = lectura.rpm;
        ultimaMarcha = lectura.marcha;
        ultimaRpmT = t;
      }
    } finally {
      _ocupadoProcesando = false;
    }
  }

  /// En palabras, para la pantalla: por qué no se está escuchando.
  String get resumen {
    if (!escuchando) return 'micrófono cerrado: $_porQueCerrado';
    if (descartes.isEmpty && guardadas == 0) return 'escuchando';
    final peor = descartes.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final motivo = peor.isEmpty
        ? ''
        : ' · más que nada: ${peor.first.key.texto}';
    return '$guardadas guardadas$motivo';
  }
}
