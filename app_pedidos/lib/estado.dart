import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'almacen.dart';
import 'api.dart';
import 'formato.dart';
import 'modelos.dart';

class ResultadoVenta {
  const ResultadoVenta(this.venta, {this.pendiente = false});
  final Venta venta;

  /// true = no había conexión: quedó guardada en el celular y se enviará sola.
  final bool pendiente;
}

/// Estado de la app: carta, ventas del día, ventas sin enviar y conexión con el servidor.
///
/// Pensado para celulares de gama baja y wifi inestable:
/// - Registrar una venta es UNA petición. Si no hay conexión, la venta se guarda en el celular
///   (con un identificador único y su hora real) y se envía sola al volver el wifi, sin duplicarse.
/// - La carta y la configuración quedan guardadas: la app abre y vende aunque el servidor esté apagado.
/// - Los eventos en vivo traen la venta completa: se aplica a la lista local sin volver a descargar el día.
/// - Si los eventos se caen, se reintenta con espera creciente y se consulta cada 20 s mientras tanto.
/// - En segundo plano se cierra la conexión (batería y datos); al volver se actualiza todo.
/// - Pasada la medianoche cambia de día solo.
class VentasStore extends ChangeNotifier {
  VentasStore(this.api, {required this.almacen, this.usarEventos = true}) {
    _cargarCola();
    ultimoMetodo = almacen.leer(Claves.ultimoMetodo);
  }

  final Api api;
  final Almacen almacen;
  final bool usarEventos;

  Config? config;
  Menu? menu;

  /// Fecha de hoy según el servidor (o el celular si se abrió sin conexión).
  String? hoy;
  bool cargando = true;
  bool conectado = false;

  /// La carta se cargó de lo guardado en el celular (sin conexión al abrir).
  bool desdeCache = false;
  String? error;
  String? ultimoMetodo;
  double? totalDiaAnterior;

  List<Venta> _ventasHoy = const [];
  final List<VentaPendiente> pendientes = [];

  // Otro día consultado en "Resumen del día"
  String? fechaConsulta;
  List<Venta> _ventasConsulta = const [];
  bool cargandoConsulta = false;
  String? errorConsulta;

  StreamSubscription<EventoSse>? _sse;
  Timer? _debounce, _poll, _reintento, _medianoche;
  int _espera = 1;
  bool _cerrado = false, _pausado = false, _refrescando = false, _otraVez = false, _sincronizando = false;

  // ---------------- Datos derivados (memorizados: se recalculan solo si algo cambió) ----------------
  List<Venta>? _cacheHoy, _cacheConsulta;
  ResumenDia? _resumenHoy, _resumenConsulta;

  void _cambio() {
    _cacheHoy = _cacheConsulta = null;
    _resumenHoy = _resumenConsulta = null;
    if (!_cerrado) notifyListeners();
  }

  int _porHoraDesc(Venta a, Venta b) => b.creado.compareTo(a.creado);

  /// Ventas de hoy: las del servidor más las guardadas en el celular sin enviar. Más recientes primero.
  List<Venta> get ventasHoy => _cacheHoy ??= [
    for (final p in pendientes)
      if (hoy == null || p.venta.fecha == hoy) p.venta,
    ..._ventasHoy,
  ]..sort(_porHoraDesc);

  ResumenDia get resumenHoy => _resumenHoy ??= ResumenDia.desde(ventasHoy, ordenCategorias: menu?.categorias ?? const []);

  bool get viendoHoy => fechaConsulta == null || fechaConsulta == hoy;
  String? get fechaVista => viendoHoy ? hoy : fechaConsulta;
  List<Venta> get ventasVista =>
      viendoHoy
            ? ventasHoy
            : _cacheConsulta ??= [
                for (final p in pendientes)
                  if (p.venta.fecha == fechaConsulta) p.venta,
                ..._ventasConsulta,
              ]
        ..sort(_porHoraDesc);
  ResumenDia get resumenVista => viendoHoy ? resumenHoy : _resumenConsulta ??= ResumenDia.desde(ventasVista, ordenCategorias: menu?.categorias ?? const []);

  int get pendientesConError => pendientes.where((p) => p.error != null).length;

  // ---------------- Arranque y actualización ----------------
  Future<void> iniciar() async {
    cargando = true;
    error = null;
    _cambio();
    try {
      final r = await Future.wait([api.config(), api.menu()]);
      config = r[0] as Config;
      menu = r[1] as Menu;
      hoy = config!.hoy;
      desdeCache = false;
      conectado = true;
      _espera = 1;
      unawaited(almacen.guardar(Claves.config, jsonEncode(config!.toJson())));
      unawaited(almacen.guardar(Claves.menu, jsonEncode(menu!.toJson())));
      await refrescar();
      unawaited(sincronizar());
      unawaited(_cargarComparacion());
      if (usarEventos) _conectarEventos();
    } on ApiError catch (e) {
      conectado = false;
      if (menu == null && _cargarDesdeCache()) {
        desdeCache = true;
      } else if (menu == null) {
        error = e.mensaje;
      }
      _programarReintento();
    } finally {
      cargando = false;
      _programarMedianoche();
      _cambio();
    }
  }

  bool _cargarDesdeCache() {
    final m = almacen.leer(Claves.menu), c = almacen.leer(Claves.config);
    if (m == null || c == null) return false;
    try {
      menu = Menu.fromJson(jsonDecode(m) as Map<String, dynamic>);
      config = Config.fromJson(jsonDecode(c) as Map<String, dynamic>);
      hoy = fechaIso(DateTime.now());
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> refrescar() async {
    if (_refrescando) {
      _otraVez = true;
      return;
    }
    _refrescando = true;
    try {
      final d = await api.ventas(); // sin fecha: el servidor decide qué es "hoy"
      final cambioDeDia = hoy != null && d.hoy != hoy;
      hoy = d.hoy;
      _ventasHoy = d.ventas;
      conectado = true;
      error = null;
      _espera = 1;
      if (cambioDeDia) {
        totalDiaAnterior = null;
        if (fechaConsulta == hoy) fechaConsulta = null;
        unawaited(_cargarComparacion());
        unawaited(_recargarMenu());
      }
    } on ApiError catch (e) {
      if (e.sinConexion) {
        conectado = false;
      } else {
        error = e.mensaje;
      }
    } finally {
      _refrescando = false;
      _cambio();
    }
    if (_otraVez) {
      _otraVez = false;
      await refrescar();
    }
  }

  Future<void> _cargarComparacion() async {
    final h = hoy;
    if (h == null) return;
    try {
      totalDiaAnterior = await api.totalDelDia(sumarDias(h, -1));
      _cambio();
    } on ApiError catch (_) {}
  }

  Future<void> _recargarMenu() async {
    try {
      menu = await api.menu();
      unawaited(almacen.guardar(Claves.menu, jsonEncode(menu!.toJson())));
      _cambio();
    } on ApiError catch (_) {}
  }

  /// Agrega o reemplaza una venta en la lista del día que corresponda.
  void _aplicar(Venta v) {
    if (hoy == null || v.fecha == hoy) _ventasHoy = [..._ventasHoy.where((x) => x.id != v.id), v];
    if (fechaConsulta != null && v.fecha == fechaConsulta) _ventasConsulta = [..._ventasConsulta.where((x) => x.id != v.id), v];
  }

  // ---------------- Pendientes (lista de cosas por hacer) ----------------
  /// Sube cada vez que otro equipo cambia la lista: la pantalla de pendientes se recarga.
  int versionPendientes = 0;
  int numPendientes = 0;

  Future<void> contarPendientes() async {
    try {
      final d = await api.pedir('GET', '/api/pendientes') as Map<String, dynamic>;
      final n = (d['pendientes'] as List).length;
      if (n != numPendientes) {
        numPendientes = n;
        _cambio();
      }
    } on Object {
      // sin conexión: se deja el número que había
    }
  }

  // ---------------- Sabores de helado del día ----------------
  bool get necesitaSabores => menu != null && menu!.saboresHoy == null && menu!.opciones.values.any((o) => o.bolas > 0);

  /// Guarda los sabores de hoy. Si no hay conexión quedan en este celular y se envían al volver el wifi.
  Future<void> guardarSabores(List<String> sabores) async {
    menu!.saboresHoy = List.of(sabores);
    unawaited(almacen.guardar(Claves.menu, jsonEncode(menu!.toJson())));
    _cambio();
    try {
      menu!.saboresHoy = await api.guardarSabores(sabores);
      _cambio();
    } on ApiError catch (_) {
      _saboresPorEnviar = List.of(sabores);
    }
  }

  List<String>? _saboresPorEnviar;

  // ---------------- Ventas ----------------
  Future<ResultadoVenta> registrar(Carrito c, String metodo, double? recibido) async {
    final uid = nuevoUid();
    final creado = DateTime.now();
    final datos = c.aJson(metodo, recibido, uid: uid, creado: creado);
    ultimoMetodo = metodo;
    unawaited(almacen.guardar(Claves.ultimoMetodo, metodo));
    try {
      final v = await api.registrarVenta(datos);
      _aplicar(v);
      conectado = true;
      _cambio();
      return ResultadoVenta(v);
    } on ApiError catch (e) {
      if (!e.sinConexion) rethrow;
      // Sin conexión (o la respuesta se perdió): se guarda en el celular. Al reenviarla con el mismo
      // uid, el servidor la reconoce si alcanzó a guardarla, así que nunca queda duplicada.
      final p = VentaPendiente(uid: uid, datos: datos, creado: creado);
      pendientes.add(p);
      await _guardarCola();
      conectado = false;
      _cambio();
      _programarReintento();
      return ResultadoVenta(p.venta, pendiente: true);
    }
  }

  /// Anula una venta (o descarta una que aún no se envió).
  Future<void> anular(Venta v, {String motivo = 'Anulada desde el celular'}) async {
    if (v.pendiente) return descartarPendiente(v.uid!);
    final r = await api.anularVenta(v.id, motivo: motivo);
    _aplicar(r);
    _cambio();
  }

  /// Guarda los cambios de una venta (productos agregados o quitados). Necesita conexión.
  Future<Venta> editar(Venta v, List<Map<String, dynamic>> items, {String notas = ''}) async {
    final r = await api.editarVenta(v.id, items, notas: notas);
    _aplicar(r);
    _cambio();
    return r;
  }

  Future<void> deshacer(ResultadoVenta r) => anular(r.venta, motivo: 'Deshecha al registrarla');

  // ---------------- Ventas guardadas sin conexión ----------------
  void _cargarCola() {
    final s = almacen.leer(Claves.cola);
    if (s == null) return;
    try {
      pendientes.addAll((jsonDecode(s) as List).map((e) => VentaPendiente.fromJson(e as Map<String, dynamic>)));
    } on Object {
      // cola dañada: se ignora (no debe impedir vender)
    }
  }

  Future<void> _guardarCola() => almacen.guardar(Claves.cola, jsonEncode([for (final p in pendientes) p.toJson()]));

  Future<void> sincronizar() async {
    final sab = _saboresPorEnviar;
    if (sab != null) {
      try {
        await api.guardarSabores(sab);
        _saboresPorEnviar = null;
      } on ApiError catch (_) {}
    }
    if (_sincronizando || pendientes.every((p) => p.error != null)) return;
    _sincronizando = true;
    try {
      for (final p in List.of(pendientes)) {
        if (p.error != null) continue;
        try {
          final v = await api.registrarVenta(p.datos);
          pendientes.remove(p);
          _aplicar(v);
          conectado = true;
          await _guardarCola();
          _cambio();
        } on ApiError catch (e) {
          if (e.sinConexion) {
            conectado = false;
            _cambio();
            break;
          }
          p.error = e.mensaje; // el servidor la rechazó: queda para revisión
          await _guardarCola();
          _cambio();
        }
      }
    } finally {
      _sincronizando = false;
    }
  }

  Future<void> reintentarPendiente(String uid) async {
    for (final p in pendientes) {
      if (p.uid == uid) p.error = null;
    }
    await _guardarCola();
    _cambio();
    await sincronizar();
  }

  /// "Enviar ahora": vuelve a intentar todas, incluso las que el servidor había rechazado.
  Future<void> reintentarTodas() async {
    for (final p in pendientes) {
      p.error = null;
    }
    await _guardarCola();
    _cambio();
    await sincronizar();
  }

  Future<void> descartarPendiente(String uid) async {
    pendientes.removeWhere((p) => p.uid == uid);
    await _guardarCola();
    _cambio();
  }

  // ---------------- Otros días ----------------
  Future<void> verDia(String? fecha) async {
    if (fecha == null || fecha == hoy) {
      fechaConsulta = null;
      _cambio();
      return;
    }
    fechaConsulta = fecha;
    cargandoConsulta = true;
    errorConsulta = null;
    _ventasConsulta = const [];
    _cambio();
    try {
      final d = await api.ventas(fecha: fecha);
      if (fechaConsulta == fecha) _ventasConsulta = d.ventas;
    } on ApiError catch (e) {
      if (fechaConsulta == fecha) errorConsulta = e.mensaje;
    } finally {
      if (fechaConsulta == fecha) {
        cargandoConsulta = false;
        _cambio();
      }
    }
  }

  // ---------------- Eventos en vivo ----------------
  void _conectarEventos() {
    if (_pausado || _cerrado) return;
    _sse?.cancel();
    _sse = api.eventos().listen(_alEvento, onError: (_) => _sseCaido(), onDone: _sseCaido, cancelOnError: true);
  }

  void _alEvento(EventoSse e) {
    _espera = 1;
    switch (e.nombre) {
      case 'hola':
        _poll?.cancel();
        _poll = null;
        final h = e.json['hoy'];
        if (!conectado || (h is String && h != hoy)) {
          conectado = true;
          refrescar();
        }
        sincronizar();
        unawaited(contarPendientes());
      case 'pedidos':
        final v = e.json['venta'];
        if (v is Map<String, dynamic>) {
          _aplicar(Venta.fromJson(v)); // la venta viene incluida: no hay que descargar la lista
          _cambio();
        } else {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 400), refrescar);
        }
      case 'catalogo':
        _recargarMenu();
      case 'pendientes':
        versionPendientes++;
        unawaited(contarPendientes());
        _cambio();
      case 'resync':
        refrescar();
    }
  }

  void _sseCaido() {
    if (_cerrado || _pausado) return;
    _sse = null;
    // Sin eventos en vivo no significa sin conexión (por internet el túnel no los deja pasar):
    // se comprueba con una consulta normal, que marca "sin conexión" solo si de verdad falla.
    unawaited(refrescar());
    _poll ??= Timer.periodic(const Duration(seconds: 20), (_) {
      refrescar();
      sincronizar();
    });
    _programarReintento();
  }

  void _programarReintento() {
    if (_cerrado || _pausado) return;
    _reintento?.cancel();
    _reintento = Timer(Duration(seconds: _espera), () {
      if (menu == null || desdeCache) {
        iniciar();
      } else {
        refrescar();
        sincronizar();
        if (usarEventos && _sse == null) _conectarEventos();
      }
    });
    _espera = (_espera * 2).clamp(1, 30);
  }

  void _programarMedianoche() {
    _medianoche?.cancel();
    if (_cerrado) return;
    final ahora = DateTime.now();
    final manana = DateTime(ahora.year, ahora.month, ahora.day + 1, 0, 1);
    _medianoche = Timer(manana.difference(ahora), () {
      refrescar();
      _programarMedianoche();
    });
  }

  // ---------------- Ciclo de vida ----------------
  /// La app pasó a segundo plano: se cierra la conexión en vivo (ahorra batería y datos).
  void pausar() {
    _pausado = true;
    _sse?.cancel();
    _sse = null;
    for (final t in [_poll, _reintento, _debounce]) {
      t?.cancel();
    }
    _poll = null;
  }

  /// La app volvió al frente: se actualiza todo y se envían las ventas pendientes.
  void reanudar() {
    if (!_pausado) return;
    _pausado = false;
    _espera = 1;
    if (menu == null || desdeCache) {
      iniciar();
    } else {
      refrescar();
      sincronizar();
      if (usarEventos) _conectarEventos();
    }
    _programarMedianoche();
  }

  @override
  void dispose() {
    _cerrado = true;
    _sse?.cancel();
    for (final t in [_debounce, _poll, _reintento, _medianoche]) {
      t?.cancel();
    }
    api.cerrar();
    super.dispose();
  }
}
