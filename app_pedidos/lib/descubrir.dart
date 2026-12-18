import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Encuentra solo el servidor de Bocados, para que la app funcione apenas se instala:
/// 1. En el wifi donde esté el celular (busca el equipo con Bocados en el puerto 8000).
/// 2. Por internet: el servidor publica su dirección actual (cambia al reiniciar el túnel) en un
///    "aviso" fijo de ntfy.sh, y la app la lee de ahí.
class Descubridor {
  /// Debe ser igual al de data/tema_ntfy.txt del servidor.
  static const temaNtfy = 'bocados-demo-cambiar-por-un-tema-propio';
  static const puerto = 8000;

  static bool esLocal(String url) {
    final h = Uri.tryParse(url)?.host ?? '';
    return h == 'localhost' || RegExp(r'^(10|127|192\.168|172\.(1[6-9]|2\d|3[01]))\.').hasMatch(h);
  }

  /// ¿En esa dirección responde Bocados?
  static Future<bool> responde(String base, {Duration espera = const Duration(seconds: 4)}) async {
    final c = http.Client();
    try {
      final r = await c.get(Uri.parse('$base/api/config')).timeout(espera);
      if (r.statusCode != 200) return false;
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      return d is Map && d.containsKey('metodos_pago') && d.containsKey('hoy');
    } on Object {
      return false;
    } finally {
      c.close();
    }
  }

  /// Busca en la red wifi: prueba las 254 direcciones de la red del celular (por tandas, con poco tiempo cada una).
  static Future<String?> buscarEnWifi() async {
    final redes = <String>{};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (esLocal('http://${a.address}') && !a.address.startsWith('127.')) {
            redes.add(a.address.substring(0, a.address.lastIndexOf('.')));
          }
        }
      }
    } on Object {
      return null;
    }
    for (final red in redes) {
      final candidatos = [for (var n = 1; n < 255; n++) '$red.$n'];
      for (var k = 0; k < candidatos.length; k += 64) {
        final abiertos = await Future.wait([
          for (final ip in candidatos.skip(k).take(64))
            Socket.connect(ip, puerto, timeout: const Duration(milliseconds: 500))
                .then((s) {
                  s.destroy();
                  return ip;
                })
                .catchError((_) => ''),
        ]);
        for (final ip in abiertos.where((x) => x.isNotEmpty)) {
          final url = 'http://$ip:$puerto';
          if (await responde(url, espera: const Duration(seconds: 2))) return url;
        }
      }
    }
    return null;
  }

  /// Lee la dirección de internet que publicó el servidor.
  static Future<String?> buscarEnInternet() async {
    final c = http.Client();
    try {
      final r = await c.get(Uri.parse('https://ntfy.sh/$temaNtfy/json?poll=1&since=all')).timeout(const Duration(seconds: 8));
      String? url;
      for (final linea in const LineSplitter().convert(utf8.decode(r.bodyBytes))) {
        try {
          final m = jsonDecode(linea);
          final t = m is Map ? '${m['message'] ?? ''}'.trim() : '';
          if (t.startsWith('https://')) url = t; // el más reciente queda de último
        } on FormatException {
          continue;
        }
      }
      return url != null && await responde(url, espera: const Duration(seconds: 8)) ? url : null;
    } on Object {
      return null;
    } finally {
      c.close();
    }
  }

  /// Mejor dirección disponible: la actual si es del wifi y responde; si no, el wifi; si no, la actual; si no, internet.
  static Future<String?> mejor(String? actual) async {
    final okActual = actual != null && await responde(actual);
    if (okActual && esLocal(actual)) return actual;
    final wifi = await buscarEnWifi();
    if (wifi != null) return wifi;
    if (okActual) return actual;
    return buscarEnInternet();
  }
}
