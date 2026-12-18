import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'modelos.dart';

class ApiError implements Exception {
  ApiError(this.mensaje, {this.sinConexion = false});
  final String mensaje;

  /// true = no se pudo hablar con el servidor (wifi, servidor apagado). La venta se guarda en el celular.
  final bool sinConexion;
  @override
  String toString() => mensaje;
}

/// Ventas de un día tal como las devuelve el servidor.
class DiaVentas {
  const DiaVentas({required this.fecha, required this.hoy, required this.ventas});
  final String fecha;
  final String hoy;
  final List<Venta> ventas;
}

/// Evento en vivo del servidor (Server-Sent Events).
class EventoSse {
  const EventoSse(this.nombre, [this.data = '']);
  final String nombre;
  final String data;
  Map<String, dynamic> get json {
    try {
      final d = jsonDecode(data);
      return d is Map<String, dynamic> ? d : const {};
    } on FormatException {
      return const {};
    }
  }
}

/// Contrato con el servidor FastAPI.
abstract class Api {
  Future<Config> config();
  Future<Menu> menu();

  /// Ventas de un día. Sin fecha = hoy según el servidor (evita usar una fecha vieja pasada la medianoche).
  Future<DiaVentas> ventas({String? fecha});
  Future<Venta> registrarVenta(Map<String, dynamic> datos);
  Future<Venta> anularVenta(int id, {String motivo = ''});

  /// Total vendido en un día (para comparar con ayer).
  Future<double> totalDelDia(String fecha);

  /// Marca los sabores de helado disponibles hoy. Devuelve los guardados.
  Future<List<String>> guardarSabores(List<String> sabores);

  /// Cierre del día (cuadre de caja): ventas, ingresos, pagos, conteo y diferencia calculada por el servidor.
  Future<Map<String, dynamic>> cierre(String fecha);
  Future<Map<String, dynamic>> guardarCierre(String fecha, Map<String, dynamic> datos);
  Future<Map<String, dynamic>> reabrirCierre(String fecha);

  /// Petición genérica (pagos del día, recibos, turnos de trabajadoras…). Devuelve el JSON.
  Future<dynamic> pedir(String metodo, String ruta, [Object? cuerpo]) async => throw ApiError('Función no disponible');

  /// Cambia los productos de una venta ya registrada (agregar o quitar).
  Future<Venta> editarVenta(int id, List<Map<String, dynamic>> items, {String notas = ''}) async =>
      Venta.fromJson(await pedir('PUT', '/api/ventas/$id', {'items': items, 'notas': notas}) as Map<String, dynamic>);

  /// Eventos en vivo. Termina o falla si se cae la conexión.
  Stream<EventoSse> eventos();
  void cerrar() {}
}

/// Clave de acceso para entrar por internet (se escribe en Ajustes). En el wifi del local no se necesita.
String claveAcceso = '';

/// Por encima de este tamaño el JSON se decodifica en otro isolate para no congelar la pantalla.
const _umbralIsolate = 32 * 1024;

Object? _decodificar(String s) => jsonDecode(s);

class HttpApi extends Api {
  HttpApi(String base, {http.Client? cliente}) : base = base.endsWith('/') ? base.substring(0, base.length - 1) : base, _c = cliente ?? http.Client();

  final String base;
  final http.Client _c;
  static const _timeout = Duration(seconds: 8);

  /// El servidor manda un ping cada 25 s: si pasan 70 s sin nada, la conexión murió en silencio
  /// (pasa con routers wifi baratos) y hay que reconectar.
  static const _silencioMaximo = Duration(seconds: 70);

  Future<dynamic> _enviar(String metodo, String ruta, [Object? cuerpo]) async {
    final uri = Uri.parse('$base$ruta');
    http.Response r;
    try {
      final req = http.Request(metodo, uri)..headers['Content-Type'] = 'application/json';
      if (claveAcceso.isNotEmpty) req.headers['X-Clave'] = claveAcceso;
      if (cuerpo != null) req.body = jsonEncode(cuerpo);
      // El tiempo límite cubre también la descarga de la respuesta, no solo la conexión
      r = await _c.send(req).then(http.Response.fromStream).timeout(_timeout);
    } on TimeoutException {
      throw ApiError('El servidor no responde. Revisa el wifi.', sinConexion: true);
    } on Exception {
      throw ApiError('Sin conexión con el servidor ($base).', sinConexion: true);
    }
    final texto = utf8.decode(r.bodyBytes, allowMalformed: true);
    Object? data;
    try {
      data = texto.isEmpty ? null : (texto.length > _umbralIsolate ? await compute(_decodificar, texto) : jsonDecode(texto));
    } on FormatException {
      throw ApiError('Respuesta inválida del servidor (${r.statusCode}). ¿La dirección es la del servidor de Bocados?');
    }
    if (r.statusCode >= 400) {
      throw ApiError(data is Map && data['error'] != null ? data['error'].toString() : 'Error ${r.statusCode}');
    }
    return data;
  }

  @override
  Future<dynamic> pedir(String metodo, String ruta, [Object? cuerpo]) => _enviar(metodo, ruta, cuerpo);

  @override
  Future<Config> config() async => Config.fromJson(await _enviar('GET', '/api/config') as Map<String, dynamic>);

  @override
  Future<Menu> menu() async => Menu.fromJson(await _enviar('GET', '/api/menu') as Map<String, dynamic>);

  @override
  Future<DiaVentas> ventas({String? fecha}) async {
    final d = await _enviar('GET', '/api/ventas${fecha != null ? '?fecha=$fecha' : ''}') as Map<String, dynamic>;
    return DiaVentas(
      fecha: d['fecha'] as String,
      hoy: d['hoy'] as String,
      ventas: (d['ventas'] as List).map((e) => Venta.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  @override
  Future<Venta> registrarVenta(Map<String, dynamic> datos) async => Venta.fromJson(await _enviar('POST', '/api/ventas', datos) as Map<String, dynamic>);

  @override
  Future<Venta> anularVenta(int id, {String motivo = ''}) async =>
      Venta.fromJson(await _enviar('POST', '/api/ventas/$id/anular', {'motivo': motivo}) as Map<String, dynamic>);

  @override
  Future<double> totalDelDia(String fecha) async => ((await _enviar('GET', '/api/resumen?fecha=$fecha') as Map<String, dynamic>)['total'] as num).toDouble();

  @override
  Future<List<String>> guardarSabores(List<String> sabores) async =>
      ((await _enviar('PUT', '/api/sabores', {'sabores': sabores}) as Map<String, dynamic>)['sabores'] as List).cast<String>();

  @override
  Future<Map<String, dynamic>> cierre(String fecha) async => await _enviar('GET', '/api/cierre?fecha=$fecha') as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> guardarCierre(String fecha, Map<String, dynamic> datos) async =>
      await _enviar('PUT', '/api/cierre/$fecha', datos) as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> reabrirCierre(String fecha) async => await _enviar('POST', '/api/cierre/$fecha/reabrir') as Map<String, dynamic>;

  @override
  Stream<EventoSse> eventos() async* {
    final cliente = http.Client(); // conexión propia: no bloquea las peticiones normales
    try {
      final req = http.Request('GET', Uri.parse('$base/api/eventos'))..headers['Accept'] = 'text/event-stream';
      if (claveAcceso.isNotEmpty) req.headers['X-Clave'] = claveAcceso;
      final r = await cliente.send(req).timeout(_timeout);
      if (r.statusCode != 200) throw ApiError('Eventos no disponibles (${r.statusCode})', sinConexion: true);
      yield* _vigilar(r.stream).transform(utf8.decoder).transform(const LineSplitter()).transform(const ParserSse());
    } finally {
      cliente.close();
    }
  }

  /// Si los primeros datos no llegan en 10 s (p. ej. el túnel gratuito de internet no deja pasar eventos en vivo),
  /// se corta para que la app pase a actualizar cada 20 s. Después, 70 s de silencio = conexión muerta.
  static Stream<List<int>> _vigilar(Stream<List<int>> s) async* {
    final it = StreamIterator(s);
    try {
      if (!await it.moveNext().timeout(const Duration(seconds: 10))) return;
      yield it.current;
      while (await it.moveNext().timeout(_silencioMaximo)) {
        yield it.current;
      }
    } finally {
      await it.cancel();
    }
  }

  @override
  void cerrar() => _c.close();
}

/// Convierte líneas de Server-Sent Events en eventos con su nombre y datos.
class ParserSse extends StreamTransformerBase<String, EventoSse> {
  const ParserSse();

  @override
  Stream<EventoSse> bind(Stream<String> lineas) async* {
    String? evento;
    final data = StringBuffer();
    await for (final l in lineas) {
      if (l.startsWith('event:')) {
        evento = l.substring(6).trim();
      } else if (l.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(l.substring(5).trimLeft());
      } else if (l.isEmpty) {
        if (evento != null) yield EventoSse(evento, data.toString());
        evento = null;
        data.clear();
      }
    }
  }
}
