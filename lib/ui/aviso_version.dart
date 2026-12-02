import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/actualizar.dart';
import '../core/version.dart';

/// El aviso «Hay una versión nueva» arriba de TODAS las pantallas (va en el `builder` de la app). Mira una vez al abrir.
/// No es rojo: no impide medir.
class AvisoDeVersion extends StatefulWidget {
  final Widget child;

  /// Para el banco: de dónde sale el título publicado (por defecto, GitHub).
  final Future<String?> Function()? mirar;

  const AvisoDeVersion({super.key, required this.child, this.mirar});

  @override
  State<AvisoDeVersion> createState() => _AvisoDeVersionEstado();
}

class _AvisoDeVersionEstado extends State<AvisoDeVersion> {
  static const _canal = MethodChannel('uy.gasta.sitd_hilux/actualizar');
  String? _publicado;
  String _mensaje = '';
  bool _instalando = false;

  @override
  void initState() {
    super.initState();
    _revisar();
  }

  Future<void> _revisar() async {
    final t = await (widget.mirar ?? tituloPublicado)();
    if (!mounted) return;
    if (hayVersionNueva(selloApp, t)) setState(() => _publicado = t);
  }

  Future<void> _actualizar() async {
    setState(() {
      _instalando = true;
      _mensaje = 'Bajando la versión nueva…';
    });
    String respuesta;
    try {
      respuesta =
          await _canal.invokeMethod<String>('instalar', apkUltima) ?? '';
    } on PlatformException {
      respuesta = 'No se pudo instalar desde la app: bajala del panel.';
    } on MissingPluginException {
      respuesta = 'No se pudo instalar desde la app: bajala del panel.';
    }
    if (!mounted) return;
    setState(() {
      _instalando = false;
      _mensaje = respuesta;
    });
  }

  @override
  Widget build(BuildContext context) {
    final publicado = _publicado;
    if (publicado == null) return widget.child;
    final nuevo = numeroDeSello(publicado);
    final esquema = Theme.of(context).colorScheme;
    return Column(
      children: [
        Material(
          color: esquema.secondaryContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _mensaje.isEmpty
                          ? '✨ Hay una versión nueva (sitd-$nuevo)'
                          : _mensaje,
                      style: TextStyle(color: esquema.onSecondaryContainer),
                    ),
                  ),
                  TextButton(
                    onPressed: _instalando ? null : _actualizar,
                    child: const Text('Actualizar'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
