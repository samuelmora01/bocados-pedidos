// Guarda los tiempos de cuadro medidos en el dispositivo en build/rendimiento/*.json
import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        if (data == null) return;
        for (final e in data.entries) {
          final timeline = driver.Timeline.fromJson(e.value as Map<String, dynamic>);
          final resumen = driver.TimelineSummary.summarize(timeline);
          await resumen.writeTimelineToFile(e.key, pretty: true, includeSummary: true, destinationDirectory: 'build/rendimiento');
        }
      },
    );
