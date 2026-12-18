import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../estado.dart';
import '../formato.dart';
import '../modelos.dart';
import '../tema.dart';
import 'comunes.dart';
import 'opciones.dart';

/// Pantalla principal: lo más simple posible (la usan personas mayores).
/// Tocar productos → "Cobrar" → elegir cómo pagó → "Registrar venta". Nada más.
/// Todo lo adicional (totales, resúmenes, días anteriores…) está en "Informes".
class VenderPage extends StatefulWidget {
  const VenderPage({super.key, required this.store, required this.alAjustes, this.editando});
  final VentasStore store;
  final VoidCallback alAjustes;

  /// Venta ya registrada a la que se le agregan o quitan productos (desde Informes).
  final Venta? editando;

  @override
  State<VenderPage> createState() => _VenderPageState();
}

class _VenderPageState extends State<VenderPage> {
  final c = Carrito();
  String _cat = '';
  String? _busqueda; // null = sin buscar; texto = buscando
  ResultadoVenta? _ultima;
  Timer? _vencerUltima;
  bool _deshaciendo = false;

  VentasStore get s => widget.store;
  bool get _editando => widget.editando != null;
  late final List<ItemVenta> _previos = [...?widget.editando?.items];
  double get _totalEdicion => _previos.fold(0.0, (t, i) => t + i.total) + c.total;

  Future<void> _agregar(Producto p) async {
    HapticFeedback.selectionClick();
    final o = s.menu!.opciones[p.id];
    if (o != null) {
      // Lleva sabores, frutas, salsas o toppings: se eligen ahora y queda en su propia línea
      final sel = await elegirOpciones(context, s, p, o);
      if (sel == null || !mounted) return;
      setState(() {
        c.agregarCon(p, sel);
        _ultima = null;
      });
      return;
    }
    setState(() {
      c.agregar(p);
      _ultima = null;
    });
  }

  String? _saboresPreguntados; // fecha en que ya se pidieron los sabores

  void _abrirSabores() => Navigator.push(context, MaterialPageRoute(builder: (_) => SaboresPage(store: s)));

  Future<void> _cobrar() async {
    final r = await showModalBottomSheet<ResultadoVenta>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: CobroSheet(store: s, carrito: c, editando: widget.editando, previos: _editando ? _previos : null),
      ),
    );
    if (!mounted) return;
    if (_editando) {
      if (r != null) Navigator.pop(context, r.venta);
      setState(() {});
      return;
    }
    setState(() {
      if (r != null) {
        c.vaciar();
        _ultima = r;
        _vencerUltima?.cancel();
        // "Deshacer" solo dura un minuto, para no deshacer por accidente una venta vieja
        _vencerUltima = Timer(const Duration(minutes: 1), () {
          if (mounted) setState(() => _ultima = null);
        });
      }
    });
  }

  Future<void> _deshacer() async {
    final r = _ultima;
    if (r == null) return;
    setState(() => _deshaciendo = true);
    try {
      await s.deshacer(r);
      if (!mounted) return;
      setState(() => _ultima = null);
      avisar(context, 'Venta deshecha');
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    } finally {
      if (mounted) setState(() => _deshaciendo = false);
    }
  }

  Future<bool> _confirmarBorrar() async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('¿Borrar lo que llevas?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sí, borrar')),
          ],
        ),
      ) ==
      true;

  @override
  void dispose() {
    _vencerUltima?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final menu = s.menu!;
    if (!_editando && s.necesitaSabores && _saboresPreguntados != s.hoy) {
      _saboresPreguntados = s.hoy;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _abrirSabores();
      });
    }
    // Sin "Todos": siempre hay una categoría elegida (la primera al comenzar)
    if (!menu.categorias.contains(_cat)) _cat = menu.categorias.isEmpty ? '' : menu.categorias.first;
    final q = normalizar(_busqueda ?? '').trim();
    final buscando = q.isNotEmpty;
    final categorias = buscando ? menu.categorias : [_cat];
    final porCategoria = {
      for (final cat in categorias) cat: menu.productos.where((p) => p.categoria == cat && (!buscando || normalizar(p.nombre).contains(q))).toList(),
    }..removeWhere((_, ps) => buscando && ps.isEmpty);
    final altoTarjeta = MediaQuery.textScalerOf(context).scale(80) + 24; // crece si el celular tiene letra grande
    return PopScope(
      canPop: c.vacio,
      onPopInvokedWithResult: (salio, _) async {
        if (!salio && await _confirmarBorrar()) setState(c.vaciar);
      },
      child: Scaffold(
        appBar: AppBar(
          title: _busqueda != null
              ? TextField(
                  key: const Key('buscar'),
                  autofocus: true,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(hintText: 'Buscar producto…', border: InputBorder.none, filled: false, isDense: true),
                  onChanged: (t) => setState(() => _busqueda = t),
                )
              : _editando
              ? Text('Agregar a la venta #${widget.editando!.numero}', style: const TextStyle(fontWeight: FontWeight.w800))
              : const LogoBocados(tamano: 20),
          actions: [
            IconButton(
              key: const Key('lupa'),
              tooltip: _busqueda == null ? 'Buscar producto' : 'Cerrar búsqueda',
              icon: Icon(_busqueda == null ? Icons.search : Icons.close),
              onPressed: () => setState(() => _busqueda = _busqueda == null ? '' : null),
            ),
            if (!c.vacio && _busqueda == null)
              TextButton(
                onPressed: () async {
                  if (await _confirmarBorrar()) setState(c.vaciar);
                },
                child: const Text('Borrar', style: TextStyle(color: Marca.error, fontSize: 16)),
              ),
            if (menu.opciones.values.any((o) => o.bolas > 0) && _busqueda == null)
              IconButton(
                key: const Key('boton-sabores'),
                tooltip: 'Sabores de hoy',
                onPressed: _abrirSabores,
                icon: const Icon(Icons.icecream_outlined, color: Marca.turquesaOscuro),
              ),
            if (!_editando) IconButton(tooltip: 'Servidor', icon: const Icon(Icons.settings_outlined), onPressed: widget.alAjustes),
          ],
        ),
        body: Column(
          children: [
            if (!s.conectado) BannerSinConexion(store: s),
            if (!buscando)
              SizedBox(
                height: 58,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  children: [
                    for (final cat in menu.categorias)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(cat),
                          selected: _cat == cat,
                          selectedColor: Marca.turquesa,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          labelStyle: TextStyle(fontSize: 16, color: _cat == cat ? Colors.white : null, fontWeight: FontWeight.w700),
                          onSelected: (_) => setState(() => _cat = cat),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              // Slivers: solo se dibujan las tarjetas que se ven (rápido en celulares sencillos)
              child: CustomScrollView(
                slivers: [
                  for (final cat in porCategoria.keys) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: Text(
                          cat,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Marca.gris),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 200,
                          mainAxisExtent: altoTarjeta,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                        itemCount: porCategoria[cat]!.length,
                        itemBuilder: (_, i) {
                          final p = porCategoria[cat]![i];
                          return TarjetaProducto(producto: p, unidades: c.cantidadDe(p.id), alTocar: () => _agregar(p));
                        },
                      ),
                    ),
                  ],
                  if (buscando && porCategoria.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          'No hay productos con ese nombre',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 17, color: Marca.gris),
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 10), child: _barraInferior()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _barraInferior() {
    if (_editando) {
      return FilledButton(
        key: const Key('revisar-edicion'),
        style: FilledButton.styleFrom(
          backgroundColor: Marca.naranjaTexto,
          minimumSize: const Size.fromHeight(64),
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        onPressed: _cobrar,
        child: FittedBox(fit: BoxFit.scaleDown, child: Text('Revisar y guardar  ${dinero(_totalEdicion)}')),
      );
    }
    if (!c.vacio) {
      return FilledButton(
        key: const Key('cobrar'),
        style: FilledButton.styleFrom(
          backgroundColor: Marca.naranjaTexto,
          minimumSize: const Size.fromHeight(64),
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        onPressed: _cobrar,
        child: FittedBox(fit: BoxFit.scaleDown, child: Text('Cobrar  ${dinero(c.total)}')),
      );
    }
    final u = _ultima;
    if (u != null) {
      final v = u.venta;
      return Container(
        key: const Key('ultima-venta'),
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(color: Marca.okSuave, borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            const Icon(Icons.check_circle, color: Marca.ok, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Venta anotada: ${dinero(v.total)}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Marca.ok),
              ),
            ),
            TextButton(
              onPressed: _deshaciendo ? null : _deshacer,
              child: const Text('Deshacer', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      );
    }
    return const SizedBox(
      height: 64,
      child: Center(
        child: Text(
          'Toca lo que se vendió',
          style: TextStyle(fontSize: 18, color: Marca.gris, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class TarjetaProducto extends StatelessWidget {
  const TarjetaProducto({super.key, required this.producto, required this.unidades, required this.alTocar});
  final Producto producto;
  final double unidades;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final elegido = unidades > 0;
    return Material(
      color: elegido ? Marca.superficie2 : Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: elegido ? Marca.turquesa : Marca.borde, width: elegido ? 3 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: elegido ? 34 : 0),
                      child: Text(
                        producto.nombre,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1.15),
                      ),
                    ),
                  ),
                  Text(
                    dinero(producto.precio),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 16, color: Marca.naranjaTexto, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              if (elegido)
                Positioned(
                  right: 0,
                  top: 0,
                  child: CircleAvatar(
                    radius: 16,
                    backgroundColor: Marca.naranjaTexto,
                    child: Text(
                      cantidad(unidades),
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cobro: ver lo que lleva, elegir cómo pagó y registrar. El botón queda siempre visible abajo.
class CobroSheet extends StatefulWidget {
  const CobroSheet({super.key, required this.store, required this.carrito, this.editando, this.previos});
  final VentasStore store;
  final Carrito carrito;

  /// Al editar una venta: la venta y los productos que ya tenía (se pueden quitar).
  final Venta? editando;
  final List<ItemVenta>? previos;

  @override
  State<CobroSheet> createState() => _CobroSheetState();
}

class _CobroSheetState extends State<CobroSheet> {
  bool _guardando = false;
  late final _nota = TextEditingController(text: widget.editando?.notas ?? widget.carrito.nota);
  late bool _conNota = _nota.text.isNotEmpty;

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Widget _campoNota() => !_conNota
      ? Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('agregar-nota'),
            onPressed: () => setState(() => _conNota = true),
            icon: const Icon(Icons.edit_note),
            label: const Text('Agregar nota (opcional)', style: TextStyle(fontSize: 16)),
          ),
        )
      : TextField(
          key: const Key('nota-venta'),
          controller: _nota,
          autofocus: _nota.text.isEmpty,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nota (opcional)', hintText: 'Ej: para llevar', counterText: ''),
          onChanged: (t) => c.nota = t,
        );

  Carrito get c => widget.carrito;
  Menu get menu => widget.store.menu!;

  List<ItemVenta>? get _previos => widget.previos;
  double get _total => (_previos ?? const <ItemVenta>[]).fold(0.0, (t, i) => t + i.total) + c.total;

  Future<void> _guardarEdicion() async {
    final items = [
      for (final i in _previos!) {'producto_id': i.productoId, 'cantidad': i.cantidad, 'nombre': i.nombre, 'precio_unit': i.precioUnit, 'nota': i.nota},
      ...(c.aJson('', null, uid: 'x', creado: DateTime.now())['items'] as List).cast<Map<String, dynamic>>(),
    ];
    if (items.isEmpty) {
      avisar(context, 'La venta quedaría vacía. Si se registró por error, anúlala.', error: true);
      return;
    }
    setState(() => _guardando = true);
    try {
      final v = await widget.store.editar(widget.editando!, items, notas: _nota.text.trim());
      if (mounted) Navigator.pop(context, ResultadoVenta(v));
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// Quita una unidad de un producto que ya tenía la venta (y de sus adiciones, que van justo después).
  void _quitarPrevio(int i) {
    final l = _previos!;
    final it = l[i];
    final cuenta = it.esAdicion ? 0 : l.skip(i + 1).takeWhile((a) => a.esAdicion && a.nota.startsWith('Adición: ${it.nombre}')).length;
    setState(() {
      for (var k = i + cuenta; k >= i; k--) {
        final x = l[k];
        if (x.cantidad > 1) {
          l[k] = ItemVenta(
            productoId: x.productoId,
            nombre: x.nombre,
            categoria: x.categoria,
            cantidad: x.cantidad - 1,
            precioUnit: x.precioUnit,
            nota: x.nota,
          );
        } else {
          l.removeAt(k);
        }
      }
    });
  }

  Widget _previo(int i, TextStyle grande) {
    final it = _previos![i];
    return Row(
      children: [
        Expanded(
          child: it.esAdicion
              ? Text('   + ${it.textoAdicion}', style: const TextStyle(fontSize: 16, color: Marca.gris))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(it.nombre, style: grande),
                    if (it.nota.isNotEmpty) Text(it.nota, style: const TextStyle(fontSize: 15, color: Marca.gris)),
                  ],
                ),
        ),
        Text('${cantidad(it.cantidad)} × ${dinero(it.precioUnit)}', style: const TextStyle(fontSize: 15)),
        IconButton(
          key: Key('quitar-previo-$i'),
          tooltip: 'Quitar uno',
          iconSize: 30,
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: () => _quitarPrevio(i),
        ),
      ],
    );
  }

  Future<void> _registrar() async {
    if (widget.editando != null) return _guardarEdicion();
    setState(() => _guardando = true);
    try {
      // Solo se necesita el valor: no se pregunta cómo pagó ni con cuánto
      final r = await widget.store.registrar(c, 'No especificado', null);
      if (mounted) Navigator.pop(context, r);
    } on ApiError catch (e) {
      if (mounted) avisar(context, e.mensaje, error: true);
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  void _quitarUno(int i) {
    setState(() => c.quitarUno(i));
    if (c.vacio && _previos == null) Navigator.pop(context);
  }

  /// "+": si el producto lleva opciones (sabores, frutas…), se eligen de nuevo como si fuera uno nuevo.
  Future<void> _agregarUno(LineaCarrito l) async {
    final o = menu.opciones[l.producto.id];
    if (o == null) {
      setState(() => l.cantidad++);
      return;
    }
    final sel = await elegirOpciones(context, widget.store, l.producto, o);
    if (sel != null && mounted) setState(() => c.agregarCon(l.producto, sel));
  }

  List<Producto> get _adiciones => menu.productos.where((p) => p.categoria == 'Adiciones').toList();

  /// Una línea del pedido: producto, lo elegido, cantidad, sus adiciones y el botón para agregarlas.
  Widget _linea(int i, TextStyle grande) {
    final l = c.lineas[i];
    final puedeAdicion = _adiciones.isNotEmpty && l.producto.categoria != 'Adiciones';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.producto.nombre, style: grande),
                    if (l.seleccion != null) Text(l.seleccion!.texto, style: const TextStyle(fontSize: 15, color: Marca.gris)),
                  ],
                ),
              ),
              IconButton(tooltip: 'Quitar uno', iconSize: 32, icon: const Icon(Icons.remove_circle_outline), onPressed: () => _quitarUno(i)),
              SizedBox(
                width: 30,
                child: Text(cantidad(l.cantidad), textAlign: TextAlign.center, style: grande.copyWith(fontSize: 20)),
              ),
              IconButton(key: Key('mas-$i'), tooltip: 'Agregar uno', iconSize: 32, icon: const Icon(Icons.add_circle_outline), onPressed: () => _agregarUno(l)),
            ],
          ),
          if (l.adiciones.isNotEmpty || puedeAdicion)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var k = 0; k < l.adiciones.length; k++)
                  InputChip(
                    label: Text('+ ${l.adiciones[k].texto} ${dinero(l.adiciones[k].producto.precio)}', style: const TextStyle(fontSize: 15)),
                    onDeleted: () => setState(() => l.adiciones.removeAt(k)),
                    deleteButtonTooltipMessage: 'Quitar adición',
                  ),
                if (puedeAdicion)
                  OutlinedButton.icon(
                    key: Key('adiciones-$i'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: () => _elegirAdicion(l),
                    icon: const Icon(Icons.add),
                    label: const Text('Adiciones', style: TextStyle(fontSize: 16)),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<T?> _lista<T>(String titulo, List<(String, String?, T)> opciones) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * .8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(titulo, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            for (final (texto, derecha, valor) in opciones)
              ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                title: Text(texto, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                trailing: derecha == null
                    ? null
                    : Text(
                        derecha,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Marca.naranjaTexto),
                      ),
                onTap: () => Navigator.pop(ctx, valor),
              ),
          ],
        ),
      ),
    ),
  );

  /// Elegir la adición y, si la pide, su detalle: sabor de la bola (de los de hoy) o qué fruta.
  Future<void> _elegirAdicion(LineaCarrito l) async {
    final a = await _lista<Producto>('Adición para ${l.producto.nombre}', [for (final ad in _adiciones) (ad.nombre, dinero(ad.precio), ad)]);
    if (a == null || !mounted) return;
    final regla = menu.adicionesDetalle[a.id];
    var detalle = '';
    if (regla != null) {
      final opciones = regla.sabor ? (menu.saboresHoy ?? const <String>[]) : regla.opciones;
      if (opciones.isEmpty) {
        avisar(context, 'Primero marca los sabores de hoy (botón "Sabores")', error: true);
        return;
      }
      final elegido = await _lista<String>(regla.sabor ? '¿De qué sabor es la bola?' : '¿Qué fruta?', [for (final o in opciones) (o, null, o)]);
      if (elegido == null || !mounted) return;
      detalle = '${regla.sabor ? 'Sabor' : 'Fruta'}: $elegido';
    }
    setState(() => l.adiciones.add(AdicionElegida(a, detalle)));
  }

  @override
  Widget build(BuildContext context) {
    const grande = TextStyle(fontSize: 17, fontWeight: FontWeight.w700);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  if (_previos != null) ...[
                    const Text(
                      'Lo que ya tenía',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Marca.gris),
                    ),
                    for (var i = 0; i < _previos!.length; i++) _previo(i, grande),
                    if (c.lineas.isNotEmpty) ...[
                      const Divider(height: 20),
                      const Text(
                        'Agregado ahora',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Marca.gris),
                      ),
                    ],
                  ],
                  for (var i = 0; i < c.lineas.length; i++) _linea(i, grande),
                  _campoNota(),
                  const Divider(height: 20),
                  Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        dinero(_total),
                        key: const Key('total-venta'),
                        style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w900, color: Marca.turquesaOscuro),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                key: const Key('registrar'),
                style: FilledButton.styleFrom(
                  backgroundColor: Marca.naranjaTexto,
                  minimumSize: const Size.fromHeight(64),
                  textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                onPressed: _guardando ? null : _registrar,
                child: Text(_guardando ? 'Guardando…' : (widget.editando != null ? 'Guardar cambios' : 'Registrar venta')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
