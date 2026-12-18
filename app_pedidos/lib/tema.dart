import 'package:flutter/material.dart';

/// Colores tomados del logo de Bocados ("BOCADOS – Sanduches & Helados").
class Marca {
  static const turquesa = Color(0xFF00A49C); // letras del logo
  static const turquesaOscuro = Color(0xFF008074); // sombra del logo
  static const turquesaTexto = Color(0xFF00857E); // turquesa con contraste AA sobre blanco
  static const naranja = Color(0xFFE8803F); // el "&" del logo (decorativo)
  static const naranjaTexto = Color(0xFFBC5A1F); // misma familia, contraste AA con blanco: botones y precios
  static const carbon = Color(0xFF1C1C1C); // "SANDUCHES & HELADOS"
  static const fondo = Color(0xFFF6FBFA);
  static const superficie2 = Color(0x2900A49C); // turquesa translúcido: se ve bien en claro y en oscuro
  static const gris = Color(0xFF6F7F7D); // texto secundario (legible en claro y en oscuro)
  static const grisClaro = Color(0xFF93A3A1);
  static const okSuave = Color(0x332E7D4F);
  static const alertaSuave = Color(0x33E8803F);
  static const borde = Color(0xFFD3E5E2);
  static const ok = Color(0xFF2E7D4F);
  static const alerta = Color(0xFFB25F12);
  static const error = Color(0xFFB3261E);
  static const info = Color(0xFF285E9E);
}

/// Modo claro / oscuro elegido en Ajustes (se guarda en el celular).
final modoTema = ValueNotifier<ThemeMode>(ThemeMode.light);

/// Tema liviano: sin sombras ni efectos costosos (pensado para celulares de gama baja).
ThemeData temaBocados({bool oscuro = false}) {
  final superficie = oscuro ? const Color(0xFF1A2322) : Colors.white;
  final texto = oscuro ? const Color(0xFFE6EFEE) : Marca.carbon;
  final fondo = oscuro ? const Color(0xFF111817) : Marca.fondo;
  final esquema = ColorScheme.fromSeed(
    seedColor: Marca.turquesa,
    brightness: oscuro ? Brightness.dark : Brightness.light,
    primary: oscuro ? Marca.turquesa : Marca.turquesaTexto,
    onPrimary: Colors.white,
    secondary: Marca.naranjaTexto,
    onSecondary: Colors.white,
    surface: superficie,
    onSurface: texto,
    error: oscuro ? const Color(0xFFF2B8B5) : Marca.error,
  );
  final borde = BorderSide(color: oscuro ? const Color(0xFF2D3D3B) : Marca.borde);
  return ThemeData(
    useMaterial3: true,
    brightness: oscuro ? Brightness.dark : Brightness.light,
    colorScheme: esquema,
    scaffoldBackgroundColor: fondo,
    canvasColor: fondo,
    // Sin animación de "salpicado" al tocar: es de lo que más cuesta en GPUs débiles.
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.standard,
    appBarTheme: AppBarTheme(
      backgroundColor: superficie,
      foregroundColor: texto,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: borde),
    ),
    cardTheme: CardThemeData(
      color: superficie,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.all(Radius.circular(12)), side: borde),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: texto,
        side: borde,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: superficie,
      isDense: true,
      border: OutlineInputBorder(borderRadius: const BorderRadius.all(Radius.circular(10)), borderSide: borde),
      enabledBorder: OutlineInputBorder(borderRadius: const BorderRadius.all(Radius.circular(10)), borderSide: borde),
    ),
    chipTheme: ChipThemeData(side: borde, showCheckmark: false),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: superficie, indicatorColor: Marca.superficie2),
    dividerTheme: DividerThemeData(color: borde.color),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(backgroundColor: Marca.naranja, foregroundColor: Colors.white, elevation: 2),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: fondo, showDragHandle: true),
    dialogTheme: DialogThemeData(backgroundColor: superficie),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Logo en texto (evita cargar imágenes): "BOCADOS" turquesa + "SANDUCHES & HELADOS".
class LogoBocados extends StatelessWidget {
  const LogoBocados({super.key, this.tamano = 22});
  final double tamano;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'BOCADOS',
          style: TextStyle(fontSize: tamano, fontWeight: FontWeight.w900, color: Marca.turquesa, letterSpacing: 1, height: 1),
        ),
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'SANDUCHES '),
              TextSpan(
                text: '&',
                style: TextStyle(color: Marca.naranja, fontWeight: FontWeight.w900, fontSize: tamano * .5),
              ),
              const TextSpan(text: ' HELADOS'),
            ],
          ),
          style: TextStyle(fontSize: tamano * .38, color: Theme.of(context).colorScheme.onSurface, letterSpacing: 1.2, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
