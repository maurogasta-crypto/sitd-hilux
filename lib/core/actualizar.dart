/// Versión nueva (sitd-58, 2-dic-2026; Mauro: «que le llegue el mensaje de que está disponible para actualizar y se actualice»,
/// para todas las APK del ecosistema).
///
/// La app le pregunta a GitHub el título del release `ultimo` —el workflow lo arma como «$SELLO · corrida N»— y compara ese sello
/// con el suyo (`selloApp`, que sube en cada tanda). Si el publicado es más nuevo, aparece el aviso con «Actualizar»; instalar lo
/// hace la parte nativa (canal `uy.gasta.sitd_hilux/actualizar`), que baja la APK y le pide a Android instalarla ENCIMA (misma
/// firma: no se pierde la base). No manda ningún dato: sólo pregunta y, si la persona toca, baja.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

const String releaseUltimo =
    'https://api.github.com/repos/maurogasta-crypto/sitd-hilux/releases/tags/ultimo';
const String apkUltima =
    'https://github.com/maurogasta-crypto/sitd-hilux/releases/download/ultimo/sitd-hilux.apk';

/// El número de un sello: «sitd-57» → 57; también adentro de un título («sitd-58 · corrida 101» → 58).
int? numeroDeSello(String? texto) {
  final m = RegExp(r'sitd-(\d+)').firstMatch(texto ?? '');
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// Hay que actualizar sólo si lo publicado es MÁS nuevo que lo instalado.
bool hayVersionNueva(String instalado, String? tituloPublicado) {
  final a = numeroDeSello(instalado);
  final b = numeroDeSello(tituloPublicado);
  return a != null && b != null && b > a;
}

/// El título del release `ultimo`, o null si no se pudo saber (sin señal, GitHub no contestó). Nunca tira.
Future<String?> tituloPublicado({http.Client? cliente}) async {
  final c = cliente ?? http.Client();
  try {
    final r = await c
        .get(
          Uri.parse(releaseUltimo),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'sitd-hilux',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    return j is Map && j['name'] is String ? j['name'] as String : null;
  } catch (_) {
    return null;
  } finally {
    if (cliente == null) c.close();
  }
}
