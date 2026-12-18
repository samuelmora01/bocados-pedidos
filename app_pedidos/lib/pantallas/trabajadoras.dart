import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../formato.dart';
import '../tema.dart';
import 'comunes.dart';

double _d(Object? v) => v == null ? 0 : (v as num).toDouble();

String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "08:00" → "8:00 a. m."
String horaBonita(String hhmm) {
  final p = hhmm.split(':');
  final h = int.parse(p[0]), m = p[1];
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:$m ${h < 12 ? 'a. m.' : 'p. m.'}';
}

/// Horas entre la entrada y la salida (si la salida es más temprano, el turno pasó la medianoche).
double horasEntre(TimeOfDay a, TimeOfDay b) {
  var m = (b.hour * 60 + b.minute) - (a.hour * 60 + a.minute);
  if (m <= 0) m += 24 * 60;
  return (m / 60 * 100).round() / 100;
}

/// Pago de las trabajadoras del día: hora de entrada, hora de salida y el pago según esas horas.
/// Cada pago queda en los pagos del día como "Nomina (nombre)" (igual que en el Excel).
class TrabajadorasPage extends StatefulWidget {
  const TrabajadorasPage({super.key, required this.api, required this.fecha});
  final Api api;
  final String fecha;

  @override
  State<TrabajadorasPage> createState() => _TrabajadorasPageState();
}

class _TrabajadorasPageState extends State<TrabajadorasPage> {
  Map<String, dynamic>? _t;
  String? _error;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final t = await widget.api.pedir('GET', '/api/turnos?fecha=${widget.fecha}') as Map<String, dynamic>;
      if (mounted)
        setState(() {
          _t = t;
          _error = null;
        });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    }
  }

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

  /// Agregar un turno nuevo o, con `turno`, corregir uno ya guardado.
  Future<void> _abrir([Map<String, dynamic>? turno]) async {
    final t = _t!;
    final datos = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => TurnoPage(
          nombres: (t['nombres'] as List).cast<String>(),
          valorHora: (t['valor_hora'] as Map).map((k, v) => MapEntry(k as String, _d(v))),
          turno: turno,
        ),
      ),
    );
    if (datos == null) return;
    await _hacer(
      () => turno == null
          ? widget.api.pedir('POST', '/api/turnos', {...datos, 'fecha': widget.fecha})
          : widget.api.pedir('PUT', '/api/turnos/${turno['id']}', datos),
      turno == null ? 'Pago de ${datos['nombre']} guardado' : 'Turno de ${datos['nombre']} corregido',
    );
  }

  /// Texto de la nómina del día para pegarlo donde se necesite (WhatsApp, notas…).
  String _textoNomina(List<Map<String, dynamic>> turnos) {
    final b = StringBuffer('*Nómina Bocados · ${fechaCorta(widget.fecha)}*\n');
    for (final x in turnos) {
      final vh = _d(x['valor_hora']);
      b.write(
        '\n• ${x['nombre']}: ${horaBonita(x['entrada'] as String)} a ${horaBonita(x['salida'] as String)}'
        ' (${cantidad(_d(x['horas']))} h${vh > 0 ? ' × ${dinero(vh)}' : ''}) = *${dinero(_d(x['valor']))}*',
      );
      final n = '${x['notas'] ?? ''}';
      if (n.isNotEmpty) b.write('\n   Nota: $n');
    }
    b.write('\n\n*Total: ${dinero(_d(_t!['total']))}*');
    return b.toString();
  }

  void _copiar(List<Map<String, dynamic>> turnos) {
    Clipboard.setData(ClipboardData(text: _textoNomina(turnos)));
    avisar(context, 'Nómina copiada: pégala en WhatsApp o donde la necesites');
  }

  Future<void> _borrar(Map<String, dynamic> x) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('¿Quitar el turno de ${x['nombre']}?'),
        content: Text('${dinero(_d(x['valor']))}. También se quita de los pagos del día.'),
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
    if (ok == true) await _hacer(() => widget.api.pedir('DELETE', '/api/turnos/${x['id']}'), 'Turno quitado');
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    final turnos = t == null ? const <Map<String, dynamic>>[] : [for (final x in t['turnos'] as List) Map<String, dynamic>.from(x as Map)];
    return Scaffold(
      appBar: AppBar(
        title: Text('Trabajadoras · ${fechaCorta(widget.fecha)}', style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (turnos.isNotEmpty)
            IconButton(key: const Key('copiar-nomina'), tooltip: 'Copiar nómina', icon: const Icon(Icons.copy_all_outlined), onPressed: () => _copiar(turnos)),
        ],
      ),
      body: t == null
          ? (_error == null ? const Center(child: CircularProgressIndicator()) : Mensaje(icono: Icons.wifi_off, texto: _error!))
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                FilledButton.icon(
                  key: const Key('agregar-turno'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                    textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  onPressed: _ocupado ? null : () => _abrir(),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Agregar turno y pago'),
                ),
                const SizedBox(height: 8),
                TituloSeccion('Turnos del día (${turnos.length})', derecha: dinero(_d(t['total']))),
                if (turnos.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Aún no hay turnos anotados este día.', style: TextStyle(fontSize: 16, color: Marca.gris)),
                  ),
                for (final x in turnos)
                  Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      onTap: _ocupado ? null : () => _abrir(x),
                      leading: CircleAvatar(
                        backgroundColor: Marca.superficie2,
                        child: Text(
                          '${x['nombre']}'.characters.first.toUpperCase(),
                          style: const TextStyle(fontWeight: FontWeight.w900, color: Marca.turquesaOscuro),
                        ),
                      ),
                      title: Text('${x['nombre']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                      subtitle: Text(
                        '${horaBonita(x['entrada'] as String)} a ${horaBonita(x['salida'] as String)} · ${cantidad(_d(x['horas']))} h'
                        '${_d(x['valor_hora']) > 0 ? ' × ${dinero(_d(x['valor_hora']))}' : ''}'
                        '${'${x['notas'] ?? ''}'.isNotEmpty ? '\n${x['notas']}' : ''}',
                        style: const TextStyle(fontSize: 14),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(dinero(_d(x['valor'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          IconButton(tooltip: 'Quitar', icon: const Icon(Icons.close), onPressed: _ocupado ? null : () => _borrar(x)),
                        ],
                      ),
                    ),
                  ),
                if (turnos.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: OutlinedButton.icon(
                      key: const Key('copiar-nomina-boton'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: () => _copiar(turnos),
                      icon: const Icon(Icons.copy_all_outlined),
                      label: const Text('Copiar nómina (para WhatsApp)', style: TextStyle(fontSize: 16)),
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Toca un turno para corregirlo. Cada pago aparece en «Pagos y escáner» y entra solo en el cierre del día.',
                    style: TextStyle(color: Marca.gris),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Anotar un turno: quién, desde qué hora, hasta qué hora y cuánto se le paga.
class TurnoPage extends StatefulWidget {
  const TurnoPage({super.key, required this.nombres, required this.valorHora, this.turno});
  final List<String> nombres;
  final Map<String, double> valorHora;

  /// Turno ya guardado que se va a corregir.
  final Map<String, dynamic>? turno;

  @override
  State<TurnoPage> createState() => _TurnoPageState();
}

class _TurnoPageState extends State<TurnoPage> {
  String? _nombre;
  final _otro = TextEditingController();
  final _valorHora = TextEditingController();
  final _total = TextEditingController();
  final _notas = TextEditingController();
  TimeOfDay? _entrada, _salida;
  bool _totalAMano = false;

  static TimeOfDay _leerHora(String h) => TimeOfDay(hour: int.parse(h.split(':')[0]), minute: int.parse(h.split(':')[1]));

  @override
  void initState() {
    super.initState();
    final t = widget.turno;
    if (t == null) return;
    final n = '${t['nombre']}';
    if (widget.nombres.contains(n)) {
      _nombre = n;
    } else {
      _nombre = '';
      _otro.text = n;
    }
    _entrada = _leerHora('${t['entrada']}');
    _salida = _leerHora('${t['salida']}');
    if (_d(t['valor_hora']) > 0) _valorHora.text = miles(_d(t['valor_hora']));
    _total.text = miles(_d(t['valor']));
    _totalAMano = _d(t['valor_hora']) <= 0 || (_d(t['valor']) - (_horas! * _d(t['valor_hora'])).round()).abs() >= 1;
    _notas.text = '${t['notas'] ?? ''}';
  }

  String get _quien => _nombre == '' ? _otro.text.trim() : (_nombre ?? '');
  double? get _horas => _entrada == null || _salida == null ? null : horasEntre(_entrada!, _salida!);

  /// El total se calcula solo (horas × valor hora) hasta que alguien lo cambia a mano.
  void _recalcular() {
    final h = _horas, vh = leerPesos(_valorHora.text);
    if (!_totalAMano) _total.text = h != null && vh > 0 ? miles((h * vh).round()) : '';
    setState(() {});
  }

  void _elegirNombre(String n) {
    _nombre = n;
    final vh = widget.valorHora[n];
    if (vh != null && vh > 0) _valorHora.text = miles(vh);
    _recalcular();
  }

  Future<void> _hora(bool entrada) async {
    final t = await showTimePicker(
      context: context,
      initialTime: (entrada ? _entrada : _salida) ?? (entrada ? const TimeOfDay(hour: 8, minute: 0) : TimeOfDay.now()),
      helpText: entrada ? '¿A qué hora entró?' : '¿A qué hora se fue?',
    );
    if (t == null) return;
    if (entrada) {
      _entrada = t;
    } else {
      _salida = t;
    }
    _recalcular();
  }

  @override
  void dispose() {
    _otro.dispose();
    _valorHora.dispose();
    _total.dispose();
    _notas.dispose();
    super.dispose();
  }

  Widget _botonHora(String etiqueta, TimeOfDay? t, bool entrada) => Expanded(
    child: OutlinedButton(
      key: Key(entrada ? 'hora-entrada' : 'hora-salida'),
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(72)),
      onPressed: () => _hora(entrada),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(etiqueta, style: const TextStyle(fontSize: 14, color: Marca.gris)),
          Text(t == null ? 'Elegir' : horaBonita(_hhmm(t)), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = leerPesos(_total.text);
    final listo = _quien.isNotEmpty && _horas != null && total > 0;
    const titulo = TextStyle(fontSize: 17, fontWeight: FontWeight.w800);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.turno == null ? 'Turno y pago' : 'Corregir turno', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('¿Quién trabajó?', style: titulo),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final n in widget.nombres)
                ChoiceChip(
                  label: Text(n, style: const TextStyle(fontSize: 16)),
                  selected: _nombre == n,
                  onSelected: (_) => _elegirNombre(n),
                ),
              ChoiceChip(
                label: const Text('Otra…', style: TextStyle(fontSize: 16)),
                selected: _nombre == '',
                onSelected: (_) => _elegirNombre(''),
              ),
            ],
          ),
          if (_nombre == '')
            TextField(
              key: const Key('nombre-otra'),
              controller: _otro,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nombre'),
              onChanged: (_) => setState(() {}),
            ),
          const SizedBox(height: 20),
          const Text('Horario', style: titulo),
          const SizedBox(height: 8),
          Row(children: [_botonHora('Entró', _entrada, true), const SizedBox(width: 10), _botonHora('Se fue', _salida, false)]),
          if (_horas != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${cantidad(_horas!)} horas trabajadas',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Marca.turquesaOscuro),
              ),
            ),
          const SizedBox(height: 20),
          const Text('Pago', style: titulo),
          TextField(
            key: const Key('valor-hora'),
            controller: _valorHora,
            keyboardType: TextInputType.number,
            inputFormatters: const [PesosFormatter()],
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(labelText: 'Valor de la hora', prefixText: '\$ '),
            onChanged: (_) => _recalcular(),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('total-turno'),
            controller: _total,
            keyboardType: TextInputType.number,
            inputFormatters: const [PesosFormatter()],
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Marca.turquesaOscuro),
            decoration: const InputDecoration(labelText: 'Total a pagar', prefixText: '\$ ', helperText: 'Se calcula con las horas; puedes cambiarlo.'),
            onChanged: (v) => setState(() => _totalAMano = v.isNotEmpty),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('notas-turno'),
            controller: _notas,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Notas (opcional)', hintText: 'Ej: cubrió el turno de la tarde', counterText: ''),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('guardar-turno'),
            style: FilledButton.styleFrom(
              backgroundColor: Marca.naranjaTexto,
              minimumSize: const Size.fromHeight(60),
              textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            onPressed: !listo
                ? null
                : () => Navigator.pop(context, {
                    'nombre': _quien,
                    'entrada': _hhmm(_entrada!),
                    'salida': _hhmm(_salida!),
                    'valor_hora': leerPesos(_valorHora.text),
                    'valor': total,
                    'notas': _notas.text.trim(),
                  }),
            child: Text(listo ? 'Guardar pago · ${dinero(total)}' : 'Guardar pago'),
          ),
        ],
      ),
    );
  }
}
