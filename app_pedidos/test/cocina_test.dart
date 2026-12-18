import 'package:bocados_pedidos/almacen.dart';
import 'package:bocados_pedidos/estado.dart';
import 'package:bocados_pedidos/modelos.dart';
import 'package:bocados_pedidos/pantallas/cocina.dart';
import 'package:bocados_pedidos/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

ItemVenta _item(String nombre, String cat, {String nota = '', double cantidad = 1}) =>
    ItemVenta(nombre: nombre, categoria: cat, cantidad: cantidad, precioUnit: 1000, nota: nota);

Venta _venta(List<ItemVenta> items) =>
    Venta(id: 1, numero: 1, fecha: '2026-11-17', creado: DateTime.now(), items: items, total: 0, metodoPago: 'Efectivo');

void main() {
  group('lineasCocina', () {
    test('las adiciones van con su producto', () {
      final v = _venta([
        _item('Waffle', 'Waffles', nota: 'Salsas: Mora'),
        _item('Bola de helado', 'Adiciones', nota: 'Adición: Waffle · Sabor: Fresa'),
        _item('Miel', 'Sánduches', cantidad: 2),
      ]);
      final l = lineasCocina(v, const {});
      expect(l.length, 2);
      expect(l[0].item.nombre, 'Waffle');
      expect(l[0].adiciones.single.textoAdicion, 'Bola de helado (Fresa)');
      expect(l[1].item.cantidad, 2);
    });

    test('las categorías ocultas no se muestran, ni sus adiciones', () {
      final v = _venta([
        _item('Malteada', 'Malteadas'),
        _item('Chantilly', 'Adiciones', nota: 'Adición: Malteada'),
        _item('Miel', 'Sánduches'),
      ]);
      expect(lineasCocina(v, {'Malteadas'}).map((l) => l.item.nombre), ['Miel']);
      expect(lineasCocina(v, {'Malteadas', 'Sánduches'}), isEmpty);
    });
  });

  test('distribución: todos del mismo tamaño, máximo 6', () {
    expect(distribucion(1, acostada: true), (1, 1));
    expect(distribucion(2, acostada: true), (2, 1));
    expect(distribucion(4, acostada: true), (2, 2));
    expect(distribucion(5, acostada: true), (3, 2));
    expect(distribucion(6, acostada: true), (3, 2));
    expect(distribucion(6, acostada: false), (2, 3));
  });

  group('pantalla de cocina', () {
    late int sonidos;
    late bool encendida;

    setUp(() {
      sonidos = 0;
      encendida = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('bocados/equipo'), (c) async {
        if (c.method == 'sonar') sonidos++;
        if (c.method == 'pantallaEncendida') encendida = c.arguments == true;
        return null;
      });
    });

    /// Tablet de 7" acostada: 1280×800 px a 1,33 = 960×600 dp.
    Future<(FakeApi, VentasStore)> abrir(WidgetTester t, {int ventas = 2}) async {
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1.3333;
      addTearDown(t.view.reset);
      final api = FakeApi(ventasIniciales: ventas);
      final s = VentasStore(api, almacen: AlmacenMemoria());
      await s.iniciar();
      await t.pumpWidget(MaterialApp(theme: temaBocados(), home: CocinaPage(store: s, alAjustes: () {})));
      await t.pumpAndSettle();
      return (api, s);
    }

    Future<void> cerrar(WidgetTester t, VentasStore s) async {
      await t.pumpWidget(const SizedBox());
      s.dispose();
    }

    testWidgets('muestra los pedidos del día, deja la pantalla encendida y no suena con los que ya estaban', (t) async {
      final (_, s) = await abrir(t);
      expect(find.byKey(const ValueKey('v:1')), findsOneWidget);
      expect(find.byKey(const ValueKey('v:2')), findsOneWidget);
      expect(encendida, isTrue);
      expect(sonidos, 0);
      expect(t.takeException(), isNull); // nada se desborda
      await cerrar(t, s);
      expect(encendida, isFalse);
    });

    testWidgets('un pedido nuevo llega en vivo, sale como NUEVO y suena', (t) async {
      final (api, s) = await abrir(t);
      api.ventaDeOtroCelular(1, cantidad: 2);
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('v:3')), matching: find.text('NUEVO')), findsOneWidget);
      expect(find.text('2 × Miel'), findsOneWidget);
      expect(sonidos, 1);
      await cerrar(t, s);
    });

    testWidgets('muestra todo el detalle sin tocar nada', (t) async {
      final (api, s) = await abrir(t);
      await api.registrarVenta({
        'metodo_pago': 'Efectivo',
        'items': [
          {'producto_id': 9001, 'cantidad': 1, 'nota': 'Sabores: Fresa, Vainilla'},
        ],
      });
      await s.refrescar();
      await t.pumpAndSettle();
      expect(find.text('1 × Banana split'), findsOneWidget);
      expect(find.text('Sabores: Fresa, Vainilla'), findsOneWidget);
      await cerrar(t, s);
    });

    testWidgets('máximo 6 en pantalla, del mismo tamaño y en orden de llegada; la X deja entrar al siguiente', (t) async {
      final (_, s) = await abrir(t, ventas: 8);
      for (var i = 1; i <= 6; i++) {
        expect(find.byKey(ValueKey('v:$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('v:7')), findsNothing);
      expect(find.text('+2 pedidos en espera'), findsOneWidget);
      final tamano = t.getSize(find.byKey(const ValueKey('v:1')));
      for (var i = 2; i <= 6; i++) {
        expect(t.getSize(find.byKey(ValueKey('v:$i'))), tamano);
      }
      await t.tap(find.byKey(const ValueKey('quitar-v:1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('v:1')), findsNothing);
      expect(find.byKey(const ValueKey('v:7')), findsOneWidget);
      expect(find.text('+1 pedido en espera'), findsOneWidget);
      await cerrar(t, s);
    });

    testWidgets('la X quita el pedido; Deshacer lo devuelve', (t) async {
      final (_, s) = await abrir(t);
      await t.tap(find.byKey(const ValueKey('v:1'))); // tocar no lo quita
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('v:1')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('quitar-v:1')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('v:1')), findsNothing);
      expect(find.byKey(const ValueKey('v:2')), findsOneWidget);
      await t.tap(find.text('DESHACER'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('v:1')), findsOneWidget);
      await cerrar(t, s);
    });

    testWidgets('sin pedidos muestra un aviso', (t) async {
      final (_, s) = await abrir(t, ventas: 0);
      expect(find.text('Sin pedidos por ahora'), findsOneWidget);
      await cerrar(t, s);
    });

    testWidgets('con muchos pedidos no se desborda', (t) async {
      final (_, s) = await abrir(t, ventas: 25);
      expect(t.takeException(), isNull);
      await cerrar(t, s);
    });
  });
}
