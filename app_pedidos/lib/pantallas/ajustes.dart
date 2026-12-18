import 'package:flutter/material.dart';

import '../api.dart';
import '../estado.dart';
import '../tema.dart';
import 'cocina.dart';

/// Dirección del servidor (el computador del local donde corre FastAPI).
class AjustesPage extends StatefulWidget {
  const AjustesPage({super.key, required this.alGuardar, this.servidorActual, this.primeraVez = false, this.store, this.alBuscar});

  /// Buscar el servidor automáticamente (wifi o internet).
  final Future<void> Function()? alBuscar;
  final String? servidorActual;
  final VentasStore? store;
  final Future<void> Function(String servidor, String clave) alGuardar;
  final bool primeraVez;

  @override
  State<AjustesPage> createState() => _AjustesPageState();
}

class _AjustesPageState extends State<AjustesPage> {
  late final _ctrl = TextEditingController(text: widget.servidorActual ?? 'http://192.168.1.');
  late final _clave = TextEditingController(text: claveAcceso);
  String? _resultado;
  bool _ok = false, _probando = false;

  /// "192.168.1.20" → http://192.168.1.20:8000 (wifi del local); "algo.trycloudflare.com" → https://… (internet).
  String get _url {
    var u = _ctrl.text.trim().replaceAll(RegExp(r'/+$'), '');
    final host = u.replaceFirst(RegExp(r'^https?://'), '').split(RegExp('[:/]')).first;
    final local = host == 'localhost' || RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host);
    if (!u.startsWith('http')) u = '${local ? 'http' : 'https'}://$u';
    if (local && !RegExp(r':\d+$').hasMatch(u)) u = '$u:8000';
    return u;
  }

  Future<void> _probar() async {
    setState(() {
      _probando = true;
      _resultado = null;
    });
    final api = HttpApi(_url);
    try {
      final c = await api.config();
      if (!mounted) return;
      setState(() {
        _ok = true;
        _resultado = 'Conectado a ${c.negocio} (versión ${c.version})';
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _resultado = e.mensaje;
      });
    } finally {
      api.cerrar();
      if (mounted) setState(() => _probando = false);
    }
  }

  Widget _info(String a, String b) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(a, style: const TextStyle(color: Marca.gris)),
        ),
        Text(b, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    ),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    _clave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: widget.primeraVez ? const LogoBocados() : const Text('Ajustes')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.alBuscar != null) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: widget.alBuscar,
              icon: const Icon(Icons.wifi_find),
              label: const Text('Conectar automáticamente', style: TextStyle(fontSize: 17)),
            ),
            const SizedBox(height: 20),
          ],
          const Text('¿Dónde está el servidor?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text(
            'Escribe la dirección que muestra el computador del local al iniciar Bocados '
            '(por ejemplo 192.168.1.20:8000) o la dirección de internet. Normalmente no hace falta: la app lo encuentra sola.',
            style: TextStyle(color: Marca.gris),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Dirección del servidor'),
            onSubmitted: (_) => _probar(),
          ),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _probando ? null : _probar, child: Text(_probando ? 'Probando…' : 'Probar conexión')),
          if (_resultado != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _resultado!,
                style: TextStyle(color: _ok ? Marca.ok : Marca.error, fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              await widget.alGuardar(_url, _clave.text.trim());
              if (!widget.primeraVez && context.mounted) Navigator.pop(context);
            },
            child: const Text('Guardar'),
          ),
          const SizedBox(height: 28),
          const Text('Apariencia', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: modoTema,
            builder: (context, modo, _) => SegmentedButton<ThemeMode>(
              key: const Key('modo-tema'),
              segments: const [
                ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Claro')),
                ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Oscuro')),
                ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.phone_android), label: Text('Automático')),
              ],
              selected: {modo},
              onSelectionChanged: (s) => modoTema.value = s.first,
            ),
          ),
          if (widget.store != null) ...[
            const SizedBox(height: 28),
            const Text('Pantalla de cocina', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ValueListenableBuilder<bool>(
              valueListenable: modoCocina,
              builder: (context, si, _) => SwitchListTile(
                key: const Key('modo-cocina'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Usar este equipo como pantalla de cocina'),
                subtitle: const Text(
                  'Muestra los pedidos en letra grande a medida que se venden, con sonido, y deja la pantalla siempre encendida. '
                  'En este equipo no se podrá vender.',
                ),
                value: si,
                onChanged: (x) {
                  modoCocina.value = x;
                  if (x) Navigator.pop(context);
                },
              ),
            ),
            const SizedBox(height: 12),
            const Divider(),
            _info('Servidor', widget.store!.conectado ? 'Conectado · versión ${widget.store!.config?.version ?? '?'}' : 'Sin conexión'),
            _info('Ventas sin enviar', '${widget.store!.pendientes.length}'),
            _info('Carta guardada en el celular', '${widget.store!.menu?.productos.length ?? 0} productos'),
            const SizedBox(height: 8),
            const Text(
              'La app guarda la carta y las ventas hechas sin conexión en este celular. '
              'Si cambias la dirección del servidor, las ventas pendientes se envían al nuevo.',
              style: TextStyle(fontSize: 12.5, color: Marca.gris),
            ),
          ],
        ],
      ),
    );
  }
}
