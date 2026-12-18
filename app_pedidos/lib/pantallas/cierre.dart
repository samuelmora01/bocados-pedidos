import 'package:flutter/material.dart';

import '../api.dart';
import '../formato.dart';
import '../tema.dart';
import 'comunes.dart';
import 'pagos.dart';

double _d(Object? v) => v == null ? 0 : (v as num).toDouble();

/// Cierre del día: lo mismo que se anotaba en el Excel "Cuadre caja".
/// Las ventas llegan solas de la app y los pagos de "Pagos y escáner" / "Pago trabajadoras";
/// aquí solo se revisa y se confirma (la base y los otros ingresos ya no se usan; se conservan como estén). Resultado = subtotal del Excel:
///   resultado = saldo anterior + ventas + ingresos − pagos
/// (Ya no se cuentan billetes, monedas, dinero a consignar ni ahorro: se guardan en 0.)
class CierrePage extends StatefulWidget {
  const CierrePage({super.key, required this.api, required this.fecha});
  final Api api;
  final String fecha;

  @override
  State<CierrePage> createState() => _CierrePageState();
}

class _CierrePageState extends State<CierrePage> {
  Map<String, dynamic>? _c;
  String? _error;
  bool _guardando = false;
  final _campos = <String, TextEditingController>{};
  List<Map<String, dynamic>> _pagos = [];
  static const _sinUso = ['consignar', 'billetes', 'monedas', 'ahorro']; // se conservan como estén (días importados)

  static const _ingresosExtra = {'ventas_aliadas': 'Ventas aliadas', 'prestamos': 'Préstamos', 'anticipos': 'Anticipos', 'otros_ingresos': 'Otros ingresos'};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      _usar(await widget.api.cierre(widget.fecha));
    } on ApiError catch (e) {
      setState(() => _error = e.mensaje);
    }
  }

  void _usar(Map<String, dynamic> c) {
    for (final k in ['base', 'anchetas', ..._ingresosExtra.keys]) {
      final v = _d(c[k]);
      (_campos[k] ??= TextEditingController()).text = v == 0 ? '' : miles(v);
    }
    setState(() {
      _c = c;
      _error = null;
      _pagos = [for (final e in (c['egresos'] as List)) Map<String, dynamic>.from(e as Map)];
    });
  }

  double _v(String k) => leerPesos(_campos[k]?.text ?? '');
  double get _pagosTotal => _pagos.fold(0.0, (s, e) => s + _d(e['valor']));
  double get _ventas => _d(_c!['venta_dia']);
  double get _saldo => _d(_c!['saldo_anterior']);
  double get _ingresos => _v('anchetas') + _ingresosExtra.keys.fold(0.0, (s, k) => s + _v(k));
  double get _resultado => _saldo + _ventas + _ingresos - _pagosTotal; // = subtotal del Excel
  bool get _confirmado => _c!['confirmado'] == true;

  Future<void> _guardar({required bool confirmar}) async {
    if (confirmar) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('¿Confirmar el cierre del día?'),
          content: Text('Resultado del día: ${dinero(_resultado)}\n\nQuedará guardado en las cuentas y en el Excel.', style: const TextStyle(fontSize: 17)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Revisar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sí, confirmar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _guardando = true);
    try {
      final c = await widget.api.guardarCierre(widget.fecha, {
        for (final k in _campos.keys) k: _v(k),
        for (final k in _sinUso) k: _d(_c![k]),
        'confirmar': confirmar,
      });
      _usar(c);
      if (mounted) avisar(context, confirmar ? 'Día cerrado' : 'Cierre guardado (sin confirmar)');
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _reabrir() async {
    try {
      _usar(await widget.api.reabrirCierre(widget.fecha));
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    }
  }

  /// Los pagos se manejan en su propia pantalla; al volver se recarga el cierre.
  Future<void> _abrirPagos() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PagosPage(api: widget.api, fecha: widget.fecha),
      ),
    );
    if (mounted) await _cargar();
  }

  @override
  void dispose() {
    for (final c in _campos.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _fila(String a, double v, {bool fuerte = false, Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            a,
            style: TextStyle(fontSize: fuerte ? 18 : 16, fontWeight: fuerte ? FontWeight.w800 : FontWeight.w500),
          ),
        ),
        Text(
          dinero(v),
          style: TextStyle(fontSize: fuerte ? 20 : 16, fontWeight: FontWeight.w800, color: color),
        ),
      ],
    ),
  );

  Widget _tarjeta(String titulo, List<Widget> hijos) => Card(
    margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(titulo, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          ...hijos,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      appBar: AppBar(
        title: Text('Cierre · ${fechaCorta(widget.fecha)}', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: c == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : Mensaje(icono: Icons.wifi_off, texto: _error!))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (_confirmado)
                  Container(
                    color: Marca.okSuave,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        const Icon(Icons.lock, color: Marca.ok),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Día cerrado',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Marca.ok),
                          ),
                        ),
                        TextButton(onPressed: _reabrir, child: const Text('Corregir')),
                      ],
                    ),
                  ),
                _tarjeta('1. Ventas del día', [_fila('Ventas registradas', _ventas, fuerte: true), if (_saldo != 0) _fila('Saldo del día anterior', _saldo)]),
                _tarjeta('2. Pagos del día', [
                  if (_pagos.isEmpty) const Text('No hay pagos anotados.', style: TextStyle(fontSize: 16, color: Marca.gris)),
                  for (final e in _pagos) _fila('${e['concepto']}', _d(e['valor'])),
                  if (_pagos.isNotEmpty) ...[const Divider(), _fila('Total pagos', _pagosTotal, fuerte: true)],
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    key: const Key('ver-pagos'),
                    onPressed: _abrirPagos,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Pagos y escáner de recibos', style: TextStyle(fontSize: 16)),
                  ),
                ]),
                _tarjeta('Resultado del día', [
                  _fila('Ventas', _ventas + _ingresos + _saldo),
                  _fila('Pagos', -_pagosTotal),
                  const Divider(),
                  _fila('Queda', _resultado, fuerte: true, color: _resultado < 0 ? Marca.error : Marca.turquesaOscuro),
                ]),
                if (!_confirmado)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(
                          key: const Key('confirmar-cierre'),
                          style: FilledButton.styleFrom(
                            backgroundColor: Marca.naranjaTexto,
                            minimumSize: const Size.fromHeight(60),
                            textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                          ),
                          onPressed: _guardando ? null : () => _guardar(confirmar: true),
                          child: Text(_guardando ? 'Guardando…' : 'Confirmar cierre del día'),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _guardando ? null : () => _guardar(confirmar: false),
                          child: const Text('Guardar sin confirmar', style: TextStyle(fontSize: 16)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
