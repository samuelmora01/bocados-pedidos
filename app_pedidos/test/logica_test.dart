import 'dart:convert';

import 'package:bocados_pedidos/almacen.dart';
import 'package:bocados_pedidos/api.dart';
import 'package:bocados_pedidos/estado.dart';
import 'package:bocados_pedidos/formato.dart';
import 'package:bocados_pedidos/modelos.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

Producto prod(int id, double precio, {String cat = 'Sánduches', String? nombre}) =>
    Producto(id: id, nombre: nombre ?? 'P$id', categoria: cat, precio: precio);

Venta venta(int id, List<(String, String, double, double)> items, {String metodo = 'Efectivo', bool anulada = false, int horaUtc = 15}) => Venta(
      id: id,
      numero: id,
      fecha: '2026-11-17',
      creado: DateTime.utc(2026, 11, 17, horaUtc),
      metodoPago: metodo,
      anulada: anulada,
      items: [for (final (n, c, q, p) in items) ItemVenta(productoId: n.hashCode, nombre: n, categoria: c, cantidad: q, precioUnit: p)],
      total: items.fold(0.0, (s, i) => s + i.$3 * i.$4),
    );

void main() {
  group('formato', () {
    test('dinero en pesos colombianos', () {
      expect(dinero(0), r'$ 0');
      expect(dinero(18500), r'$ 18.500');
      expect(dinero(1250000), r'$ 1.250.000');
      expect(dinero(-2000), r'-$ 2.000');
    });
    test('cantidades, fechas y horas', () {
      expect(cantidad(2), '2');
      expect(cantidad(1.5), '1,5');
      expect(fechaCorta('2026-11-17'), 'mar 17 nov');
      expect(sumarDias('2026-11-30', 1), '2026-12-01');
      expect(sumarDias('2026-01-01', -1), '2025-12-31');
      expect(horaDelDia(0), '12 a. m.');
      expect(horaDelDia(15), '3 p. m.');
    });
    test('normalizar quita tildes', () => expect(normalizar('Salpicón Ágata Ñ'), 'salpicon agata n'));
    test('uid único de 32 caracteres', () {
      final a = nuevoUid(), b = nuevoUid();
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(a), isTrue);
      expect(a, isNot(b));
    });
  });

  group('Carrito', () {
    test('agrega, fija cantidad ("se vendieron 4"), quita y vacía', () {
      final miel = prod(1, 18500), tinto = prod(2, 3000);
      final c = Carrito()
        ..agregar(miel)
        ..agregar(miel)
        ..agregar(tinto);
      expect(c.cantidadDe(1), 2);
      expect(c.total, 40000);
      c.fijarCantidad(miel, 4);
      expect(c.cantidadDe(1), 4);
      expect(c.total, 4 * 18500 + 3000);
      c.fijarCantidad(tinto, 0);
      expect(c.lineas.length, 1);
      c.quitarUno(0);
      expect(c.cantidadDe(1), 3);
      c.fijarCantidad(miel, 0);
      expect(c.vacio, isTrue);
    });

    test('pedir otro igual no cambia el que tiene adición', () {
      final zafiro = prod(5, 10000, nombre: 'Zafiro'), chantilly = prod(90, 4000, cat: 'Adiciones', nombre: 'Chantilly');
      final c = Carrito()..agregar(zafiro);
      c.lineas.first.adiciones.add(AdicionElegida(chantilly));
      c.agregar(zafiro); // otro Zafiro, sin adición
      expect(c.lineas.length, 2);
      expect(c.lineas.first.adiciones.single.producto.nombre, 'Chantilly');
      expect(c.lineas.last.adiciones, isEmpty);
      expect(c.total, 10000 + 4000 + 10000);
      final items = c.aJson('Efectivo', null, uid: 'u1234567', creado: DateTime.utc(2026))['items'] as List;
      expect(items.map((i) => (i['nombre'], i['nota'] ?? '')), [('Zafiro', ''), ('Chantilly', 'Adición: Zafiro'), ('Zafiro', '')]);
    });

    test('JSON para el servidor: uid, hora real y respaldo de nombre/precio', () {
      final c = Carrito()..agregar(prod(7, 5000, nombre: 'Tinto'));
      final j = c.aJson('Nequi', null, uid: 'abc12345', creado: DateTime.utc(2026, 11, 17, 20));
      expect(j['uid'], 'abc12345');
      expect(j['creado'], '2026-11-17T20:00:00.000Z');
      expect((j['items'] as List).single, {'producto_id': 7, 'cantidad': 1.0, 'nombre': 'Tinto', 'categoria': 'Sánduches', 'precio_unit': 5000.0});
    });
  });

  group('Resumen del día', () {
    final ventas = [
      venta(1, [('Miel', 'Sánduches', 2, 18500), ('Tinto', 'Bebidas', 1, 3000)], horaUtc: 15),
      venta(2, [('Miel', 'Sánduches', 2, 18500)], metodo: 'Nequi', horaUtc: 15),
      venta(3, [('Caoba', 'Sánduches', 1, 18000)], anulada: true),
      venta(4, [('Tinto', 'Bebidas', 1, 3500)], horaUtc: 20), // subió el precio en la tarde
    ];

    test('totales por producto, categoría, método y hora (sin anuladas)', () {
      final r = ResumenDia.desde(ventas, ordenCategorias: const ['Sánduches', 'Bebidas']);
      expect(r.ventas, 3);
      expect(r.total, 4 * 18500 + 3000 + 3500);
      expect(r.unidades, 6);
      expect(r.anuladas, 1);
      expect(r.totalAnuladas, 18000);
      expect(r.categorias.map((c) => c.nombre), ['Sánduches', 'Bebidas']);
      final miel = r.categorias.first.productos.single;
      expect((miel.nombre, miel.unidades, miel.total, miel.precioUnico), ('Miel', 4, 74000, 18500));
      final tinto = r.categorias.last.productos.single;
      expect((tinto.unidades, tinto.total, tinto.precioUnico), (2, 6500, null)); // precio cambió durante el día
      expect(r.metodosOrdenados.map((e) => (e.key, e.value.ventas, e.value.total)), [('Efectivo', 2, 43500), ('Nequi', 1, 37000)]);
      expect(r.porHora.values.fold(0.0, (s, h) => s + h.total), r.total);
      expect(r.ticketPromedio, r.total / 3);
    });

    test('texto para compartir', () {
      final t = ResumenDia.desde(ventas, ordenCategorias: const ['Sánduches', 'Bebidas']).comoTexto(negocio: 'Bocados', fecha: '2026-11-17');
      expect(t, contains('*Bocados – Ventas del mar 17 nov*'));
      expect(t, contains('4 × Miel (\$ 18.500) = \$ 74.000'));
      expect(t, contains('2 × Tinto = \$ 6.500'));
      expect(t, contains('Anuladas: 1 (\$ 18.000)'));
    });

    test('2.000 ventas se resumen rápido', () {
      final muchas = [for (var i = 0; i < 2000; i++) venta(i, [('Miel', 'Sánduches', 2, 18500), ('P${i % 60}', 'Bebidas', 1, 3000)])];
      final sw = Stopwatch()..start();
      final r = ResumenDia.desde(muchas);
      expect(r.ventas, 2000);
      expect(sw.elapsedMilliseconds, lessThan(200));
    });
  });

  test('venta pendiente se guarda y se recupera igual', () {
    final c = Carrito()..agregar(prod(1, 18500, nombre: 'Miel'), 2);
    final p = VentaPendiente(uid: 'u1234567', datos: c.aJson('Efectivo', 50000, uid: 'u1234567', creado: DateTime.utc(2026, 11, 17, 20)), creado: DateTime.utc(2026, 11, 17, 20));
    final copia = VentaPendiente.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
    expect(copia.venta.total, 37000);
    expect(copia.venta.pendiente, isTrue);
    expect(copia.venta.resumen, '2 Miel');
    expect(copia.venta.recibido, 50000);
  });

  test('parser de eventos SSE con datos', () async {
    final eventos = await Stream.fromIterable(
            ['retry: 3000', '', ': ping', '', 'event: hola', 'data: {"hoy":"2026-11-17"}', '', 'event: pedidos', 'data: {"id": 1}', ''])
        .transform(const ParserSse())
        .toList();
    expect(eventos.map((e) => e.nombre), ['hola', 'pedidos']);
    expect(eventos.first.json['hoy'], '2026-11-17');
    expect(eventos.last.json['id'], 1);
  });

  group('Store: sin conexión, sincronización y eventos', () {
    test('sin conexión la venta queda en el celular, sobrevive a reiniciar la app y se envía una sola vez', () async {
      final api = FakeApi(hoy: fechaIso(DateTime.now())); // la venta sin conexión lleva la fecha real del celular
      final almacen = AlmacenMemoria();
      final s = VentasStore(api, almacen: almacen, usarEventos: false);
      await s.iniciar();
      api.fallar = true;
      final c = Carrito()..agregar(api.carta.productos.first, 2);
      final r = await s.registrar(c, 'Efectivo', null);
      expect(r.pendiente, isTrue);
      expect(s.pendientes.length, 1);
      expect(s.resumenHoy.total, 37000); // ya cuenta en el total del día
      s.dispose();

      // "Se cerró la app": otro store lee la cola guardada
      api.fallar = false;
      final s2 = VentasStore(api, almacen: almacen, usarEventos: false);
      expect(s2.pendientes.length, 1);
      await s2.iniciar();
      await s2.sincronizar();
      await s2.sincronizar(); // reintento extra: no duplica
      expect(s2.pendientes, isEmpty);
      expect(api.ventasGuardadas, 1);
      expect(s2.ventasHoy.single.numero, 1);
      expect(almacen.leer(Claves.cola), '[]');
      s2.dispose();
    });

    test('abre sin conexión usando la carta guardada', () async {
      final api = FakeApi();
      final almacen = AlmacenMemoria();
      final s = VentasStore(api, almacen: almacen, usarEventos: false);
      await s.iniciar();
      s.dispose();
      api.fallar = true;
      final s2 = VentasStore(api, almacen: almacen, usarEventos: false);
      await s2.iniciar();
      expect(s2.desdeCache, isTrue);
      expect(s2.menu!.productos.length, 14); // 12 + una adición + un helado
      expect(s2.conectado, isFalse);
      s2.dispose();
    });

    test('si el servidor rechaza una venta pendiente, queda marcada para revisión', () async {
      final api = FakeApi();
      final s = VentasStore(api, almacen: AlmacenMemoria(), usarEventos: false);
      await s.iniciar();
      api.fallar = true;
      await s.registrar(Carrito()..agregar(api.carta.productos.first), 'Efectivo', null);
      api
        ..fallar = false
        ..rechazar = 'El producto 1 no existe en la carta';
      await s.sincronizar();
      expect(s.pendientes.single.error, contains('no existe'));
      expect(s.pendientesConError, 1);
      api.rechazar = null;
      await s.reintentarTodas();
      expect(s.pendientes, isEmpty);
      s.dispose();
    });

    test('venta de otro celular llega por eventos sin descargar la lista', () async {
      final api = FakeApi();
      final s = VentasStore(api, almacen: AlmacenMemoria());
      await s.iniciar();
      final llamadas = api.llamadasVentas;
      api.ventaDeOtroCelular(1, cantidad: 3);
      await Future<void>.delayed(Duration.zero);
      expect(s.resumenHoy.unidades, 3);
      expect(api.llamadasVentas, llamadas);
      s.dispose();
    });

    test('pasada la medianoche cambia de día y no mezcla ventas', () async {
      final api = FakeApi(ventasIniciales: 3);
      final s = VentasStore(api, almacen: AlmacenMemoria(), usarEventos: false);
      await s.iniciar();
      expect(s.ventasHoy.length, 3);
      api.hoy = '2026-11-18';
      api.historico['2026-11-17'] = [];
      await s.refrescar();
      expect(s.hoy, '2026-11-18');
      expect(s.fechaVista, '2026-11-18');
      s.dispose();
    });

    test('consultar un día anterior', () async {
      final api = FakeApi()..historico['2026-11-16'] = [ventaHistorica(90, '2026-11-16', 'Miel', 3, 18500)];
      final s = VentasStore(api, almacen: AlmacenMemoria(), usarEventos: false);
      await s.iniciar();
      await s.verDia('2026-11-16');
      expect(s.viendoHoy, isFalse);
      expect(s.resumenVista.total, 55500);
      expect(s.totalDiaAnterior, 55500);
      await s.verDia(null);
      expect(s.viendoHoy, isTrue);
      s.dispose();
    });
  });
}
