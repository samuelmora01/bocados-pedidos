# Bocados: app de ventas (Flutter)

App para los celulares del local: registrar lo que se vende en el día (reemplaza la hoja que se llenaba a mano). Tiene dos apartados: **Vender** (muy simple: tocar productos → Cobrar → cómo pagó → Registrar venta) e **Informes** (lo vendido por producto, por método y por hora, días anteriores y ventas sin enviar). Funciona sin conexión: las ventas se guardan en el celular y se envían solas. Se conecta al servidor FastAPI por wifi (ver el README principal).

## Generar el APK (Android)

Este proyecto ya está configurado para Android:
- Permiso de Internet en la versión final.
- `http://` permitido, porque el servidor del local no tiene certificado.
- Nombre "Bocados" e ícono de marca.

**Requisito:** instalar Android Studio, o solo las *command line tools*, y aceptar las licencias:

```bash
flutter doctor --android-licenses
flutter doctor            # "Android toolchain" debe aparecer con ✓
```

**Compilar**, con un APK por arquitectura para que pese menos:

```bash
flutter build apk --release --split-per-abi
```

Se generan en `build/app/outputs/flutter-apk/`:
- `app-armeabi-v7a-release.apk`: celulares viejos o muy económicos (32 bits).
- `app-arm64-v8a-release.apk`: la mayoría de los celulares actuales.

Si no sabes cuál usar, instala el `arm64` y, si el celular lo rechaza, usa el `armeabi-v7a`. Para instalarlo, pasa el archivo al celular y ábrelo (hay que permitir "instalar apps desconocidas"), o usa `adb install`.

**Primera vez en el celular:** escribe la dirección que muestra el servidor al arrancar (por ejemplo `192.168.1.20:8000`), toca **Probar conexión** y luego **Guardar**.

## Pruebas

```bash
flutter analyze
flutter test                     # lógica, flujos completos y rendimiento (36 pruebas)
```

`test/rendimiento_test.dart` vigila lo que más afecta a los celulares lentos:
- Que un día con 400 ventas construya solo las filas visibles.
- Que tocar productos en una carta de 200 responda rápido.
- Que con letra al 130% en una pantalla de 320×568 nada se desborde.
- Que registrar una venta no vuelva a descargar toda la lista.

### Medir en un celular de gama baja real (recomendado antes de entregar)

Conecta el celular por USB con la depuración USB activada y ejecuta:

```bash
flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/rendimiento_test.dart
```

Los resultados quedan en `build/rendimiento/*.timeline_summary.json`. A 60 Hz cada cuadro tiene 16 ms. Revisa estos valores:

| Valor | Meta |
|---|---|
| `average_frame_build_time_millis` | < 8 ms |
| `average_frame_rasterizer_time_millis` | < 8 ms |
| `missed_frame_build_budget_count` | cerca de 0 |

En un Mac Intel dieron 1,5–2,3 ms de promedio y 0–1 cuadros lentos.

## Estructura

```
lib/main.dart                  arranque y ciclo de vida (pausa la conexión en segundo plano)
lib/tema.dart                  colores de marca y tema liviano
lib/modelos.dart               Venta, Producto, Carrito, resumen del día (lógica pura)
lib/api.dart                   cliente HTTP + eventos en vivo
lib/almacen.dart               carta y ventas sin enviar guardadas en el celular
lib/estado.dart                ventas, cola sin conexión, eventos, cambio de día
lib/pantallas/vender.dart      apartado Vender (simple)
lib/pantallas/dia.dart         apartado Informes
lib/pantallas/inicio.dart      barra con los dos apartados
lib/pantallas/ajustes.dart     dirección del servidor y modo cocina
lib/pantallas/cocina.dart      pantalla de cocina (pedidos en vivo, sonido, pantalla encendida)
```
