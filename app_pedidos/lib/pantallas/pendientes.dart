import 'package:flutter/material.dart';

import '../api.dart';
import '../estado.dart';
import '../tema.dart';
import 'comunes.dart';

/// Pendientes: cosas que faltan (comprar, hacer, avisar…). Se anotan como tareas con casilla;
/// al marcarlas como listas salen de la lista. Todos los celulares y la web ven la misma lista.
class PendientesPage extends StatefulWidget {
  const PendientesPage({super.key, required this.store});
  final VentasStore store;

  @override
  State<PendientesPage> createState() => _PendientesPageState();
}

class _PendientesPageState extends State<PendientesPage> {
  List<Map<String, dynamic>> _abiertos = [], _hechos = [];
  String? _error;
  bool _cargado = false, _verHechos = false;
  int _version = -1;
  final _texto = TextEditingController();

  Api get api => widget.store.api;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_alCambiarStore);
    _cargar();
  }

  /// Otro equipo cambió la lista (evento en vivo): se recarga.
  void _alCambiarStore() {
    if (widget.store.versionPendientes != _version) _cargar();
  }

  Future<void> _cargar() async {
    _version = widget.store.versionPendientes;
    try {
      final d = await api.pedir('GET', '/api/pendientes') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _abiertos = [for (final x in d['pendientes'] as List) Map<String, dynamic>.from(x as Map)];
        _hechos = [for (final x in d['hechos'] as List) Map<String, dynamic>.from(x as Map)];
        _error = null;
        _cargado = true;
      });
      widget.store.numPendientes = _abiertos.length;
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    }
  }

  Future<void> _hacer(Future<void> Function() accion) async {
    try {
      await accion();
      await _cargar();
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    }
  }

  Future<void> _agregar() async {
    final t = _texto.text.trim();
    if (t.isEmpty) return;
    _texto.clear();
    await _hacer(() => api.pedir('POST', '/api/pendientes', {'texto': t}));
  }

  Future<void> _marcar(Map<String, dynamic> p, bool hecho) async {
    // Se quita de la lista al instante; si falla, vuelve al recargar
    setState(() {
      (hecho ? _abiertos : _hechos).removeWhere((x) => x['id'] == p['id']);
      (hecho ? _hechos : _abiertos).insert(0, {...p, 'hecho': hecho ? 1 : 0});
    });
    await _hacer(() => api.pedir('PATCH', '/api/pendientes/${p['id']}', {'hecho': hecho}));
    if (hecho && mounted) {
      avisar(
        context,
        'Listo: ${p['texto']}',
        accion: SnackBarAction(label: 'Deshacer', onPressed: () => _marcar(p, false)),
      );
    }
  }

  Future<void> _editar(Map<String, dynamic> p) async {
    final texto = TextEditingController(text: '${p['texto']}');
    final notas = TextEditingController(text: '${p['notas'] ?? ''}');
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Pendiente'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: texto,
              autofocus: true,
              maxLength: 200,
              decoration: const InputDecoration(labelText: '¿Qué falta?', counterText: ''),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: notas,
              maxLines: 3,
              minLines: 1,
              maxLength: 300,
              decoration: const InputDecoration(labelText: 'Notas (opcional)', counterText: ''),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, 'borrar'),
            child: const Text('Borrar', style: TextStyle(color: Marca.error)),
          ),
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, 'guardar'), child: const Text('Guardar')),
        ],
      ),
    );
    if (r == 'guardar' && texto.text.trim().isNotEmpty) {
      await _hacer(() => api.pedir('PATCH', '/api/pendientes/${p['id']}', {'texto': texto.text.trim(), 'notas': notas.text.trim()}));
    } else if (r == 'borrar') {
      await _hacer(() => api.pedir('DELETE', '/api/pendientes/${p['id']}'));
    }
    texto.dispose();
    notas.dispose();
  }

  @override
  void dispose() {
    widget.store.removeListener(_alCambiarStore);
    _texto.dispose();
    super.dispose();
  }

  Widget _fila(Map<String, dynamic> p, bool hecho) {
    final notas = '${p['notas'] ?? ''}';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        key: Key('pendiente-${p['id']}'),
        contentPadding: const EdgeInsets.only(left: 4, right: 12),
        leading: Transform.scale(
          scale: 1.4,
          child: Checkbox(value: hecho, activeColor: Marca.ok, onChanged: (v) => _marcar(p, v ?? false)),
        ),
        title: Text(
          '${p['texto']}',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, decoration: hecho ? TextDecoration.lineThrough : null, color: hecho ? Marca.gris : null),
        ),
        subtitle: notas.isEmpty ? null : Text(notas, style: const TextStyle(fontSize: 15)),
        onTap: () => _editar(p),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pendientes', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [IndicadorConexion(store: widget.store)],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('nuevo-pendiente'),
                    controller: _texto,
                    maxLength: 200,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(fontSize: 18),
                    decoration: const InputDecoration(hintText: '¿Qué falta? Ej: comprar leche', counterText: ''),
                    onSubmitted: (_) => _agregar(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('agregar-pendiente'),
                  style: FilledButton.styleFrom(minimumSize: const Size(56, 52), backgroundColor: Marca.naranjaTexto),
                  onPressed: _agregar,
                  child: const Icon(Icons.add, size: 28),
                ),
              ],
            ),
          ),
          Expanded(
            child: !_cargado
                ? (_error == null ? const Center(child: CircularProgressIndicator()) : Mensaje(icono: Icons.wifi_off, texto: _error!))
                : RefreshIndicator(
                    onRefresh: _cargar,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                      children: [
                        if (_abiertos.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'No hay pendientes 🎉',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 18, color: Marca.gris),
                            ),
                          ),
                        for (final p in _abiertos) _fila(p, false),
                        if (_hechos.isNotEmpty) ...[
                          TextButton.icon(
                            onPressed: () => setState(() => _verHechos = !_verHechos),
                            icon: Icon(_verHechos ? Icons.expand_less : Icons.expand_more),
                            label: Text('Listos en los últimos días (${_hechos.length})'),
                          ),
                          if (_verHechos)
                            for (final p in _hechos) _fila(p, true),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
