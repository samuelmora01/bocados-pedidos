import 'package:bocados_pedidos/almacen.dart';
import 'package:bocados_pedidos/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api.dart';

/// Celular sencillo típico: 360×640 dp.
Future<FakeApi> abrir(WidgetTester t, {FakeApi? api}) async {
  t.view.physicalSize = const Size(720, 1280);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final a = api ?? FakeApi();
  await t.pumpWidget(BocadosApp(almacen: AlmacenMemoria(), servidorInicial: 'http://prueba', crearApi: (_) => a, usarEventos: false));
  await t.pumpAndSettle();
  return a;
}

Future<void> cobrarYRegistrar(WidgetTester t, {String? recibido}) async {
  await t.tap(find.byKey(const Key('cobrar')));
  await t.pumpAndSettle();
  if (recibido != null) {
    await t.enterText(find.byKey(const Key('recibido')), recibido);
    await t.pump();
  }
  await t.tap(find.byKey(const Key('registrar')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('vender: tocar productos, cobrar y registrar (solo el valor)', (t) async {
    final api = await abrir(t);
    await t.tap(find.text('Miel'));
    await t.tap(find.text('Miel'));
    await t.pump();
    expect(find.text('Cobrar  \$ 37.000'), findsOneWidget);
    await t.tap(find.byKey(const Key('cobrar')));
    await t.pumpAndSettle();
    expect(find.text('Efectivo'), findsNothing); // ya no se pregunta cómo pagó
    expect(find.byKey(const Key('recibido')), findsNothing);
    await t.tap(find.byKey(const Key('registrar')));
    await t.pumpAndSettle();
    expect(find.textContaining('Venta anotada: \$ 37.000'), findsOneWidget);
    expect(api.ventasGuardadas, 1);
  });

  testWidgets('"+" en un producto con opciones vuelve a preguntar los sabores', (t) async {
    final api = await abrir(t);
    await t.scrollUntilVisible(find.text('Banana split'), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    await t.tap(find.text('Banana split'));
    await t.pumpAndSettle();
    await t.tap(find.text('Fresa').first);
    await t.pump();
    await t.tap(find.text('Vainilla').at(1));
    await t.pump();
    await t.tap(find.byKey(const Key('agregar-con-opciones')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cobrar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mas-0')));
    await t.pumpAndSettle();
    expect(find.text('Bola 1'), findsOneWidget); // se eligen de nuevo, como uno nuevo
    await t.tap(find.text('Vainilla').first);
    await t.pump();
    await t.tap(find.text('Vainilla').at(1));
    await t.pump();
    await t.tap(find.byKey(const Key('agregar-con-opciones')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('registrar')));
    await t.pumpAndSettle();
    final notas = [for (final i in api.ultimoEnvio!['items'] as List) i['nota']];
    expect(notas, ['Sabores: Fresa, Vainilla', 'Sabores: Vainilla, Vainilla']);
  });

  testWidgets('deshacer la venta recién anotada', (t) async {
    final api = await abrir(t);
    await t.tap(find.text('Miel'));
    await t.pump();
    await cobrarYRegistrar(t);
    await t.tap(find.text('Deshacer'));
    await t.pumpAndSettle();
    expect(find.text('Toca lo que se vendió'), findsOneWidget);
    expect((await api.ventas()).ventas.single.anulada, isTrue);
  });

  testWidgets('sin conexión la venta se guarda en el celular', (t) async {
    final api = await abrir(t);
    api.fallar = true;
    await t.tap(find.text('Miel'));
    await t.pump();
    await cobrarYRegistrar(t);
    expect(find.textContaining('Venta anotada'), findsOneWidget);
    expect(find.textContaining('Sin conexión'), findsWidgets);
  });

  testWidgets('informes: cuánto se vendió de cada producto', (t) async {
    await abrir(t);
    for (var i = 0; i < 4; i++) {
      await t.tap(find.text('Miel'));
    }
    await t.pump();
    await cobrarYRegistrar(t);
    await t.tap(find.text('Informes'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('total-dia')), findsOneWidget);
    await t.scrollUntilVisible(find.text('4 × \$ 18.500'), 200, scrollable: find.byType(Scrollable).last);
  });

  testWidgets('cierre del día: revisar y confirmar', (t) async {
    await abrir(t);
    await t.tap(find.text('Miel'));
    await t.pump();
    await cobrarYRegistrar(t);
    await t.tap(find.text('Informes'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('abrir-cierre')));
    await t.pumpAndSettle();
    await t.pump();
    await t.scrollUntilVisible(find.text('Queda'), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last); // 18.500 + 50.000
    await t.scrollUntilVisible(find.byKey(const Key('confirmar-cierre')), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last);
    await t.ensureVisible(find.byKey(const Key('confirmar-cierre')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmar-cierre')));
    await t.pumpAndSettle();
    await t.tap(find.text('Sí, confirmar'));
    await t.pumpAndSettle();
    expect(find.text('Día cerrado'), findsWidgets);
  });

  testWidgets('buscar con la lupa y vender sin la categoría Todos', (t) async {
    await abrir(t);
    expect(find.text('Todos'), findsNothing);
    await t.tap(find.byKey(const Key('lupa')));
    await t.pump();
    await t.enterText(find.byKey(const Key('buscar')), 'mie');
    await t.pump();
    await t.tap(find.text('Miel'));
    await t.pump();
    expect(find.byKey(const Key('cobrar')), findsOneWidget);
  });

  testWidgets('pendientes: anotar y marcar como listo', (t) async {
    final api = await abrir(t);
    await t.tap(find.text('Pendientes'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('nuevo-pendiente')), 'Comprar leche');
    await t.tap(find.byKey(const Key('agregar-pendiente')));
    await t.pumpAndSettle();
    expect(find.text('Comprar leche'), findsOneWidget);
    await t.tap(find.byType(Checkbox));
    await t.pumpAndSettle();
    expect(api.pendientesLista.single['hecho'], 1);
    expect(find.text('No hay pendientes 🎉'), findsOneWidget);
  });

  testWidgets('editar una venta desde Informes: agregar un producto', (t) async {
    await abrir(t);
    await t.tap(find.text('Miel'));
    await t.pump();
    await cobrarYRegistrar(t);
    await t.tap(find.text('Informes'));
    await t.pumpAndSettle();
    await t.tap(find.text('1 Miel'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('editar-venta')));
    await t.pumpAndSettle();
    expect(find.text('Agregar a la venta #1'), findsOneWidget);
    await t.tap(find.text('Miel').first);
    await t.pump();
    await t.tap(find.byKey(const Key('revisar-edicion')));
    await t.pumpAndSettle();
    expect(find.text('Lo que ya tenía'), findsOneWidget);
    expect(find.text('\$ 37.000'), findsOneWidget);
    await t.tap(find.byKey(const Key('registrar')));
    await t.pumpAndSettle();
    expect(find.textContaining('Venta #1 actualizada'), findsOneWidget);
    expect(find.byKey(const Key('total-dia')), findsOneWidget);
    expect(find.text('\$ 37.000'), findsWidgets);
  });

  testWidgets('adiciones: el producto con adición queda aparte y se cobra la adición', (t) async {
    final api = await abrir(t);
    await t.tap(find.text('Miel'));
    await t.pump();
    await t.tap(find.byKey(const Key('cobrar')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('adiciones-0')));
    await t.pumpAndSettle();
    await t.tap(find.text('Chantilly').last);
    await t.pumpAndSettle();
    expect(find.text('Cobrar  \$ 22.500'), findsNothing); // seguimos en el cobro
    expect(find.text('\$ 22.500'), findsOneWidget); // 18.500 + 4.000
    await t.tap(find.byKey(const Key('registrar')));
    await t.pumpAndSettle();
    final items = api.ultimoEnvio!['items'] as List;
    expect(items.length, 2);
    expect(items.last['nota'], 'Adición: Miel');
    expect((await api.ventas()).ventas.single.resumen, '1 Miel, + Chantilly');
  });

  testWidgets('sabores al iniciar el día y elegir sabor por bola y salsa', (t) async {
    final api = await abrir(t, api: FakeApi(saboresHoy: null));
    expect(find.text('Sabores de helado de hoy'), findsOneWidget); // se pide solo al comenzar el día
    await t.tap(find.byKey(const Key('sabor-Chocolate')));
    await t.tap(find.byKey(const Key('sabor-Fresa')));
    await t.pump();
    await t.tap(find.byKey(const Key('guardar-sabores')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Banana split'), 200,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
    await t.tap(find.text('Banana split'));
    await t.pumpAndSettle();
    expect(find.text('Vainilla'), findsNothing); // solo los sabores de hoy
    await t.tap(find.text('Fresa').first); // bola 1
    await t.pump();
    await t.tap(find.text('Chocolate').at(1)); // bola 2 (el primer "Chocolate" es de la bola 1)
    await t.pump();
    await t.tap(find.text('Mora'));
    await t.pump();
    await t.tap(find.byKey(const Key('agregar-con-opciones')));
    await t.pumpAndSettle();
    await cobrarYRegistrar(t);
    expect((api.ultimoEnvio!['items'] as List).first['nota'], 'Sabores: Fresa, Chocolate · Salsas: Mora');
  });
}
