import 'package:flutter/material.dart';

import '../estado.dart';
import '../tema.dart';

void avisar(BuildContext context, String texto, {bool error = false, SnackBarAction? accion}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(texto),
        backgroundColor: error ? Marca.error : null,
        duration: Duration(seconds: error ? 4 : 2),
        action: accion,
      ),
    );
}

/// Punto verde/rojo + ventas sin enviar. Toca para ver el detalle.
class IndicadorConexion extends StatelessWidget {
  const IndicadorConexion({super.key, required this.store, this.alTocar});
  final VentasStore store;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    final n = store.pendientes.length;
    final texto = store.conectado
        ? (n > 0 ? 'Enviando $n venta(s)…' : 'Conectado al servidor')
        : 'Sin conexión${n > 0 ? ' · $n venta(s) guardadas en el celular' : ''}';
    return Tooltip(
      message: texto,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(store.conectado ? Icons.circle : Icons.cloud_off, size: store.conectado ? 12 : 18, color: store.conectado ? Marca.ok : Marca.error),
              if (n > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '$n',
                  key: const Key('pendientes'),
                  style: const TextStyle(fontWeight: FontWeight.w800, color: Marca.alerta),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Franja que avisa que no hay conexión pero que se puede seguir vendiendo.
class BannerSinConexion extends StatelessWidget {
  const BannerSinConexion({super.key, required this.store});
  final VentasStore store;

  @override
  Widget build(BuildContext context) {
    final n = store.pendientes.length;
    return Material(
      color: Marca.alertaSuave,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.cloud_off, size: 18, color: Marca.alerta),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                n == 0
                    ? 'Sin conexión con el servidor. Puedes seguir vendiendo: las ventas se guardan en el celular.'
                    : 'Sin conexión: $n venta(s) guardadas en el celular. Se envían solas al volver el wifi.',
                style: const TextStyle(fontSize: 12.5, color: Marca.alerta, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TituloSeccion extends StatelessWidget {
  const TituloSeccion(this.texto, {super.key, this.derecha});
  final String texto;
  final String? derecha;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            texto.toUpperCase(),
            style: const TextStyle(fontSize: 12, letterSpacing: .8, fontWeight: FontWeight.w800, color: Marca.gris),
          ),
        ),
        if (derecha != null)
          Text(
            derecha!,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Marca.gris),
          ),
      ],
    ),
  );
}

class Mensaje extends StatelessWidget {
  const Mensaje({super.key, required this.icono, required this.texto, this.accion});
  final IconData icono;
  final String texto;
  final Widget? accion;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icono, size: 48, color: Marca.turquesa),
        const SizedBox(height: 12),
        Text(
          texto,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Marca.gris),
        ),
        if (accion != null) ...[const SizedBox(height: 16), accion!],
      ],
    ),
  );
}
