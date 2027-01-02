import 'package:sqlite3/sqlite3.dart';

import '../../core/aparato.dart';
import '../../core/db/base.dart';
import 'integrador.dart';
import 'muestra.dart';
import 'validacion_odometro.dart';

/// Un viaje, tal como quedó guardado.
///
/// `metros` y `metrosHaversine` son un **derivado guardado**, que es la
/// excepción a la regla del proyecto, y conviene que se sepa por qué: son la
/// única forma de listar cien viajes sin releer un millón de puntos. La
/// autoridad sigue siendo `puntos`: [RegistroDeViajes.recalcular] los vuelve a
/// sacar de ahí y pisa estos dos, y si mañana mejora el filtro se recalculan
/// todos los viajes viejos. Un derivado se vuelve a calcular; una muestra
/// perdida, no.
class Viaje {
  final int id;
  final int inicio;
  final int? fin;
  final double metros;
  final double metrosHaversine;
  final int cortes;
  final double? odoTableroIni;
  final double? odoTableroFin;
  final String? notas;

  /// En qué teléfono se midió («Xiaomi Redmi Note 9», `sitd-44`). `null` en
  /// los viajes de antes de esa tanda: no se sabe.
  final String? telefono;

  /// Cuántas muestras crudas tiene guardadas. Un viaje con **cero** no es un
  /// viaje de cero kilómetros: es uno donde el GPS nunca entregó nada, y en la
  /// lista se lee distinto.
  final int muestras;

  /// Cuántas posiciones se descartaron, cuántas llegaron sin velocidad, con
  /// qué error típico y por qué motivos.
  ///
  /// **Sin esto, un viaje que no registró nada es una fila vacía sin
  /// explicación.** Es la diferencia entre poder diagnosticarlo un mes después
  /// y tener que salir a repetirlo.
  final int descartadas;
  final int sinDoppler;
  final double? precisionDescartada;
  final Map<String, int> motivos;

  const Viaje({
    required this.id,
    required this.inicio,
    required this.metros,
    required this.metrosHaversine,
    required this.cortes,
    this.muestras = 0,
    this.descartadas = 0,
    this.sinDoppler = 0,
    this.precisionDescartada,
    this.motivos = const {},
    this.fin,
    this.odoTableroIni,
    this.odoTableroFin,
    this.notas,
    this.telefono,
  });

  bool get enMarcha => fin == null;
  bool get sinMuestras => muestras == 0;
  double get kilometros => metros / 1000.0;

  /// Duración en milisegundos contra [ahora] si el viaje sigue abierto.
  int duracionMs(int ahora) => (fin ?? ahora) - inicio;
}

/// Todo lo que la odometría escribe y lee de la base.
///
/// Está separado del servicio a propósito: el servicio decide *cuándo* se
/// guarda algo y esto sabe *cómo*. Así el banco de pruebas puede ejercitar la
/// base entera —con `:memory:`— sin GPS, sin permisos y sin teléfono.
class RegistroDeViajes {
  final Base base;

  RegistroDeViajes(this.base);

  /// Se prepara una sola vez: a 1 Hz esto se ejecuta una vez por segundo
  /// durante horas, y volver a compilar el SQL en cada punto es trabajo
  /// regalado.
  late final PreparedStatement _insertarPunto = base.db.prepare(
    'INSERT INTO puntos (viaje, t, lat, lon, alt, velocidad, precision_m, '
    'precision_vel) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
  );

  /// Abre un viaje y devuelve su identificador.
  ///
  /// [telefono] es el del aparato que lo MIDE: el servicio pasa el de este
  /// teléfono, y un viaje bajado de la nube, el que trajo en su ficha.
  int abrir({required int inicio, double? odoTablero, String? telefono}) {
    base.db.execute(
      'INSERT INTO viajes (inicio, odo_tablero_ini, telefono) VALUES (?, ?, ?)',
      [inicio, odoTablero, telefono],
    );
    return base.db.lastInsertRowId;
  }

  /// Guarda una muestra cruda. **Se guardan todas las aceptadas, uno por uno.**
  ///
  /// Se evaluó juntarlas de a diez para ahorrar escrituras y no vale la pena:
  /// en modo WAL con `synchronous = NORMAL` un INSERT por segundo no se nota,
  /// y el precio de juntarlas es perder hasta diez segundos de recorrido si el
  /// sistema mata la aplicación — que es exactamente lo que hace MIUI.
  void guardarPunto(int viaje, Muestra m) {
    _insertarPunto.execute([
      viaje,
      m.t,
      m.lat,
      m.lon,
      m.alt,
      m.velocidad,
      m.precision,
      m.precisionVel,
    ]);
  }

  /// Vuelca el estado de la odometría sobre la fila del viaje, con su
  /// diagnóstico al lado.
  void actualizar(int viaje, ResultadoOdometria r, {int sinDoppler = 0}) {
    base.db.execute(
      'UPDATE viajes SET metros = ?, metros_haversine = ?, cortes = ?, '
      'descartadas = ?, sin_doppler = ?, precision_descartada = ?, '
      'motivos = ? WHERE id = ?',
      [
        r.metros,
        r.metrosHaversine,
        r.cortes,
        r.muestrasDescartadas,
        sinDoppler,
        r.precisionTipicaDescartada > 0 ? r.precisionTipicaDescartada : null,
        r.descartes.entries.map((e) => '${e.key.name}=${e.value}').join(','),
        viaje,
      ],
    );
  }

  /// Cierra el viaje. Con [odometria] además deja escrito el total.
  void cerrar(
    int viaje, {
    required int fin,
    ResultadoOdometria? odometria,
    double? odoTablero,
    int sinDoppler = 0,
  }) {
    if (odometria != null) {
      actualizar(viaje, odometria, sinDoppler: sinDoppler);
    }
    base.db.execute(
      'UPDATE viajes SET fin = ?, odo_tablero_fin = COALESCE(?, odo_tablero_fin) '
      'WHERE id = ?',
      [fin, odoTablero, viaje],
    );
  }

  /// Borra un viaje entero —sus puntos, vibraciones, audio y subida van con
  /// él, por `ON DELETE CASCADE`—. Lo usa el viaje que abrió el cargador y en
  /// el que la camioneta no se movió (`sitd-40`): ése no es un viaje, es un
  /// teléfono que se cargó en casa. Una persona borra por [borrarCerrado].
  void borrar(int viaje) =>
      base.db.execute('DELETE FROM viajes WHERE id = ?', [viaje]);

  /// Borra un viaje CERRADO, a pedido de una persona (`sitd-41`): «Borrar
  /// este viaje» en ⋮ → Estado. Devuelve `false` sin tocar nada si el viaje
  /// no existe o sigue abierto — el que está midiendo no se borra desde una
  /// lista, porque el servicio lo sigue escribiendo y la fila volvería a
  /// aparecer a medias. Se lleva todo lo suyo por la cascada, también su
  /// lugar en la cola de subida: lo que no subió, ya no sube.
  bool borrarCerrado(int viaje) {
    final v = porId(viaje);
    if (v == null || v.enMarcha) return false;
    borrar(viaje);
    return true;
  }

  /// El viaje que quedó sin cerrar, si hay alguno.
  ///
  /// **Esto es la recuperación después de una muerte súbita.** Si el sistema
  /// mató la aplicación en medio de un viaje —y MIUI lo hace—, al volver a
  /// abrir queda una fila con `fin` en nulo y sus puntos guardados. No se
  /// pierde nada: se retoma ese viaje y se sigue.

  /// Cierra los viajes de OTRO teléfono que entraron sin terminar, en su
  /// último punto. Devuelve cuáles (`sitd-69`).
  ///
  /// El 2-ene-2027 el Redmi mostraba «En pausa» un viaje del Note 9 del 26 de
  /// octubre: la copia se había hecho a mitad de camino, y al sumarla entró
  /// abierto. «Seguir» le habría pegado los puntos de hoy.
  ///
  /// Un cierre muy posterior al último punto también se corrige: es alguien
  /// que tocó «Terminar» acá, meses después.
  List<int> cerrarAjenos() {
    final este = base.leerAjuste(claveDelTelefono);
    if (este == null || este.isEmpty) return const [];
    final ajenos = base.db.select(
      'SELECT id, ultimo FROM (SELECT id, fin, COALESCE('
      '(SELECT MAX(t) FROM puntos WHERE viaje = viajes.id), inicio) AS ultimo '
      'FROM viajes WHERE telefono IS NOT NULL AND telefono <> ?) '
      'WHERE fin IS NULL OR fin > ultimo + 86400000',
      [este],
    );
    for (final f in ajenos) {
      base.db.execute('UPDATE viajes SET fin = ? WHERE id = ?', [
        f['ultimo'],
        f['id'],
      ]);
    }
    return [for (final f in ajenos) f['id'] as int];
  }

  /// Los metros que midió el GPS en los viajes que empezaron desde [t]
  /// (`sitd-51`: lo andado desde el último tanque lleno).
  double metrosDesde(int t) {
    final f = base.db.select(
      'SELECT COALESCE(SUM(metros), 0) AS m FROM viajes WHERE inicio >= ?',
      [t],
    );
    return (f.first['m'] as num).toDouble();
  }

  /// Lo que marcó el tablero al empezar y al terminar cada viaje desde [t]
  /// (`sitd-52`): las lecturas que se anotaron fuera de una carga.
  List<({int t, double odo})> lecturasDeTableroDesde(int t) => [
    for (final f in base.db.select(
      'SELECT inicio, fin, odo_tablero_ini, odo_tablero_fin FROM viajes '
      'WHERE inicio >= ?',
      [t],
    )) ...[
      if (f['odo_tablero_ini'] != null)
        (t: f['inicio'] as int, odo: (f['odo_tablero_ini'] as num).toDouble()),
      if (f['odo_tablero_fin'] != null && f['fin'] != null)
        (t: f['fin'] as int, odo: (f['odo_tablero_fin'] as num).toDouble()),
    ],
  ];

  ///
  /// Uno que midió OTRO teléfono no cuenta: ver [cerrarAjenos].
  Viaje? get abierto {
    final f = base.db.select(
      '$_seleccion WHERE fin IS NULL ORDER BY inicio DESC LIMIT 1',
    );
    return f.isEmpty ? null : _aViaje(f.first);
  }

  Viaje? porId(int id) {
    final f = base.db.select('$_seleccion WHERE id = ?', [id]);
    return f.isEmpty ? null : _aViaje(f.first);
  }

  List<Viaje> ultimos([int cuantos = 20]) => base.db
      .select('$_seleccion ORDER BY inicio DESC LIMIT ?', [cuantos])
      .map(_aViaje)
      .toList();

  /// Las tres consultas de viajes salen de acá, con la cuenta de muestras al
  /// lado. La subconsulta usa el índice `idx_puntos_viaje`, así que listar
  /// veinte viajes no cuesta veinte recorridas de la tabla de puntos.
  static const String _seleccion =
      'SELECT *, (SELECT COUNT(*) FROM puntos WHERE puntos.viaje = viajes.id) '
      'AS muestras FROM viajes';

  /// Las muestras crudas de un viaje, en orden.
  List<Muestra> puntosDe(int viaje) => base.db
      .select('SELECT * FROM puntos WHERE viaje = ? ORDER BY t', [viaje])
      .map(
        (f) => Muestra(
          t: f['t'] as int,
          lat: f['lat'] as double,
          lon: f['lon'] as double,
          alt: f['alt'] as double?,
          velocidad: f['velocidad'] as double,
          precision: f['precision_m'] as double,
          precisionVel: f['precision_vel'] as double?,
        ),
      )
      .toList();

  /// Recalcula un viaje desde sus muestras crudas y pisa lo guardado.
  ///
  /// Es la razón por la que las muestras se guardan enteras: el día que cambie
  /// un umbral de [CriteriosGps] o mejore el filtro, los viajes viejos se
  /// vuelven a calcular sin haber perdido nada.
  ResultadoOdometria recalcular(
    int viaje, {
    CriteriosGps criterios = const CriteriosGps(),
  }) {
    final r = integrar(puntosDe(viaje), criterios: criterios);
    actualizar(viaje, r);
    return r;
  }

  /// Los pares (odómetro, GPS) con los que se aprende el factor de neumáticos.
  ///
  /// **Salen de los viajes, no de las cargas de combustible**, y la diferencia
  /// no es de comodidad. Entre dos cargas puede haber kilómetros que el GPS no
  /// vio —la aplicación cerrada, un viaje que nadie empezó— y esos kilómetros
  /// faltantes harían que el factor saliera más chico de lo que es, sin que
  /// nada avise. Un viaje, en cambio, tiene las dos medidas del MISMO tramo:
  /// el GPS lo midió entero y el odómetro se anotó al empezar y al terminar.
  ///
  /// Sólo entran los tramos largos: `factorRobusto` descarta los de menos de
  /// 20 km, porque el odómetro del tablero avanza de a 1 km y en un tramo
  /// corto el error de leerlo domina sobre lo que se quiere medir.
  ///
  /// **Y desde `sitd-22` tampoco entra un viaje que el GPS no midió entero**,
  /// aunque sus dos odómetros estén bien. Lo marcó Mauro sobre el viaje del
  /// 2026-09-20: «se puede desestimar ese valor porque no había comenzado a
  /// medir desde el inicio». Si faltan kilómetros del lado del GPS, el factor
  /// sale más chico y NADA avisa — que es la peor forma de equivocarse. El
  /// criterio está en `sirveParaCalibrar`, con su número justificado.
  ///
  /// Sale de `_seleccion` y no de una consulta propia, y **no es un detalle de
  /// estilo**: `muestras` NO es una columna de `viajes`, es una subconsulta
  /// sobre `puntos` que este archivo define en un solo lugar. Escribirla de
  /// nuevo acá fue exactamente el error de la primera versión de `sitd-22` —
  /// pedía una columna inexistente, y eso no lo ve ni el analizador ni el
  /// formateador porque vive adentro de una cadena. Lo agarró el banco.
  List<ParCalibracion> paresDeCalibracion() => base.db
      .select(
        '$_seleccion WHERE fin IS NOT NULL AND odo_tablero_ini IS NOT NULL '
        'AND odo_tablero_fin IS NOT NULL AND odo_tablero_fin > odo_tablero_ini',
      )
      .where(
        (f) => sirveParaCalibrar(
          cortes: (f['cortes'] as num?)?.toInt() ?? 0,
          segundosDelViaje:
              (((f['fin'] as num).toInt() - (f['inicio'] as num).toInt()) /
                      1000)
                  .round(),
          muestras: (f['muestras'] as num?)?.toInt() ?? 0,
        ),
      )
      .map(
        (f) => ParCalibracion(
          kmTablero:
              (f['odo_tablero_fin'] as num).toDouble() -
              (f['odo_tablero_ini'] as num).toDouble(),
          kmGps: (f['metros'] as num).toDouble() / 1000.0,
        ),
      )
      .toList();

  void cerrarRecursos() => _insertarPunto.close();

  /// `precisionMala=12,relojParaAtras=1` → `{precisionMala: 12, ...}`.
  static Map<String, int> _motivos(String? texto) {
    if (texto == null || texto.isEmpty) return const {};
    final salida = <String, int>{};
    for (final parte in texto.split(',')) {
      final i = parte.indexOf('=');
      if (i <= 0) continue;
      final n = int.tryParse(parte.substring(i + 1));
      if (n != null) salida[parte.substring(0, i)] = n;
    }
    return salida;
  }

  static Viaje _aViaje(Row f) => Viaje(
    id: f['id'] as int,
    inicio: f['inicio'] as int,
    fin: f['fin'] as int?,
    metros: (f['metros'] as num).toDouble(),
    metrosHaversine: (f['metros_haversine'] as num).toDouble(),
    cortes: f['cortes'] as int,
    muestras: f['muestras'] as int,
    descartadas: f['descartadas'] as int? ?? 0,
    sinDoppler: f['sin_doppler'] as int? ?? 0,
    precisionDescartada: (f['precision_descartada'] as num?)?.toDouble(),
    motivos: _motivos(f['motivos'] as String?),
    odoTableroIni: (f['odo_tablero_ini'] as num?)?.toDouble(),
    odoTableroFin: (f['odo_tablero_fin'] as num?)?.toDouble(),
    notas: f['notas'] as String?,
    telefono: f['telefono'] as String?,
  );
}
