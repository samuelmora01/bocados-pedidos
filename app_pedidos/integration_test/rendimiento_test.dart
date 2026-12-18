// Mide tiempos de cuadro REALES en el dispositivo (CPU y GPU).
//
// En un celular Android de gama baja conectado por USB:
//   flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/rendimiento_test.dart
//
// Resultado: build/rendimiento/*.timeline_summary.json. Para que se sienta fluido a 60 Hz,
// "average_frame_build_time_millis" y "average_frame_rasterizer_time_millis" deben estar
// por debajo de ~8 ms y "missed_frame_build_budget_count" debe ser bajo.
import 'package:bocados_pedidos/almacen.dart';
import 'package:bocados_pedidos/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/fake_api.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> abrir(WidgetTester t, FakeApi api) async {
    await t.pumpWidget(BocadosApp(almacen: AlmacenMemoria(), servidorInicial: 'http://prueba', crearApi: (_) => api, usarEventos: false));
    await t.pumpAndSettle();
  }

  testWidgets('vender: tocar productos, desplazar la carta y registrar', (t) async {
    await abrir(t, FakeApi(productos: 65, masVendidos: const [1, 2, 3, 4]));
    await binding.traceAction(() async {
      final tarjetas = find.byType(InkWell);
      for (var i = 0; i < 12; i++) {
        await t.tap(find.text('Miel').first);
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.fling(find.byType(CustomScrollView).first, const Offset(0, -1200), 2500);
      await t.pumpAndSettle();
      await t.fling(find.byType(CustomScrollView).first, const Offset(0, 1200), 2500);
      await t.pumpAndSettle();
      expect(tarjetas, findsWidgets);
      await t.tap(find.byKey(const Key('cobrar')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('registrar')));
      await t.pumpAndSettle();
    }, reportKey: 'vender');
  });

  testWidgets('resumen de un día con 400 ventas: abrir y desplazar', (t) async {
    await abrir(t, FakeApi(productos: 65, ventasIniciales: 400));
    await binding.traceAction(() async {
      await t.tap(find.byIcon(Icons.bar_chart_outlined));
      await t.pumpAndSettle();
      final lista = find.byType(CustomScrollView).last;
      for (var i = 0; i < 8; i++) {
        await t.fling(lista, const Offset(0, -1400), 3000);
        await t.pumpAndSettle();
      }
      for (var i = 0; i < 8; i++) {
        await t.fling(lista, const Offset(0, 1400), 3000);
        await t.pumpAndSettle();
      }
    }, reportKey: 'resumen_dia');
  });
}
