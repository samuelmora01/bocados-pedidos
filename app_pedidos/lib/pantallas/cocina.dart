import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../almacen.dart';
import '../estado.dart';
import '../formato.dart';
import '../modelos.dart';
import '../tema.dart';

/// true = este equipo es la pantalla de la cocina (se abre directo en "Cocina", sin Vender ni Informes).
final modoCocina = ValueNotifier<bool>(false);

/// Funciones del equipo que Flutter no trae: mantener la pantalla encendida y sonar al llegar un pedido.
/// Fuera de Android (o en las pruebas) no hacen nada.
class Equipo {
  static const _canal = MethodChannel('bocados/equipo');

  static Future<void> pantallaEncendida(bool si) async {
    try {
      await _canal.invokeMethod('pantallaEncendida', si);
    } on Object {
      // otra plataforma o pruebas
    }
  }

  static Future<void> sonar() async {
    try {
      await _canal.invokeMethod('sonar');
    } on Object {
      // otra plataforma o pruebas
    }
  }
}

/// Lo que se ajusta en la pantalla de cocina. Se guarda solo en este equipo.
class AjustesCocina {
  AjustesCocina({this.minutos = 0, this.sonido = true, Set<String>? ocultas, this.fechaListos, Set<String>? listos})
    : ocultas = ocultas ?? {},
      listos = listos ?? {};

  /// Un pedido deja de mostrarse pasados estos minutos (0 = se muestra todo el día).
  int minutos;
  bool sonido;

  /// Categorías que no se preparan en la cocina (p. ej. Bebidas): no se muestran.
  final Set<String> ocultas;

  /// Pedidos que la cocina marcó como listos (solo los del día `fechaListos`).
  String? fechaListos;
  final Set<String> listos;

  static const opcionesMinutos = [0, 30, 60, 120];

  factory AjustesCocina.leer(Almacen a) {
    final s = a.leer(Claves.cocina);
    if (s == null) return AjustesCocina();
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      return AjustesCocina(
        minutos: (j['minutos'] as num?)?.toInt() ?? 0,
        sonido: j['sonido'] != false,
        ocultas: ((j['ocultas'] as List?) ?? const []).cast<String>().toSet(),
        fechaListos: j['fecha_listos'] as String?,
        listos: ((j['listos'] as List?) ?? const []).cast<String>().toSet(),
      );
    } on Object {
      return AjustesCocina();
    }
  }

  Future<void> guardar(Almacen a) => a.guardar(
    Claves.cocina,
    jsonEncode({'minutos': minutos, 'sonido': sonido, 'ocultas': ocultas.toList(), 'fecha_listos': fechaListos, 'listos': listos.toList()}),
  );
}

/// Una línea del pedido tal como la ve la cocina: producto, lo elegido y sus adiciones.
class LineaCocina {
  LineaCocina(this.item);
  final ItemVenta item;
  final List<ItemVenta> adiciones = [];
}

/// Las líneas de una venta que le tocan a la cocina (sin las categorías ocultas).
/// Las adiciones van con el producto que las precede; si ese producto está oculto, ellas también.
List<LineaCocina> lineasCocina(Venta v, Set<String> ocultas) {
  final r = <LineaCocina>[];
  LineaCocina? ultima;
  var ultimaVisible = false;
  for (final i in v.items) {
    if (i.esAdicion) {
      if (ultima != null && ultimaVisible) {
        ultima.adiciones.add(i);
      } else if (ultima == null && !ocultas.contains(i.categoria)) {
        r.add(LineaCocina(i)); // adición suelta, sin producto antes
      }
      continue;
    }
    ultimaVisible = !ocultas.contains(i.categoria);
    ultima = LineaCocina(i);
    if (ultimaVisible) r.add(ultima);
  }
  return r;
}

/// Pantalla de cocina: hasta 6 pedidos a la vez, todos del mismo tamaño y con todo el detalle
/// (productos, sabores, adiciones y nota). Van en orden de llegada; los que no caben esperan su turno.
/// Los pedidos llegan solos y suena al llegar uno. La X lo quita de la pantalla (con Deshacer).
class CocinaPage extends StatefulWidget {
  const CocinaPage({super.key, required this.store, required this.alAjustes});
  final VentasStore store;
  final VoidCallback alAjustes;

  @override
  State<CocinaPage> createState() => _CocinaPageState();
}

class _CocinaPageState extends State<CocinaPage> {
  late final AjustesCocina _aj = AjustesCocina.leer(widget.store.almacen);
  Timer? _reloj;
  DateTime _ahora = DateTime.now();

  /// Lo que ya se vio de cada pedido ("resumen" de sus productos), para sonar solo con lo nuevo o lo cambiado.
  final Map<String, String> _vistos = {};
  final Set<String> _cambiados = {};
  bool _primeraVez = true;

  VentasStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    Equipo.pantallaEncendida(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // Cada 20 s: quita la marca de NUEVO y, si así se ajustó, oculta los pedidos viejos
    _reloj = Timer.periodic(const Duration(seconds: 20), (_) => setState(() => _ahora = DateTime.now()));
    s.addListener(_revisarNuevos);
    _revisarNuevos();
  }

  @override
  void dispose() {
    _reloj?.cancel();
    s.removeListener(_revisarNuevos);
    Equipo.pantallaEncendida(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  String _firma(Venta v) => v.anulada ? 'anulada' : '${v.resumen}|${v.notas}';

  void _revisarNuevos() {
    if (s.hoy == null) return;
    if (_aj.fechaListos != s.hoy) {
      _aj.fechaListos = s.hoy;
      _aj.listos.clear();
      unawaited(_aj.guardar(s.almacen));
    }
    var sonar = false;
    for (final v in s.ventasHoy) {
      final firma = _firma(v), antes = _vistos[v.clave];
      _vistos[v.clave] = firma;
      if (_primeraVez || antes == firma) continue;
      if (lineasCocina(v, _aj.ocultas).isEmpty) continue;
      if (_aj.minutos > 0 && DateTime.now().difference(v.creado.toLocal()).inMinutes >= _aj.minutos) continue;
      if (antes != null) _cambiados.add(v.clave);
      if (antes == null && v.anulada) continue;
      if (!_aj.listos.contains(v.clave) || antes != null) sonar = true;
    }
    _primeraVez = false;
    if (sonar && _aj.sonido) Equipo.sonar();
  }

  bool _visible(Venta v) {
    if (_aj.listos.contains(v.clave)) return false;
    if (_aj.minutos > 0 && _ahora.difference(v.creado.toLocal()).inMinutes >= _aj.minutos) return false;
    return lineasCocina(v, _aj.ocultas).isNotEmpty;
  }

  void _marcarListo(Venta v) {
    setState(() => _aj.listos.add(v.clave));
    unawaited(_aj.guardar(s.almacen));
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: const Text('Pedido quitado', style: TextStyle(fontSize: 18)),
        action: SnackBarAction(
          label: 'DESHACER',
          onPressed: () {
            setState(() => _aj.listos.remove(v.clave));
            unawaited(_aj.guardar(s.almacen));
          },
        ),
      ),
    );
  }

  Future<void> _abrirAjustes() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          void cambiar(VoidCallback f) {
            set(f);
            setState(() {});
            unawaited(_aj.guardar(s.almacen));
          }

          final cats = s.menu?.categorias ?? const <String>[];
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.9),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(20),
                children: [
                  const Text('Pantalla de cocina', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 16),
                  const Text('Quitar los pedidos solos después de', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    key: const Key('cocina-minutos'),
                    segments: [for (final m in AjustesCocina.opcionesMinutos) ButtonSegment(value: m, label: Text(m == 0 ? 'Nunca (con la X)' : '$m min'))],
                    selected: {_aj.minutos},
                    onSelectionChanged: (x) => cambiar(() => _aj.minutos = x.first),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sonar cuando llega un pedido'),
                    subtitle: const Text('Usa el volumen de alarma de la tablet'),
                    value: _aj.sonido,
                    onChanged: (x) => cambiar(() => _aj.sonido = x),
                  ),
                  TextButton.icon(onPressed: Equipo.sonar, icon: const Icon(Icons.volume_up), label: const Text('Probar sonido')),
                  const SizedBox(height: 12),
                  const Text('Qué se muestra en la cocina', style: TextStyle(fontWeight: FontWeight.w700)),
                  const Text('Quita las categorías que no prepara la cocina.', style: TextStyle(color: Marca.gris)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final cat in cats)
                        FilterChip(
                          label: Text(cat),
                          selected: !_aj.ocultas.contains(cat),
                          onSelected: (si) => cambiar(() => si ? _aj.ocultas.remove(cat) : _aj.ocultas.add(cat)),
                        ),
                    ],
                  ),
                  if (_aj.listos.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.undo),
                      label: Text('Volver a mostrar los ${_aj.listos.length} marcados como listos'),
                      onPressed: () => cambiar(_aj.listos.clear),
                    ),
                  ],
                  const SizedBox(height: 20),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.settings),
                    title: const Text('Ajustes del servidor'),
                    onTap: () {
                      Navigator.pop(c);
                      widget.alAjustes();
                    },
                  ),
                  ListTile(
                    key: const Key('salir-cocina'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.point_of_sale),
                    title: const Text('Salir del modo cocina (volver a Vender)'),
                    onTap: () {
                      Navigator.pop(c);
                      modoCocina.value = false;
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Cuántos pedidos caben a la vez en la pantalla.
  static const maximoEnPantalla = 6;

  /// Tamaño máximo de la letra según cuántos pedidos hay: con pocos, letra más grande.
  static double _letraMaxima(int n) => switch (n) {
    1 => 2.2,
    2 => 1.9,
    3 => 1.6,
    4 => 1.5,
    _ => 1.25,
  };

  /// Escala a la que cabe cada pedido en su recuadro. Todos usan la menor, para que se vean parejos.
  final Map<String, double> _cabe = {};
  bool _remedir = false;

  void _alMedir(String clave, double escala) {
    if (((_cabe[clave] ?? -1) - escala).abs() < 0.001) return;
    _cabe[clave] = escala;
    if (_remedir) return;
    _remedir = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _remedir = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        // Los más antiguos primero: se preparan en orden. Los que no caben esperan su turno.
        final todos = [
          for (final v in s.ventasHoy.reversed)
            if (_visible(v)) v,
        ];
        final enPantalla = todos.take(maximoEnPantalla).toList();
        final enEspera = todos.length - enPantalla.length;
        _cabe.removeWhere((k, _) => !enPantalla.any((v) => v.clave == k));
        final maxima = _letraMaxima(enPantalla.length);
        final comun = enPantalla.fold(maxima, (m, v) => min(m, _cabe[v.clave] ?? maxima));
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: 52,
            title: Row(
              children: [
                const Text('Cocina', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(width: 16),
                if (enEspera > 0)
                  Container(
                    key: const Key('en-espera'),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Marca.naranjaTexto, borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      enEspera == 1 ? '+1 pedido en espera' : '+$enEspera pedidos en espera',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
            ),
            actions: [
              if (!s.conectado)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: Chip(
                    avatar: Icon(Icons.wifi_off, color: Marca.error, size: 18),
                    label: Text(
                      'Sin conexión',
                      style: TextStyle(color: Marca.error, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(hora(_ahora), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              ),
              IconButton(key: const Key('ajustes-cocina'), icon: const Icon(Icons.tune), tooltip: 'Ajustes de cocina', onPressed: _abrirAjustes),
            ],
          ),
          body: enPantalla.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.restaurant, size: 72, color: Marca.grisClaro),
                      SizedBox(height: 12),
                      Text('Sin pedidos por ahora', style: TextStyle(fontSize: 24, color: Marca.gris)),
                    ],
                  ),
                )
              : LayoutBuilder(
                  builder: (context, c) {
                    final (columnas, filas) = distribucion(enPantalla.length, acostada: c.maxWidth >= c.maxHeight);
                    Widget celda(int i) {
                      if (i >= enPantalla.length) return const SizedBox.shrink();
                      final v = enPantalla[i];
                      return _TarjetaPedido(
                        key: ValueKey(v.clave),
                        venta: v,
                        lineas: lineasCocina(v, _aj.ocultas),
                        ahora: _ahora,
                        cambiado: _cambiados.contains(v.clave),
                        letraMaxima: maxima,
                        letra: comun,
                        alMedir: (e) => _alMedir(v.clave, e),
                        alQuitar: () => _marcarListo(v),
                      );
                    }

                    return Padding(
                      padding: const EdgeInsets.all(5),
                      child: Column(
                        children: [
                          for (var f = 0; f < filas; f++)
                            Expanded(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var k = 0; k < columnas; k++)
                                    Expanded(
                                      child: Padding(padding: const EdgeInsets.all(5), child: celda(f * columnas + k)),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

/// Columnas y filas para `n` pedidos (máximo 6), todos del mismo tamaño.
/// Tablet acostada: 1 → 1×1, 2 → 2×1, 3 → 3×1, 4 → 2×2, 5 y 6 → 3×2. De pie, al revés.
(int, int) distribucion(int n, {required bool acostada}) {
  final (a, b) = switch (n) {
    <= 1 => (1, 1),
    2 => (2, 1),
    3 => (3, 1),
    4 => (2, 2),
    _ => (3, 2),
  };
  return acostada ? (a, b) : (b, a);
}

class _TarjetaPedido extends StatelessWidget {
  const _TarjetaPedido({
    super.key,
    required this.venta,
    required this.lineas,
    required this.ahora,
    required this.cambiado,
    required this.letraMaxima,
    required this.letra,
    required this.alMedir,
    required this.alQuitar,
  });
  final Venta venta;
  final List<LineaCocina> lineas;
  final DateTime ahora;
  final bool cambiado;
  final double letraMaxima, letra;
  final ValueChanged<double> alMedir;
  final VoidCallback alQuitar;

  @override
  Widget build(BuildContext context) {
    final v = venta;
    final nuevo = ahora.difference(v.creado.toLocal()).inMinutes < 2 && !v.anulada;
    final color = v.anulada
        ? Marca.error
        : nuevo
        ? Marca.naranjaTexto
        : Marca.turquesaOscuro;
    final tachado = v.anulada ? TextDecoration.lineThrough : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color, width: nuevo || v.anulada ? 3 : 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
              child: ClipRect(
                child: _Encajar(
                  maxima: letraMaxima,
                  usar: letra,
                  alMedir: alMedir,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (nuevo || v.anulada || cambiado)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              if (nuevo || v.anulada) _Etiqueta(v.anulada ? 'ANULADO' : 'NUEVO', color),
                              if (cambiado && !v.anulada) const _Etiqueta('CAMBIÓ: revisar', Marca.alerta),
                            ],
                          ),
                        ),
                      for (final l in lineas)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l.item.esAdicion ? '+ ${l.item.textoAdicion}' : '${cantidad(l.item.cantidad)} × ${l.item.nombre}',
                                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, height: 1.15, decoration: tachado),
                              ),
                              if (!l.item.esAdicion && l.item.nota.isNotEmpty)
                                Text(l.item.nota, style: TextStyle(fontSize: 17, height: 1.2, decoration: tachado)),
                              for (final a in l.adiciones)
                                Text(
                                  '+ ${a.textoAdicion}',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, decoration: tachado),
                                ),
                            ],
                          ),
                        ),
                      if (v.notas.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(color: Marca.alertaSuave, borderRadius: BorderRadius.circular(8)),
                          child: Text('Nota: ${v.notas}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // La X quita el pedido de la pantalla (ya se hizo)
          IconButton(
            key: ValueKey('quitar-${v.clave}'),
            tooltip: 'Quitar (ya está listo)',
            onPressed: alQuitar,
            iconSize: 34,
            color: Marca.gris,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

class _Etiqueta extends StatelessWidget {
  const _Etiqueta(this.texto, this.color);
  final String texto;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
    child: Text(
      texto,
      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900),
    ),
  );
}

/// Dibuja el contenido del pedido lo más grande posible (hasta `maxima`) sin que se salga del recuadro:
/// lo acomoda al ancho disponible y, si no cabe a lo alto, prueba con letra más pequeña.
/// Avisa con `alMedir` a qué tamaño cabe, y se dibuja a `usar` si es menor (para que todos se vean parejos).
class _Encajar extends SingleChildRenderObjectWidget {
  const _Encajar({required this.maxima, required this.usar, required this.alMedir, required super.child});
  final double maxima, usar;
  final ValueChanged<double> alMedir;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEncajar(maxima, usar, alMedir);

  @override
  void updateRenderObject(BuildContext context, _RenderEncajar r) => r
    ..maxima = maxima
    ..usar = usar
    ..alMedir = alMedir;
}

class _RenderEncajar extends RenderProxyBox {
  _RenderEncajar(this._maxima, this._usar, this.alMedir);
  double _maxima, _usar;
  ValueChanged<double> alMedir;
  double _escala = 1;

  set maxima(double v) {
    if (v == _maxima) return;
    _maxima = v;
    markNeedsLayout();
  }

  set usar(double v) {
    if (v == _usar) return;
    _usar = v;
    markNeedsLayout();
  }

  Matrix4 get _matriz => Matrix4.diagonal3Values(_escala, _escala, 1);

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null || size.isEmpty) return;
    double medir(double e) {
      c.layout(BoxConstraints(maxWidth: size.width / e), parentUsesSize: true);
      return c.size.height * e;
    }

    // A qué escala cabe: el texto ocupa un área que crece con el cuadrado de la escala.
    var e = _maxima;
    for (var i = 0; i < 12 && e > 0.3; i++) {
      final alto = medir(e);
      if (alto <= size.height) break;
      e = max(0.3, e * min(0.97, sqrt(size.height / alto)));
    }
    final cabe = e;
    _escala = min(cabe, _usar);
    medir(_escala);
    final avisar = alMedir;
    SchedulerBinding.instance.addPostFrameCallback((_) => avisar(cabe));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    layer = context.pushTransform(needsCompositing, offset, _matriz, (ctx, o) => ctx.paintChild(c, o), oldLayer: layer as TransformLayer?);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.multiply(_matriz);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintTransform(
      transform: _matriz,
      position: position,
      hitTest: (r, p) => c.hitTest(r, position: p),
    );
  }
}
