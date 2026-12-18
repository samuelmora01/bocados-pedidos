import 'package:flutter/material.dart';

import '../estado.dart';
import '../formato.dart';
import '../modelos.dart';
import '../tema.dart';

const _texto = TextStyle(fontSize: 17, fontWeight: FontWeight.w700);

/// Al comenzar el día: marcar qué sabores de helado hay.
class SaboresPage extends StatefulWidget {
  const SaboresPage({super.key, required this.store});
  final VentasStore store;

  @override
  State<SaboresPage> createState() => _SaboresPageState();
}

class _SaboresPageState extends State<SaboresPage> {
  late final List<String> catalogo = widget.store.menu?.catalogos['sabores'] ?? const [];
  late final Set<String> marcados = {...?(widget.store.menu?.saboresHoy ?? widget.store.menu?.saboresUltimos)};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sabores de helado de hoy', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text('Marca los sabores que hay hoy. Al vender solo aparecerán estos.', style: TextStyle(fontSize: 17)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
              children: [
                TextButton(
                  onPressed: () => setState(() => marcados.addAll(catalogo)),
                  child: const Text('Marcar todos', style: TextStyle(fontSize: 16)),
                ),
                TextButton(
                  onPressed: () => setState(marcados.clear),
                  child: const Text('Quitar todos', style: TextStyle(fontSize: 16)),
                ),
              ],
            ),
          ),
          for (final s in catalogo)
            CheckboxListTile(
              key: Key('sabor-$s'),
              value: marcados.contains(s),
              title: Text(s, style: _texto),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) => setState(() => v == true ? marcados.add(s) : marcados.remove(s)),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: FilledButton(
            key: const Key('guardar-sabores'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(60),
              textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            onPressed: marcados.isEmpty
                ? null
                : () async {
                    await widget.store.guardarSabores([
                      for (final s in catalogo)
                        if (marcados.contains(s)) s,
                    ]);
                    if (context.mounted) Navigator.pop(context);
                  },
            child: Text(marcados.isEmpty ? 'Marca al menos un sabor' : 'Listo (${marcados.length} sabores)'),
          ),
        ),
      ),
    );
  }
}

/// Elegir sabor de cada bola, frutas, salsas y toppings de un producto. Devuelve la selección.
Future<Seleccion?> elegirOpciones(BuildContext context, VentasStore store, Producto p, Opciones o) => showModalBottomSheet<Seleccion>(
  context: context,
  isScrollControlled: true,
  builder: (_) => OpcionesSheet(store: store, producto: p, opciones: o),
);

class OpcionesSheet extends StatefulWidget {
  const OpcionesSheet({super.key, required this.store, required this.producto, required this.opciones});
  final VentasStore store;
  final Producto producto;
  final Opciones opciones;

  @override
  State<OpcionesSheet> createState() => _OpcionesSheetState();
}

class _OpcionesSheetState extends State<OpcionesSheet> {
  late final List<String?> bolas = List.filled(widget.opciones.bolas, null);
  final frutas = <String>[], salsas = <String>[], toppings = <String>[];
  final _nota = TextEditingController();

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Opciones get o => widget.opciones;
  List<String> get sabores => widget.store.menu?.saboresHoy ?? const [];
  bool get listo => bolas.every((b) => b != null) && frutas.length >= (o.frutas.isEmpty ? 0 : o.frutasMin);

  Widget _titulo(String t, [String? ayuda]) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: t,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          if (ayuda != null)
            TextSpan(
              text: '  $ayuda',
              style: const TextStyle(fontSize: 15, color: Marca.gris),
            ),
        ],
      ),
    ),
  );

  Widget _chip(String t, bool sel, VoidCallback? alTocar) => ChoiceChip(
    label: Text(t),
    selected: sel,
    selectedColor: Marca.turquesa,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    labelStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: sel ? Colors.white : null),
    onSelected: alTocar == null ? null : (_) => alTocar(),
  );

  /// Varias opciones con un máximo (si el máximo es 1, tocar otra la reemplaza).
  Widget _multiple(List<String> opciones, List<String> elegidas, int max) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final x in opciones)
        _chip(x, elegidas.contains(x), () {
          setState(() {
            if (elegidas.contains(x)) {
              elegidas.remove(x);
            } else if (max == 1) {
              elegidas
                ..clear()
                ..add(x);
            } else if (elegidas.length < max) {
              elegidas.add(x);
            }
          });
        }),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final catalogos = widget.store.menu?.catalogos ?? const {};
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .92),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  Text('${widget.producto.nombre}  ${dinero(widget.producto.precio)}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                  if (o.bolas > 0 && sabores.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Aún no se han marcado los sabores de hoy. Toca el botón "Sabores" arriba en la pantalla de vender.',
                        style: TextStyle(fontSize: 17, color: Marca.error, fontWeight: FontWeight.w700),
                      ),
                    ),
                  for (var i = 0; i < o.bolas; i++) ...[
                    _titulo(o.bolas == 1 ? 'Sabor del helado' : 'Bola ${i + 1}'),
                    Wrap(spacing: 8, runSpacing: 8, children: [for (final s in sabores) _chip(s, bolas[i] == s, () => setState(() => bolas[i] = s))]),
                  ],
                  if (o.frutas.isNotEmpty) ...[
                    _titulo('Fruta${o.frutasMax == 1 ? '' : 's'}', o.frutasMax == 1 ? '(elige una)' : '(hasta ${o.frutasMax})'),
                    _multiple(o.frutas, frutas, o.frutasMax),
                  ],
                  if (o.salsas > 0) ...[_titulo('Salsas', '(opcional, hasta ${o.salsas})'), _multiple(catalogos['salsas'] ?? const [], salsas, o.salsas)],
                  if (o.toppings > 0) ...[
                    _titulo('Toppings', '(opcional, hasta ${o.toppings})'),
                    _multiple(catalogos['toppings'] ?? const [], toppings, o.toppings),
                  ],
                  if (o.nota) ...[
                    _titulo('Nota', '(opcional)'),
                    TextField(
                      key: const Key('nota-producto'),
                      controller: _nota,
                      maxLines: 3,
                      minLines: 2,
                      maxLength: 250,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(fontSize: 17),
                      decoration: const InputDecoration(hintText: 'Ej: para Ana, entregar a las 8 a. m., globo rosado', counterText: ''),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                key: const Key('agregar-con-opciones'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(60),
                  textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                ),
                onPressed: listo
                    ? () => Navigator.pop(
                        context,
                        Seleccion(
                          sabores: bolas.whereType<String>().toList(),
                          frutas: List.of(frutas),
                          salsas: List.of(salsas),
                          toppings: List.of(toppings),
                          nota: _nota.text,
                        ),
                      )
                    : null,
                child: Text(listo ? 'Agregar' : (bolas.any((b) => b == null) ? 'Elige el sabor de cada bola' : 'Elige la fruta')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
