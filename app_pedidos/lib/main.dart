import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'almacen.dart';
import 'api.dart';
import 'descubrir.dart';
import 'estado.dart';
import 'pantallas/ajustes.dart';
import 'pantallas/cocina.dart';
import 'pantallas/inicio.dart';
import 'tema.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final almacen = AlmacenPrefs(await SharedPreferences.getInstance());
  modoTema.value = ThemeMode.values.firstWhere((m) => m.name == almacen.leer(Claves.tema), orElse: () => ThemeMode.light);
  modoTema.addListener(() => almacen.guardar(Claves.tema, modoTema.value.name));
  modoCocina.value = almacen.leer(Claves.modoCocina) == '1';
  modoCocina.addListener(() => almacen.guardar(Claves.modoCocina, modoCocina.value ? '1' : '0'));
  runApp(BocadosApp(almacen: almacen, servidorInicial: almacen.leer(Claves.servidor), autoDescubrir: true));
}

class BocadosApp extends StatefulWidget {
  const BocadosApp({super.key, required this.almacen, this.servidorInicial, this.crearApi, this.usarEventos = true, this.autoDescubrir = false});

  /// Buscar el servidor solo (wifi del local o internet). En las pruebas va apagado.
  final bool autoDescubrir;
  final Almacen almacen;
  final String? servidorInicial;

  /// Permite inyectar una API falsa en las pruebas.
  final Api Function(String servidor)? crearApi;
  final bool usarEventos;

  @override
  State<BocadosApp> createState() => _BocadosAppState();
}

class _BocadosAppState extends State<BocadosApp> with WidgetsBindingObserver {
  VentasStore? _store;
  String? _servidor;
  bool _buscando = false;
  Timer? _vigia;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.servidorInicial != null) _conectar(widget.servidorInicial!);
    if (widget.autoDescubrir) {
      _buscar();
      // Si se pierde el servidor (otro wifi, cambió la dirección de internet…), se vuelve a buscar solo
      _vigia = Timer.periodic(const Duration(seconds: 90), (_) {
        if (_store == null || !_store!.conectado) _buscar();
      });
    }
  }

  /// Encuentra el servidor (wifi o internet) y se conecta, sin que nadie tenga que escribir direcciones.
  Future<void> _buscar() async {
    if (_buscando) return;
    setState(() => _buscando = true);
    try {
      final r = await Descubridor.mejor(_servidor);
      if (r != null && r != _servidor && mounted) await _cambiarServidor(r, '');
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  void _conectar(String servidor) {
    final viejo = _store;
    // El anterior se libera después del cuadro, cuando ya nadie lo escucha
    if (viejo != null) WidgetsBinding.instance.addPostFrameCallback((_) => viejo.dispose());
    _servidor = servidor;
    final api = widget.crearApi?.call(servidor) ?? HttpApi(servidor);
    _store = VentasStore(api, almacen: widget.almacen, usarEventos: widget.usarEventos)..iniciar();
  }

  Future<void> _cambiarServidor(String nuevo, String clave) async {
    claveAcceso = clave;
    await widget.almacen.guardar(Claves.clave, clave);
    await widget.almacen.guardar(Claves.servidor, nuevo);
    setState(() => _conectar(nuevo));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _store?.pausar();
    if (state == AppLifecycleState.resumed) {
      _store?.reanudar();
      if (widget.autoDescubrir && (_store == null || !_store!.conectado)) _buscar();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vigia?.cancel();
    _store?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: modoTema,
      builder: (context, modo, _) => MaterialApp(
        title: 'Bocados',
        debugShowCheckedModeBanner: false,
        theme: temaBocados(),
        darkTheme: temaBocados(oscuro: true),
        themeMode: modo,
        home: _store == null
            ? (_buscando
                  ? const _Buscando()
                  : AjustesPage(servidorActual: _servidor, alGuardar: _cambiarServidor, primeraVez: true, alBuscar: widget.autoDescubrir ? _buscar : null))
            : InicioPage(key: ObjectKey(_store), store: _store!, servidor: _servidor!, alCambiarServidor: _cambiarServidor),
      ),
    );
  }
}

/// Primera vez: mientras se encuentra el servidor.
class _Buscando extends StatelessWidget {
  const _Buscando();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LogoBocados(tamano: 30),
            const SizedBox(height: 32),
            const CircularProgressIndicator(),
            const SizedBox(height: 20),
            Text('Conectando con Bocados…', style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
    ),
  );
}
