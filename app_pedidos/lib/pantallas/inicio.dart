import 'package:flutter/material.dart';

import '../estado.dart';
import '../tema.dart';
import 'ajustes.dart';
import 'cocina.dart';
import 'comunes.dart';
import 'dia.dart';
import 'pendientes.dart';
import 'vender.dart';

/// Dos apartados: "Vender" (muy simple, para el día a día) e "Informes" (todo lo adicional).
class InicioPage extends StatefulWidget {
  const InicioPage({super.key, required this.store, required this.servidor, required this.alCambiarServidor});
  final VentasStore store;
  final String servidor;
  final Future<void> Function(String servidor, String clave) alCambiarServidor;

  @override
  State<InicioPage> createState() => _InicioPageState();
}

class _InicioPageState extends State<InicioPage> {
  int _tab = 0;
  bool _diaVisitado = false; // el resumen se construye la primera vez que se abre

  bool _pendVisitado = false;

  void _irA(int i) => setState(() {
    _tab = i;
    if (i == 1) _diaVisitado = true;
    if (i == 2) _pendVisitado = true;
  });

  void _ajustes() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AjustesPage(servidorActual: widget.servidor, alGuardar: widget.alCambiarServidor, store: widget.store),
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: modoCocina,
    builder: (context, cocina, _) => _normal(context, cocina),
  );

  Widget _normal(BuildContext context, bool cocina) {
    final s = widget.store;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (s.menu == null) {
          return Scaffold(
            appBar: AppBar(title: const LogoBocados(tamano: 20)),
            body: s.cargando
                ? const Center(child: CircularProgressIndicator())
                : Mensaje(
                    icono: Icons.wifi_off,
                    texto: '${s.error ?? 'No se pudo conectar'}\n\nLa primera vez la app necesita conexión con el servidor para traer la carta.',
                    accion: Column(
                      children: [
                        FilledButton(onPressed: s.iniciar, child: const Text('Reintentar')),
                        TextButton(onPressed: _ajustes, child: const Text('Cambiar dirección del servidor')),
                      ],
                    ),
                  ),
          );
        }
        // Pantalla de cocina: solo pedidos, sin Vender ni Informes
        if (cocina) return CocinaPage(store: s, alAjustes: _ajustes);
        return Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            children: [
              Expanded(
                child: IndexedStack(
                  index: _tab,
                  children: [
                    VenderPage(store: s, alAjustes: _ajustes),
                    if (_diaVisitado) DiaPage(store: s, alAjustes: _ajustes) else const SizedBox.shrink(),
                    if (_pendVisitado) PendientesPage(store: s) else const SizedBox.shrink(),
                  ],
                ),
              ),
              NavigationBar(
                height: 62,
                selectedIndex: _tab,
                onDestinationSelected: _irA,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                destinations: [
                  const NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: 'Vender'),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: s.pendientes.isNotEmpty,
                      label: Text('${s.pendientes.length}'),
                      backgroundColor: Marca.alerta,
                      child: const Icon(Icons.bar_chart_outlined),
                    ),
                    selectedIcon: const Icon(Icons.bar_chart),
                    label: 'Informes',
                  ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: s.numPendientes > 0,
                      label: Text('${s.numPendientes}'),
                      backgroundColor: Marca.naranjaTexto,
                      child: const Icon(Icons.checklist_outlined),
                    ),
                    selectedIcon: const Icon(Icons.checklist),
                    label: 'Pendientes',
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
