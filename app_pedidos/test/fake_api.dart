import 'dart:async';
import 'dart:convert';

import 'package:bocados_pedidos/api.dart';
import 'package:bocados_pedidos/modelos.dart';

/// API en memoria que imita al servidor FastAPI (precios del servidor, idempotencia por uid, días anteriores).
class FakeApi extends Api {
  FakeApi({int productos = 12, int ventasIniciales = 0, this.hoy = '2026-11-17', List<int> masVendidos = const [], List<String>? saboresHoy = const ['Vainilla', 'Fresa']}) {
    const cats = ['Sánduches', 'Bocados', 'Waffles', 'Bebidas', 'Antojos', 'Desayunos'];
    _menu = Menu(
      categorias: [...cats, 'Adiciones'],
      masVendidos: masVendidos,
      productos: [
        for (var i = 1; i <= productos; i++)
          Producto(
              id: i,
              nombre: i == 1 ? 'Miel' : i == 2 ? 'Salpicón' : 'Producto $i',
              categoria: i <= 2 ? cats[0] : cats[i % cats.length],
              precio: i == 1 ? 18500 : 1000.0 * (5 + i % 20)),
        Producto(id: 9000, nombre: 'Chantilly', categoria: 'Adiciones', precio: 4000),
        Producto(id: 9001, nombre: 'Banana split', categoria: 'Sánduches', precio: 18000),
      ],
      opciones: {9001: const Opciones(bolas: 2, salsas: 2)},
      catalogos: {'sabores': ['Vainilla', 'Fresa', 'Chocolate'], 'salsas': ['Mora', 'Arequipe', 'Chocolate']},
      saboresHoy: saboresHoy,
    );
    for (var i = 0; i < ventasIniciales; i++) {
      _registrar({
        'metodo_pago': i.isEven ? 'Efectivo' : 'Nequi',
        'items': [for (var k = 0; k < 1 + i % 4; k++) {'producto_id': 1 + (i + k) % productos, 'cantidad': 1 + k % 2}],
      }, minutosAtras: ventasIniciales - i);
    }
  }

  String hoy;
  late Menu _menu;

  /// La carta, sin pasar por la red (para preparar pruebas).
  Menu get carta => _menu;
  final List<Venta> _ventas = [];
  final Map<String, List<Venta>> historico = {};
  final eventosCtrl = StreamController<EventoSse>.broadcast();

  /// true = simula que no hay conexión con el servidor.
  bool fallar = false;

  /// Si se pone, registrarVenta falla con este mensaje (error del servidor, no de conexión).
  String? rechazar;
  int llamadasVentas = 0;
  int ventasGuardadas = 0;
  Map<String, dynamic>? ultimoEnvio;

  Future<T> _r<T>(T Function() f) async {
    if (fallar) throw ApiError('Sin conexión con el servidor', sinConexion: true);
    return f();
  }

  Venta _registrar(Map<String, dynamic> d, {int minutosAtras = 0}) {
    final uid = d['uid'] as String?;
    if (uid != null) {
      for (final v in _ventas) {
        if (v.uid == uid) return v; // idempotente, como el servidor real
      }
    }
    final items = [
      for (final it in (d['items'] as List).cast<Map<String, dynamic>>())
        () {
          final p = _menu.porId[it['producto_id']]!;
          return ItemVenta(
              productoId: p.id, nombre: p.nombre, categoria: p.categoria, cantidad: (it['cantidad'] as num).toDouble(), precioUnit: p.precio,
              nota: (it['nota'] ?? '') as String);
        }()
    ];
    final total = items.fold(0.0, (s, i) => s + i.total);
    final recibido = (d['recibido'] as num?)?.toDouble();
    if (d['metodo_pago'] == 'Efectivo' && recibido != null && recibido < total) throw ApiError('El efectivo recibido es menor que el total');
    ventasGuardadas++;
    final v = Venta(
        id: _ventas.length + 1,
        uid: uid,
        numero: _ventas.length + 1,
        fecha: hoy,
        creado: d['creado'] != null ? DateTime.parse(d['creado'] as String) : DateTime.now().subtract(Duration(minutes: minutosAtras)),
        items: items,
        total: total,
        metodoPago: d['metodo_pago'] as String,
        recibido: recibido);
    _ventas.add(v);
    return v;
  }

  /// Simula que otro celular registró una venta y el servidor avisa por eventos en vivo.
  Venta ventaDeOtroCelular(int productoId, {double cantidad = 1}) {
    final v = _registrar({'metodo_pago': 'Nequi', 'items': [{'producto_id': productoId, 'cantidad': cantidad}]});
    eventosCtrl.add(EventoSse('pedidos', jsonEncode({'id': v.id, 'nuevo': true, 'venta': _json(v)})));
    return v;
  }

  Map<String, dynamic> _json(Venta v) => {
        'id': v.id, 'uid': v.uid, 'numero': v.numero, 'fecha': v.fecha, 'creado': v.creado.toUtc().toIso8601String(),
        'estado': v.anulada ? 'cancelado' : 'entregado', 'metodo_pago': v.metodoPago, 'recibido': v.recibido, 'total': v.total,
        'items': [for (final i in v.items) {'producto_id': i.productoId, 'nombre': i.nombre, 'categoria': i.categoria, 'cantidad': i.cantidad, 'precio_unit': i.precioUnit}],
      };

  @override
  Future<Config> config() => _r(() => Config(negocio: 'Bocados', metodosPago: const ['Efectivo', 'Nequi', 'Daviplata'], hoy: hoy, version: 'prueba'));

  @override
  Future<Menu> menu() => _r(() => _menu);

  @override
  Future<DiaVentas> ventas({String? fecha}) => _r(() {
        llamadasVentas++;
        final f = fecha ?? hoy;
        final lista = f == hoy ? _ventas.reversed.toList() : (historico[f] ?? const <Venta>[]);
        return DiaVentas(fecha: f, hoy: hoy, ventas: lista);
      });

  @override
  Future<Venta> registrarVenta(Map<String, dynamic> datos) => _r(() {
        if (rechazar != null) throw ApiError(rechazar!);
        ultimoEnvio = datos;
        return _registrar(datos);
      });

  @override
  Future<Venta> anularVenta(int id, {String motivo = ''}) => _r(() {
        final i = _ventas.indexWhere((v) => v.id == id);
        final v = _ventas[i];
        return _ventas[i] = Venta(
            id: v.id, uid: v.uid, numero: v.numero, fecha: v.fecha, creado: v.creado, items: v.items, total: v.total, metodoPago: '', anulada: true);
      });

  @override
  Future<Venta> editarVenta(int id, List<Map<String, dynamic>> items, {String notas = ''}) => _r(() {
        final i = _ventas.indexWhere((v) => v.id == id);
        final v = _ventas[i];
        final its = [
          for (final j in items)
            ItemVenta(
                productoId: j['producto_id'] as int?,
                nombre: j['nombre'] as String,
                categoria: '${j['categoria'] ?? ''}',
                cantidad: (j['cantidad'] as num).toDouble(),
                precioUnit: (j['precio_unit'] as num).toDouble(),
                nota: '${j['nota'] ?? ''}'),
        ];
        return _ventas[i] = Venta(
            id: v.id, uid: v.uid, numero: v.numero, fecha: v.fecha, creado: v.creado, items: its,
            total: its.fold(0.0, (s, x) => s + x.total), metodoPago: v.metodoPago, notas: notas);
      });

  /// Pendientes en memoria (para probar la pantalla de pendientes).
  final List<Map<String, dynamic>> pendientesLista = [];

  @override
  Future<dynamic> pedir(String metodo, String ruta, [Object? cuerpo]) => _r(() {
    final b = (cuerpo as Map?)?.cast<String, dynamic>() ?? const {};
    if (ruta == '/api/pendientes' && metodo == 'GET') {
      return {'pendientes': pendientesLista.where((p) => p['hecho'] == 0).toList(), 'hechos': pendientesLista.where((p) => p['hecho'] == 1).toList()};
    }
    if (ruta == '/api/pendientes' && metodo == 'POST') {
      final n = {'id': pendientesLista.length + 1, 'texto': b['texto'], 'notas': '', 'hecho': 0};
      pendientesLista.add(n);
      return n;
    }
    if (ruta.startsWith('/api/pendientes/') && metodo == 'PATCH') {
      final x = pendientesLista.firstWhere((p) => p['id'] == int.parse(ruta.split('/').last));
      if (b['hecho'] != null) x['hecho'] = b['hecho'] == true ? 1 : 0;
      return x;
    }
    throw ApiError('No disponible en pruebas: $metodo $ruta');
  });

  @override
  Future<double> totalDelDia(String fecha) =>
      _r(() => (historico[fecha] ?? const <Venta>[]).where((v) => !v.anulada).fold(0.0, (s, v) => s + v.total));

  final Map<String, Map<String, dynamic>> cierres = {};

  @override
  Future<List<String>> guardarSabores(List<String> sabores) => _r(() => _menu.saboresHoy = List.of(sabores));

  @override
  Future<Map<String, dynamic>> cierre(String fecha) => _r(() => cierres[fecha] ?? {
        'fecha': fecha, 'base': 150000, 'saldo_anterior': 0, 'confirmado': false, 'anchetas': 0, 'ventas_aliadas': 0, 'prestamos': 0,
        'anticipos': 0, 'otros_ingresos': 0, 'consignar': 0, 'billetes': 0, 'monedas': 0, 'ahorro': 0, 'egresos': <Object>[],
        'venta_dia': _ventas.where((v) => !v.anulada).fold(0.0, (s, v) => s + v.total),
        'ventas': {'por_metodo': <Object>[]},
        'conceptos': {'Costos': ['Mayorista Central', 'Panadería Aurora'], 'Gastos': ['Nomina Ana']},
      });

  @override
  Future<Map<String, dynamic>> guardarCierre(String fecha, Map<String, dynamic> datos) async {
    final base = await cierre(fecha);
    return cierres[fecha] = {...base, ...datos, 'confirmado': datos['confirmar'] == true};
  }

  @override
  Future<Map<String, dynamic>> reabrirCierre(String fecha) => _r(() => cierres[fecha] = {...cierres[fecha]!, 'confirmado': false});

  @override
  Stream<EventoSse> eventos() => eventosCtrl.stream;
}

/// Venta de un día anterior para el histórico.
Venta ventaHistorica(int id, String fecha, String nombre, double cantidad, double precio, {String metodo = 'Efectivo'}) => Venta(
      id: id,
      numero: id,
      fecha: fecha,
      creado: DateTime.parse('${fecha}T15:00:00Z'),
      items: [ItemVenta(productoId: 1, nombre: nombre, categoria: 'Sánduches', cantidad: cantidad, precioUnit: precio)],
      total: cantidad * precio,
      metodoPago: metodo,
    );
