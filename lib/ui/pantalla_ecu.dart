import 'package:flutter/material.dart';

import '../features/ecu/bloques.dart';
import '../features/ecu/ecu_simulada.dart';
import '../features/ecu/fuente_ecu.dart';
import '../features/ecu/lectura.dart';

/// Leer los cuatro inyectores de la ECU (`sitd-60`).
///
/// Por ahora corre **sólo con la ECU simulada**: el cable USB con la placa
/// entra cuando la placa exista. Lo simulado se dice en toda la pantalla y no
/// se guarda: un número inventado en la base es peor que ninguno.
class PantallaEcu extends StatefulWidget {
  final FuenteDeEcu Function()? crear;

  const PantallaEcu({super.key, this.crear});

  @override
  State<PantallaEcu> createState() => _PantallaEcuState();
}

class _PantallaEcuState extends State<PantallaEcu> {
  static const _vueltas = 10;
  int? _hechas;
  LecturaDeEcu? _lectura;
  bool _nadie = false;

  Future<void> _leer() async {
    setState(() {
      _hechas = 0;
      _lectura = null;
      _nadie = false;
    });
    final ecu = widget.crear?.call() ?? EcuSimulada();
    try {
      final l = await leerInyectores(
        ecu,
        vueltas: _vueltas,
        alAvanzar: (n) {
          if (mounted) setState(() => _hechas = n);
        },
      );
      if (!mounted) return;
      setState(() {
        _lectura = l;
        _nadie = l == null;
      });
    } finally {
      await ecu.cerrar();
      if (mounted) setState(() => _hechas = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final l = _lectura;
    return Scaffold(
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
          Card(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'SIMULADA. Todavía no hay placa: esto muestra cómo se va a '
                'ver, con números inventados que no se guardan.',
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _hechas == null ? _leer : null,
            icon: const Icon(Icons.play_arrow),
            label: Text(
              _hechas == null
                  ? 'Probar con la ECU simulada'
                  : 'Leyendo $_hechas de $_vueltas…',
            ),
          ),
          if (_nadie)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text(
                'La ECU no contestó a ninguno de los saludos. Mirá que el '
                'contacto esté puesto y el conector bien metido.',
              ),
            ),
          if (l != null) ..._resultado(l, t),
        ],
      ),
    );
  }

  List<Widget> _resultado(LecturaDeEcu l, TextTheme t) {
    final v = juzgar(l, escala: true);
    return [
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
