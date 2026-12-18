import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../estado.dart';
import '../formato.dart';
import '../modelos.dart';
import '../tema.dart';
import 'cierre.dart';
import 'comunes.dart';
import 'pagos.dart';
import 'trabajadoras.dart';
import 'vender.dart';

/// Apartado "Informes": qué se vendió, cuántas unidades de cada producto y cuánto suma,
/// por hora, días anteriores, ventas sin enviar y anular. Todo lo que no hace falta para vender.
class DiaPage extends StatelessWidget {
  const DiaPage({super.key, required this.store, required this.alAjustes});
  final VentasStore store;
  final VoidCallback alAjustes;

  void _copiar(BuildContext context) {
    final s = store;
    final texto = s.resumenVista.comoTexto(negocio: s.config?.negocio ?? 'Bocados', fecha: s.fechaVista ?? fechaIso(DateTime.now()));
    Clipboard.setData(ClipboardData(text: texto));
    avisar(context, 'Resumen copiado: pégalo en WhatsApp o en una nota');
  }

  @override
  Widget build(BuildContext context) {
    final s = store;
    final r = s.resumenVista;
    final ventas = s.ventasVista;
    final fecha = s.fechaVista;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Informes', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'Copiar resumen', icon: const Icon(Icons.copy_all_outlined), onPressed: r.ventas == 0 ? null : () => _copiar(context)),
          IndicadorConexion(store: s),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => s.viendoHoy ? s.refrescar() : s.verDia(s.fechaConsulta),
        child: CustomScrollView(
          slivers: [
            if (!s.conectado) SliverToBoxAdapter(child: BannerSinConexion(store: s)),
            SliverToBoxAdapter(child: _SelectorFecha(store: s)),
            if (fecha != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.icon(
                        key: const Key('abrir-cierre'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                        icon: const Icon(Icons.point_of_sale),
                        label: Text(s.viendoHoy ? 'Cierre del día (cuadre de caja)' : 'Ver cierre de este día'),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CierrePage(api: s.api, fecha: fecha),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _BotonInforme(
                              key: const Key('abrir-pagos'),
                              icono: Icons.qr_code_scanner,
                              texto: 'Pagos y escáner',
                              alTocar: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PagosPage(api: s.api, fecha: fecha),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _BotonInforme(
                              key: const Key('abrir-trabajadoras'),
                              icono: Icons.badge_outlined,
                              texto: 'Pago trabajadoras',
                              alTocar: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TrabajadorasPage(api: s.api, fecha: fecha),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (s.viendoHoy && s.pendientes.isNotEmpty) SliverToBoxAdapter(child: _Pendientes(store: s)),
            if (!s.viendoHoy && s.cargandoConsulta)
              const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
            else if (!s.viendoHoy && s.errorConsulta != null)
              SliverToBoxAdapter(
                child: Mensaje(icono: Icons.wifi_off, texto: s.errorConsulta!),
              )
            else ...[
              SliverToBoxAdapter(
                child: _Totales(r: r, comparacion: s.viendoHoy ? s.totalDiaAnterior : null),
              ),
              if (r.ventas == 0 && r.anuladas == 0)
                SliverToBoxAdapter(
                  child: Mensaje(icono: Icons.receipt_long_outlined, texto: fecha != null && s.viendoHoy ? 'Aún no hay ventas hoy' : 'No hubo ventas este día'),
                )
              else ...[
                // 1. Las ventas primero
                SliverToBoxAdapter(
                  child: TituloSeccion(
                    'Ventas (${ventas.length})',
                    derecha: r.anuladas > 0 ? '${r.anuladas} anulada${r.anuladas == 1 ? '' : 's'} · ${dinero(r.totalAnuladas)}' : null,
                  ),
                ),
                SliverList.separated(
                  itemCount: ventas.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
                  itemBuilder: (context, i) => FilaVenta(key: ValueKey(ventas[i].clave), venta: ventas[i], store: s),
                ),
                if (r.porHora.isNotEmpty) ...[const SliverToBoxAdapter(child: TituloSeccion('Por hora')), SliverToBoxAdapter(child: _PorHora(r: r))],
                // 3. Los productos vendidos al final
                if (r.categorias.isNotEmpty) ...[
                  SliverToBoxAdapter(child: TituloSeccion('Productos vendidos', derecha: '${cantidad(r.unidades)} unidades')),
                  _ProductosVendidos(r: r),
                ],
              ],
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

class _BotonInforme extends StatelessWidget {
  const _BotonInforme({super.key, required this.icono, required this.texto, required this.alTocar});
  final IconData icono;
  final String texto;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(64), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
    onPressed: alTocar,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icono, size: 26),
        const SizedBox(height: 2),
        Text(
          texto,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _SelectorFecha extends StatelessWidget {
  const _SelectorFecha({required this.store});
  final VentasStore store;

  @override
  Widget build(BuildContext context) {
    final s = store;
    final f = s.fechaVista;
    if (f == null) return const SizedBox.shrink();
    final esHoy = s.viendoHoy;
    final esAyer = s.hoy != null && f == sumarDias(s.hoy!, -1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: Row(
        children: [
          IconButton(tooltip: 'Día anterior', icon: const Icon(Icons.chevron_left), onPressed: () => s.verDia(sumarDias(f, -1))),
          Expanded(
            child: Column(
              children: [
                Text(
                  esHoy
                      ? 'Hoy'
                      : esAyer
                      ? 'Ayer'
                      : 'Día anterior',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: esHoy ? Marca.turquesaTexto : Marca.alerta),
                ),
                Text(
                  fechaCorta(f),
                  key: const Key('fecha-vista'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
          if (esHoy)
            const SizedBox(width: 48)
          else
            IconButton(tooltip: 'Día siguiente', icon: const Icon(Icons.chevron_right), onPressed: () => s.verDia(sumarDias(f, 1))),
          if (!esHoy) TextButton(onPressed: () => s.verDia(null), child: const Text('Hoy')),
        ],
      ),
    );
  }
}

class _Totales extends StatelessWidget {
  const _Totales({required this.r, this.comparacion});
  final ResumenDia r;
  final double? comparacion;

  @override
  Widget build(BuildContext context) {
    final c = comparacion;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Total vendido',
                style: TextStyle(color: Marca.gris, fontWeight: FontWeight.w600),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  dinero(r.total),
                  key: const Key('total-dia'),
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: Marca.turquesaOscuro, height: 1.1),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _Dato('${r.ventas}', r.ventas == 1 ? 'venta' : 'ventas'),
                  _Dato(cantidad(r.unidades), 'productos'),
                  _Dato(dinero(r.ticketPromedio), 'promedio por venta'),
                ],
              ),
              if (c != null && c > 0) ...[
                const SizedBox(height: 8),
                Text('Ayer se vendió ${dinero(c)} en todo el día', style: const TextStyle(fontSize: 12.5, color: Marca.gris)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Dato extends StatelessWidget {
  const _Dato(this.valor, this.etiqueta);
  final String valor, etiqueta;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: valor,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        TextSpan(
          text: ' $etiqueta',
          style: const TextStyle(color: Marca.gris),
        ),
      ],
    ),
  );
}

/// "Miel   4 × $18.500   $74.000", agrupado por categoría con su subtotal.
class _ProductosVendidos extends StatelessWidget {
  const _ProductosVendidos({required this.r});
  final ResumenDia r;

  @override
  Widget build(BuildContext context) {
    final filas = <Object>[
      for (final c in r.categorias) ...[c, ...c.productos],
    ];
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverList.builder(
        itemCount: filas.length,
        itemBuilder: (context, i) {
          final f = filas[i];
          if (f is CategoriaVendida) {
            return Container(
              margin: EdgeInsets.only(top: i == 0 ? 0 : 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(
                color: Marca.superficie2,
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(f.nombre, style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${cantidad(f.unidades)} und. · ${dinero(f.total)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Marca.turquesaOscuro),
                    ),
                  ),
                ],
              ),
            );
          }
          final p = f as ProductoVendido;
          final pu = p.precioUnico;
          return Container(
            color: Theme.of(context).colorScheme.surface,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            // Dos líneas: "Miel" y debajo "4 × $ 18.500"; el total a la derecha
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.nombre, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        pu != null ? '${cantidad(p.unidades)} × ${dinero(pu)}' : '${cantidad(p.unidades)} und. (precio cambió)',
                        style: const TextStyle(color: Marca.gris, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(dinero(p.total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PorHora extends StatelessWidget {
  const _PorHora({required this.r});
  final ResumenDia r;

  @override
  Widget build(BuildContext context) {
    final horas = r.porHora.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final max = horas.fold(1.0, (m, e) => e.value.total > m ? e.value.total : m);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            children: [
              for (final h in horas)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 62,
                        child: Text(horaDelDia(h.key), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(value: h.value.total / max, minHeight: 10, backgroundColor: Marca.superficie2, color: Marca.turquesa),
                        ),
                      ),
                      SizedBox(
                        width: 92,
                        child: Text('${dinero(h.value.total)} (${h.value.ventas})', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pendientes extends StatelessWidget {
  const _Pendientes({required this.store});
  final VentasStore store;

  @override
  Widget build(BuildContext context) {
    final s = store;
    final conError = s.pendientes.where((p) => p.error != null).toList();
    final total = s.pendientes.fold(0.0, (t, p) => t + p.venta.total);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Card(
        color: Marca.alertaSuave,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.cloud_upload_outlined, color: Marca.alerta),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${s.pendientes.length} venta(s) sin enviar al servidor · ${dinero(total)}',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: Marca.alerta),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text('Están guardadas en este celular y ya cuentan en el total. Se envían solas al volver el wifi.', style: TextStyle(fontSize: 12.5)),
              if (conError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${conError.length} con problema (toca la venta para revisarla).',
                    style: const TextStyle(fontSize: 12.5, color: Marca.error, fontWeight: FontWeight.w700),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.sync),
                  label: const Text('Enviar ahora'),
                  onPressed: () async {
                    await s.reintentarTodas();
                    if (context.mounted && s.pendientes.isNotEmpty) {
                      avisar(context, s.conectado ? 'Algunas ventas no se pudieron enviar' : 'Aún no hay conexión con el servidor', error: true);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FilaVenta extends StatelessWidget {
  const FilaVenta({super.key, required this.venta, required this.store});
  final Venta venta;
  final VentasStore store;

  @override
  Widget build(BuildContext context) {
    final v = venta;
    final apagado = v.anulada ? const TextStyle(color: Marca.grisClaro, decoration: TextDecoration.lineThrough) : null;
    return InkWell(
      onTap: () => _detalle(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 68,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    v.pendiente ? 'Sin enviar' : '#${v.numero}',
                    style: TextStyle(fontWeight: FontWeight.w900, color: v.pendiente ? Marca.alerta : null, fontSize: v.pendiente ? 12 : null),
                  ),
                  Text(hora(v.creado), style: const TextStyle(fontSize: 11, color: Marca.gris)),
                ],
              ),
            ),
            Expanded(
              child: Text(v.resumen, maxLines: 2, overflow: TextOverflow.ellipsis, style: apagado),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(dinero(v.total), style: const TextStyle(fontWeight: FontWeight.w800).merge(apagado)),
                Text(
                  v.anulada
                      ? 'Anulada'
                      : v.error != null
                      ? 'Con problema'
                      : '',
                  style: TextStyle(fontSize: 12, color: v.anulada || v.error != null ? Marca.error : Marca.gris, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _detalle(BuildContext context) async {
    final v = venta;
    final s = store;
    final puedeAnular = !v.anulada && (v.pendiente || s.viendoHoy);
    final accion = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              v.pendiente ? 'Venta sin enviar · ${hora(v.creado)}' : 'Venta #${v.numero} · ${hora(v.creado)}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            if (v.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'El servidor la rechazó: ${v.error}',
                  style: const TextStyle(color: Marca.error, fontWeight: FontWeight.w600),
                ),
              ),
            if (v.notas.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Nota: ${v.notas}', style: const TextStyle(fontSize: 15, fontStyle: FontStyle.italic)),
              ),
            const SizedBox(height: 8),
            for (final i in v.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      child: Text(i.esAdicion ? '' : '${cantidad(i.cantidad)}×', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    Expanded(
                      child: i.esAdicion
                          ? Text('+ ${i.nombre}', style: const TextStyle(color: Marca.gris))
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(i.nombre),
                                if (i.nota.isNotEmpty) Text(i.nota, style: const TextStyle(fontSize: 13, color: Marca.gris)),
                              ],
                            ),
                    ),
                    Text(dinero(i.total)),
                  ],
                ),
              ),
            const Divider(),
            Row(
              children: [
                Text(v.anulada ? 'Anulada' : 'Total', style: const TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                Text(dinero(v.total), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              ],
            ),
            const SizedBox(height: 16),
            if (puedeAnular && !v.pendiente) ...[
              FilledButton.icon(
                key: const Key('editar-venta'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.edit),
                label: const Text('Editar (agregar o quitar productos)', style: TextStyle(fontSize: 16)),
                onPressed: () => Navigator.pop(c, 'editar'),
              ),
              const SizedBox(height: 8),
            ],
            if (v.error != null)
              FilledButton.icon(icon: const Icon(Icons.sync), label: const Text('Intentar enviarla de nuevo'), onPressed: () => Navigator.pop(c, 'reintentar')),
            if (puedeAnular)
              OutlinedButton.icon(
                icon: const Icon(Icons.block, color: Marca.error),
                label: Text(v.pendiente ? 'Descartar (no se enviará)' : 'Anular venta (se registró por error)', style: const TextStyle(color: Marca.error)),
                onPressed: () => Navigator.pop(c, 'anular'),
              ),
            if (!v.anulada && !puedeAnular)
              const Text('Las ventas de días anteriores solo las anula el administrador desde la web.', style: TextStyle(fontSize: 12.5, color: Marca.gris)),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (accion == 'reintentar') {
      await s.reintentarPendiente(v.uid!);
      return;
    }
    if (accion == 'editar') {
      final ruta = MaterialPageRoute<Venta>(
        builder: (_) => VenderPage(store: s, alAjustes: () {}, editando: v),
      );
      final editada = await Navigator.push<Venta>(context, ruta);
      await ruta.completed; // el aviso, cuando termine de cerrarse la pantalla
      if (editada != null && context.mounted) avisar(context, 'Venta #${editada.numero} actualizada: ${dinero(editada.total)}');
      return;
    }
    if (accion != 'anular') return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(v.pendiente ? '¿Descartar esta venta?' : '¿Anular la venta #${v.numero}?'),
        content: Text('${v.resumen}\n${dinero(v.total)}\n\nNo se contará en las ventas del día.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Marca.error),
            onPressed: () => Navigator.pop(c, true),
            child: Text(v.pendiente ? 'Sí, descartar' : 'Sí, anular'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await s.anular(v);
      if (context.mounted) avisar(context, v.pendiente ? 'Venta descartada' : 'Venta #${v.numero} anulada');
    } on ApiError catch (e) {
      if (context.mounted) avisar(context, e.mensaje, error: true);
    }
  }
}
