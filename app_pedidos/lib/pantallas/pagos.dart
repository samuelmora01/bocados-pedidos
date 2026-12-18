import 'package:flutter/material.dart';

import '../api.dart';
import '../formato.dart';
import '../tema.dart';
import 'comunes.dart';
import 'escaner.dart';

double _d(Object? v) => v == null ? 0 : (v as num).toDouble();

/// Saca el valor del contenido del código (p. ej. QR de factura electrónica: "ValTotFac:85000.00").
String adivinarValor(String texto) {
  final m = RegExp(
    r'(?:valtotfac|valtot|valorpagar|valor\s*total|total\s*a\s*pagar|valor|total|monto|vr)\s*[:=]?\s*\$?\s*([0-9][0-9.,]{2,})',
    caseSensitive: false,
  ).firstMatch(texto);
  if (m == null) return '';
  var n = m[1]!;
  if (RegExp(r'[.,]\d{2}$').hasMatch(n)) n = n.substring(0, n.length - 3); // centavos
  n = n.replaceAll(RegExp('[.,]'), '');
  final v = int.tryParse(n) ?? 0;
  return v > 0 ? '$v' : '';
}

/// Adivina el proveedor por su nombre dentro del código.
String? adivinarProveedor(String texto, List<String> proveedores) {
  final t = normalizar(texto);
  const alias = {'aurora': 'Panadería Aurora', 'monteverde': 'Lácteos Monteverde', 'mayorista': 'Mayorista Central'};
  for (final e in alias.entries) {
    if (t.contains(e.key) && proveedores.contains(e.value)) return e.value;
  }
  for (final p in proveedores) {
    if (normalizar(p).split(RegExp(r'\s+')).any((w) => w.length > 4 && t.contains(w))) return p;
  }
  return null;
}

/// Pagos del día: proveedores (escaneando el recibo o sin recibo), gastos y nómina.
/// Todo entra solo en el cierre del día y en el Excel del cuadre.
class PagosPage extends StatefulWidget {
  const PagosPage({super.key, required this.api, required this.fecha});
  final Api api;
  final String fecha;

  @override
  State<PagosPage> createState() => _PagosPageState();
}

class _PagosPageState extends State<PagosPage> {
  Map<String, dynamic>? _p;
  String? _error;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final p = await widget.api.pedir('GET', '/api/pagos?fecha=${widget.fecha}') as Map<String, dynamic>;
      if (mounted)
        setState(() {
          _p = p;
          _error = null;
        });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    }
  }

  Map<String, List<String>> get _conceptos => (_p!['conceptos'] as Map).map((k, v) => MapEntry(k as String, (v as List).cast<String>()));
  bool get _cerrado => _p!['cerrado'] == true;

  Future<void> _hacer(Future<void> Function() accion, String ok) async {
    setState(() => _ocupado = true);
    try {
      await accion();
      if (mounted) avisar(context, ok);
      await _cargar();
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _escanear() async {
    final c = await Navigator.push<CodigoLeido>(context, MaterialPageRoute(builder: (_) => const EscanerPage()));
    if (c == null || !mounted) return;
    Map<String, dynamic> v;
    try {
      v = await widget.api.pedir('GET', '/api/recibos/verificar?codigo=${Uri.encodeQueryComponent(c.texto)}') as Map<String, dynamic>;
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
      return;
    }
    if (!mounted) return;
    if (v['existe'] == true) {
      final r = v['recibo'] as Map;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Marca.error, size: 40),
          title: const Text('Este recibo YA se registró'),
          content: Text(
            '${fechaCorta(r['fecha'] as String)}\n${r['proveedor']} · ${dinero(_d(r['valor']))}\n\nNo se puede registrar dos veces.',
            style: const TextStyle(fontSize: 17),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
        ),
      );
      return;
    }
    final proveedores = _conceptos['Costos'] ?? const <String>[];
    final p = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DialogoPago(conceptos: _conceptos, codigo: c.texto, concepto: adivinarProveedor(c.texto, proveedores), valor: adivinarValor(c.texto)),
    );
    if (p == null) return;
    await _hacer(
      () => widget.api.pedir('POST', '/api/recibos', {
        'codigo': c.texto,
        'formato': c.formato,
        'proveedor': p['concepto'],
        'valor': p['valor'],
        'fecha': widget.fecha,
        'notas': p['notas'] ?? '',
      }),
      'Pago guardado',
    );
  }

  Future<void> _sinRecibo() async {
    final p = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DialogoPago(conceptos: _conceptos),
    );
    if (p == null) return;
    await _hacer(() => widget.api.pedir('POST', '/api/pagos', {...p, 'fecha': widget.fecha}), 'Pago guardado');
  }

  Future<void> _borrar(Map<String, dynamic> g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Quitar este pago?'),
        content: Text(
          '${g['concepto']} · ${dinero(_d(g['valor']))}'
          '${g['recibo_id'] != null ? '\n\nEl recibo se podrá volver a escanear.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('No')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Marca.error),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Sí, quitar'),
          ),
        ],
      ),
    );
    if (ok == true) await _hacer(() => widget.api.pedir('DELETE', '/api/pagos/${g['id']}'), 'Pago quitado');
  }

  static IconData _icono(Map<String, dynamic> g) => g['recibo_id'] != null
      ? Icons.qr_code_2
      : g['turno_id'] != null
      ? Icons.badge_outlined
      : g['grupo'] == 'Costos'
      ? Icons.local_shipping_outlined
      : Icons.receipt_outlined;

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final pagos = p == null ? const <Map<String, dynamic>>[] : [for (final g in p['pagos'] as List) Map<String, dynamic>.from(g as Map)];
    return Scaffold(
      appBar: AppBar(
        title: Text('Pagos · ${fechaCorta(widget.fecha)}', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: p == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : Mensaje(icono: Icons.wifi_off, texto: _error!))
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                children: [
                  if (_cerrado)
                    const Card(
                      color: Marca.okSuave,
                      child: ListTile(
                        leading: Icon(Icons.lock, color: Marca.ok),
                        title: Text('El cierre de este día ya está confirmado', style: TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('Para cambiar los pagos, toca «Corregir» en el cierre.'),
                      ),
                    )
                  else ...[
                    FilledButton.icon(
                      key: const Key('escanear-recibo'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(60),
                        textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                      ),
                      onPressed: _ocupado ? null : _escanear,
                      icon: const Icon(Icons.qr_code_scanner, size: 28),
                      label: const Text('Escanear recibo'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('pago-sin-recibo'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: _ocupado ? null : _sinRecibo,
                      icon: const Icon(Icons.add),
                      label: const Text('Pago a proveedor sin recibo', style: TextStyle(fontSize: 16)),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TituloSeccion('Pagos del día (${pagos.length})', derecha: dinero(_d(p['total']))),
                  if (pagos.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Aún no hay pagos este día.', style: TextStyle(fontSize: 16, color: Marca.gris)),
                    ),
                  for (final g in pagos)
                    Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        leading: Icon(_icono(g), color: Marca.turquesaOscuro),
                        title: Text('${g['concepto']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        subtitle: Text(
                          [g['grupo'] == 'Costos' ? 'Proveedor' : 'Gasto', if ('${g['notas'] ?? ''}'.isNotEmpty) '${g['notas']}'].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(dinero(_d(g['valor'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                            if (!_cerrado) IconButton(tooltip: 'Quitar', icon: const Icon(Icons.close), onPressed: _ocupado ? null : () => _borrar(g)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Diálogo para anotar un pago: proveedor o gasto, valor y notas. Si viene de un recibo, muestra el código leído.
class DialogoPago extends StatefulWidget {
  const DialogoPago({super.key, required this.conceptos, this.codigo, this.concepto, this.valor = ''});
  final Map<String, List<String>> conceptos;
  final String? codigo, concepto;
  final String valor;

  @override
  State<DialogoPago> createState() => _DialogoPagoState();
}

class _DialogoPagoState extends State<DialogoPago> {
  String grupo = 'Costos';
  String? concepto;
  late final _valor = TextEditingController(text: widget.valor.isEmpty ? '' : miles(leerPesos(widget.valor)));
  final _otro = TextEditingController();
  final _notas = TextEditingController();

  @override
  void initState() {
    super.initState();
    concepto = widget.concepto;
  }

  @override
  void dispose() {
    _valor.dispose();
    _otro.dispose();
    _notas.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recibo = widget.codigo != null;
    final lista = widget.conceptos[grupo] ?? const [];
    final valor = leerPesos(_valor.text);
    final nombre = concepto == 'Otro…' ? _otro.text.trim() : concepto;
    return AlertDialog(
      title: Text(recibo ? 'Pago con recibo' : 'Pago a proveedor'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (recibo)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(color: Marca.superficie2, borderRadius: BorderRadius.circular(10)),
                child: Text('Código: ${widget.codigo}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
              ),
            DropdownButtonFormField<String>(
              key: const Key('concepto'),
              initialValue: concepto,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '¿A qué proveedor?'),
              items: [
                for (final c in [...lista, 'Otro…']) DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => concepto = v),
            ),
            if (concepto == 'Otro…')
              TextField(
                controller: _otro,
                decoration: const InputDecoration(labelText: 'Nombre'),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('valor-pago'),
              controller: _valor,
              keyboardType: TextInputType.number,
              inputFormatters: const [PesosFormatter()],
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(labelText: 'Valor pagado', prefixText: '\$ '),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _notas,
              decoration: const InputDecoration(labelText: 'Notas (opcional)', hintText: 'Ej: factura 1234'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          key: const Key('guardar-pago'),
          onPressed: (nombre == null || nombre.isEmpty || valor <= 0)
              ? null
              : () => Navigator.pop(context, {'grupo': grupo, 'concepto': nombre, 'valor': valor, 'notas': _notas.text.trim()}),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
