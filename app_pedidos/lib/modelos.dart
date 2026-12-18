// Modelos de datos de la app de ventas. Lógica pura (sin Flutter): fácil de probar.
import 'formato.dart';

double _d(Object? v) => v == null ? 0 : (v as num).toDouble();
String _s(Object? v) => v == null ? '' : v.toString();

class Producto {
  Producto({required this.id, required this.nombre, required this.categoria, required this.precio});
  final int id;
  final String nombre;
  final String categoria;
  final double precio;
  late final String busqueda = normalizar('$nombre $categoria');

  factory Producto.fromJson(Map<String, dynamic> j) =>
      Producto(id: j['id'] as int, nombre: _s(j['nombre']), categoria: _s(j['categoria']), precio: _d(j['precio']));
  Map<String, dynamic> toJson() => {'id': id, 'nombre': nombre, 'categoria': categoria, 'precio': precio};
}

class Menu {
  Menu({
    required this.categorias,
    required this.productos,
    this.masVendidos = const [],
    this.opciones = const {},
    this.catalogos = const {},
    this.saboresHoy,
    this.saboresUltimos,
    this.adicionesDetalle = const {},
  });

  /// Adiciones que piden detalle: la bola de helado pide sabor; las frutas, cuál fruta.
  final Map<int, ReglaAdicion> adicionesDetalle;
  final List<String> categorias;
  final List<Producto> productos;
  final List<int> masVendidos;

  /// Qué hay que elegir en cada producto (bolas, frutas, salsas, toppings).
  final Map<int, Opciones> opciones;

  /// Catálogos: sabores, salsas, toppings.
  final Map<String, List<String>> catalogos;

  /// Sabores de helado marcados hoy (null = todavía no se han marcado).
  List<String>? saboresHoy;
  final List<String>? saboresUltimos;
  late final Map<int, Producto> porId = {for (final p in productos) p.id: p};

  factory Menu.fromJson(Map<String, dynamic> j) => Menu(
    categorias: (j['categorias'] as List).cast<String>(),
    productos: (j['productos'] as List).map((e) => Producto.fromJson(e as Map<String, dynamic>)).toList(),
    masVendidos: ((j['mas_vendidos'] as List?) ?? const []).cast<int>(),
    opciones: {
      for (final e in ((j['opciones'] as Map?) ?? const {}).entries) int.parse('${e.key}'): Opciones.fromJson((e.value as Map).cast<String, dynamic>()),
    },
    catalogos: {for (final e in ((j['catalogos'] as Map?) ?? const {}).entries) e.key as String: (e.value as List).cast<String>()},
    saboresHoy: (j['sabores_hoy'] as List?)?.cast<String>(),
    saboresUltimos: (j['sabores_ultimos'] as List?)?.cast<String>(),
    adicionesDetalle: {
      for (final e in ((j['adiciones'] as Map?) ?? const {}).entries) int.parse('${e.key}'): ReglaAdicion.fromJson((e.value as Map).cast<String, dynamic>()),
    },
  );
  Map<String, dynamic> toJson() => {
    'categorias': categorias,
    'productos': [for (final p in productos) p.toJson()],
    'mas_vendidos': masVendidos,
    'opciones': {for (final e in opciones.entries) '${e.key}': e.value.toJson()},
    'catalogos': catalogos,
    'sabores_hoy': saboresHoy,
    'sabores_ultimos': saboresUltimos,
    'adiciones': {for (final e in adicionesDetalle.entries) '${e.key}': e.value.toJson()},
  };
}

class ReglaAdicion {
  const ReglaAdicion({this.sabor = false, this.opciones = const []});
  final bool sabor; // true: elegir entre los sabores de hoy
  final List<String> opciones; // si no: elegir una de estas (frutas)

  factory ReglaAdicion.fromJson(Map<String, dynamic> j) =>
      ReglaAdicion(sabor: j['tipo'] == 'sabor', opciones: ((j['opciones'] as List?) ?? const []).cast<String>());
  Map<String, dynamic> toJson() => sabor ? {'tipo': 'sabor'} : {'tipo': 'fruta', 'opciones': opciones};
}

/// Una adición elegida para una línea, con su detalle ("Sabor: Fresa", "Fruta: Mango").
class AdicionElegida {
  const AdicionElegida(this.producto, [this.detalle = '']);
  final Producto producto;
  final String detalle;
  String get texto => detalle.isEmpty ? producto.nombre : '${producto.nombre} (${detalle.split(': ').last})';
}

/// Lo que se elige al vender un producto.
class Opciones {
  const Opciones({this.bolas = 0, this.frutas = const [], this.frutasMin = 0, this.frutasMax = 0, this.salsas = 0, this.toppings = 0, this.nota = false});
  final bool nota; // pide una nota (desayunos: dedicatoria, hora de entrega…)
  final int bolas; // una elección de sabor por bola
  final List<String> frutas;
  final int frutasMin, frutasMax; // max 1 = selección única
  final int salsas, toppings; // máximo a elegir (0 = no aplica)

  factory Opciones.fromJson(Map<String, dynamic> j) {
    final f = (j['frutas'] as Map?)?.cast<String, dynamic>();
    return Opciones(
      bolas: (j['bolas'] as num?)?.toInt() ?? 0,
      frutas: (f?['opciones'] as List?)?.cast<String>() ?? const [],
      frutasMin: (f?['min'] as num?)?.toInt() ?? 0,
      frutasMax: (f?['max'] as num?)?.toInt() ?? 0,
      salsas: (j['salsas'] as num?)?.toInt() ?? 0,
      toppings: (j['toppings'] as num?)?.toInt() ?? 0,
      nota: j['nota'] == true,
    );
  }
  Map<String, dynamic> toJson() => {
    if (bolas > 0) 'bolas': bolas,
    if (frutas.isNotEmpty) 'frutas': {'opciones': frutas, 'min': frutasMin, 'max': frutasMax},
    if (salsas > 0) 'salsas': salsas,
    if (toppings > 0) 'toppings': toppings,
    if (nota) 'nota': true,
  };
}

/// Lo elegido para una línea del pedido.
class Seleccion {
  Seleccion({List<String>? sabores, List<String>? frutas, List<String>? salsas, List<String>? toppings, this.nota = ''})
    : sabores = sabores ?? [],
      frutas = frutas ?? [],
      salsas = salsas ?? [],
      toppings = toppings ?? [];
  final List<String> sabores, frutas, salsas, toppings;
  final String nota;

  /// "Sabores: Vainilla, Fresa · Frutas: Banano · Salsas: Mora"
  String get texto => [
    if (sabores.isNotEmpty) '${sabores.length == 1 ? 'Sabor' : 'Sabores'}: ${sabores.join(', ')}',
    if (frutas.isNotEmpty) 'Frutas: ${frutas.join(', ')}',
    if (salsas.isNotEmpty) 'Salsas: ${salsas.join(', ')}',
    if (toppings.isNotEmpty) 'Toppings: ${toppings.join(', ')}',
    if (nota.trim().isNotEmpty) 'Nota: ${nota.trim()}',
  ].join(' · ');
}

class Config {
  const Config({required this.negocio, required this.metodosPago, required this.hoy, this.version = ''});
  final String negocio;
  final List<String> metodosPago;
  final String hoy;
  final String version;

  factory Config.fromJson(Map<String, dynamic> j) =>
      Config(negocio: _s(j['negocio']), metodosPago: (j['metodos_pago'] as List).cast<String>(), hoy: _s(j['hoy']), version: _s(j['version']));
  Map<String, dynamic> toJson() => {'negocio': negocio, 'metodos_pago': metodosPago, 'hoy': hoy, 'version': version};
}

class ItemVenta {
  const ItemVenta({this.productoId, required this.nombre, required this.categoria, required this.cantidad, required this.precioUnit, this.nota = ''});
  final int? productoId;
  final String nota; // "Adición: Zafiro" si es una adición
  bool get esAdicion => nota.startsWith('Adición');

  /// "+ Bola de helado (Fresa)" para adiciones con detalle.
  String get textoAdicion {
    final partes = nota.split(' · ');
    return partes.length > 1 ? '$nombre (${partes.last.split(': ').last})' : nombre;
  }

  final String nombre;
  final String categoria;
  final double cantidad;
  final double precioUnit;
  double get total => cantidad * precioUnit;

  factory ItemVenta.fromJson(Map<String, dynamic> j) => ItemVenta(
    productoId: j['producto_id'] as int?,
    nombre: _s(j['nombre']),
    categoria: _s(j['categoria']),
    cantidad: _d(j['cantidad']),
    precioUnit: _d(j['precio_unit']),
    nota: _s(j['nota']),
  );
}

/// Una venta. `pendiente` = guardada en el celular sin conexión, aún no llega al servidor.
class Venta {
  Venta({
    required this.id,
    required this.numero,
    required this.fecha,
    required this.creado,
    required this.items,
    required this.total,
    required this.metodoPago,
    this.uid,
    this.anulada = false,
    this.recibido,
    this.pendiente = false,
    this.error,
    this.notas = '',
  });

  /// Nota opcional de la venta ("para llevar", "pagó con billete de 50"…).
  final String notas;

  final int id;
  final int numero;
  final String fecha;
  final DateTime creado;
  final List<ItemVenta> items;
  final double total;
  final String metodoPago;
  final String? uid;
  final bool anulada;
  final double? recibido;
  final bool pendiente;
  final String? error;

  /// Para listas: el uid de las pendientes, el id de las del servidor.
  String get clave => pendiente ? 'p:$uid' : 'v:$id';

  /// "2 Miel, 1 Tinto o aromática"
  late final String resumen = items.map((i) => i.esAdicion ? '+ ${i.textoAdicion}' : '${cantidad(i.cantidad)} ${i.nombre}').join(', ');

  factory Venta.fromJson(Map<String, dynamic> j) => Venta(
    id: j['id'] as int,
    uid: j['uid'] as String?,
    numero: j['numero'] as int,
    fecha: _s(j['fecha']),
    creado: DateTime.parse(_s(j['creado'])),
    items: (j['items'] as List).map((e) => ItemVenta.fromJson(e as Map<String, dynamic>)).toList(),
    total: _d(j['total']),
    metodoPago: _s(j['metodo_pago']),
    anulada: j['estado'] == 'cancelado',
    recibido: j['recibido'] == null ? null : _d(j['recibido']),
    notas: _s(j['notas']),
  );
}

/// Venta guardada en el celular porque no había conexión. Se envía sola cuando vuelve el wifi.
class VentaPendiente {
  VentaPendiente({required this.uid, required this.datos, required this.creado, this.error});
  final String uid;
  final Map<String, dynamic> datos; // lo que se envía a POST /api/ventas (incluye uid y hora real)
  final DateTime creado;
  String? error; // si el servidor la rechazó (p. ej. producto inexistente): requiere revisión

  /// Se arma cada vez (no se guarda) para reflejar cambios en `error`.
  Venta get venta => Venta(
    id: 0,
    numero: 0,
    fecha: fechaIso(creado.toLocal()),
    creado: creado,
    uid: uid,
    pendiente: true,
    error: error,
    metodoPago: datos['metodo_pago'] as String,
    recibido: (datos['recibido'] as num?)?.toDouble(),
    notas: _s(datos['notas']),
    items: [
      for (final i in (datos['items'] as List).cast<Map<String, dynamic>>())
        ItemVenta(
          productoId: i['producto_id'] as int?,
          nombre: _s(i['nombre']),
          categoria: _s(i['categoria']),
          cantidad: _d(i['cantidad']),
          precioUnit: _d(i['precio_unit']),
          nota: _s(i['nota']),
        ),
    ],
    total: (datos['items'] as List).fold(0.0, (s, i) => s + _d(i['cantidad']) * _d(i['precio_unit'])),
  );

  factory VentaPendiente.fromJson(Map<String, dynamic> j) => VentaPendiente(
    uid: j['uid'] as String,
    datos: (j['datos'] as Map).cast<String, dynamic>(),
    creado: DateTime.parse(j['creado'] as String),
    error: j['error'] as String?,
  );
  Map<String, dynamic> toJson() => {'uid': uid, 'datos': datos, 'creado': creado.toUtc().toIso8601String(), 'error': error};
}

/// Venta en construcción.
class Carrito {
  final List<LineaCarrito> lineas = [];

  /// Suma una unidad a la línea "sola" del producto (sin adiciones). Un producto con adiciones
  /// siempre va en su propia línea: así pedir otro Zafiro no cambia el que ya tiene adición.
  /// Producto con sabores/frutas/salsas elegidos: siempre en su propia línea.
  void agregarCon(Producto p, Seleccion s) => lineas.add(LineaCarrito(producto: p)..seleccion = s);

  void agregar(Producto p, [double n = 1]) {
    final i = lineas.indexWhere((l) => l.producto.id == p.id && l.adiciones.isEmpty && l.seleccion == null);
    if (i >= 0) {
      lineas[i].cantidad += n;
    } else {
      lineas.add(LineaCarrito(producto: p, cantidad: n));
    }
  }

  /// Fija la cantidad de un producto (0 = quitarlo). Útil para "se vendieron 4".
  void fijarCantidad(Producto p, double n) {
    final i = lineas.indexWhere((l) => l.producto.id == p.id && l.adiciones.isEmpty && l.seleccion == null);
    if (n <= 0) {
      if (i >= 0) lineas.removeAt(i);
    } else if (i >= 0) {
      lineas[i].cantidad = n;
    } else {
      lineas.add(LineaCarrito(producto: p, cantidad: n));
    }
  }

  void quitarUno(int i) {
    lineas[i].cantidad--;
    if (lineas[i].cantidad <= 0) lineas.removeAt(i);
  }

  /// Nota opcional de la venta.
  String nota = '';

  void vaciar() {
    lineas.clear();
    nota = '';
  }

  double cantidadDe(int productoId) => lineas.where((l) => l.producto.id == productoId).fold(0.0, (s, l) => s + l.cantidad);
  double get unidades => lineas.fold(0.0, (s, l) => s + l.cantidad);
  double get total => lineas.fold(0.0, (s, l) => s + l.total);
  bool get vacio => lineas.isEmpty;

  /// Datos para POST /api/ventas. Incluye nombre y precio por si el producto deja de existir
  /// antes de que llegue una venta hecha sin conexión (el servidor usa su propio precio si el producto existe).
  /// Cada adición va como un producto más, con la nota `Adición: producto` (así se cuenta en informes y Excel).
  Map<String, dynamic> aJson(String metodoPago, double? recibido, {required String uid, required DateTime creado}) => {
    'uid': uid,
    'creado': creado.toUtc().toIso8601String(),
    'metodo_pago': metodoPago,
    'recibido': recibido,
    if (nota.trim().isNotEmpty) 'notas': nota.trim(),
    'items': [
      for (final l in lineas) ...[
        {
          'producto_id': l.producto.id,
          'cantidad': l.cantidad,
          'nombre': l.producto.nombre,
          'categoria': l.producto.categoria,
          'precio_unit': l.producto.precio,
          if (l.seleccion != null) 'nota': l.seleccion!.texto,
        },
        for (final a in l.adiciones)
          {
            'producto_id': a.producto.id,
            'cantidad': l.cantidad,
            'nombre': a.producto.nombre,
            'categoria': a.producto.categoria,
            'precio_unit': a.producto.precio,
            'nota': 'Adición: ${l.producto.nombre}${a.detalle.isEmpty ? '' : ' · ${a.detalle}'}',
          },
      ],
    ],
  };
}

class LineaCarrito {
  LineaCarrito({required this.producto, this.cantidad = 1});
  final Producto producto;
  double cantidad;

  /// Adiciones de esta línea (cada unidad de la línea las lleva).
  final List<AdicionElegida> adiciones = [];

  /// Sabores, frutas, salsas y toppings elegidos (si el producto los lleva).
  Seleccion? seleccion;
  double get precioUnidad => producto.precio + adiciones.fold(0.0, (s, a) => s + a.producto.precio);
  double get total => cantidad * precioUnidad;
}

// ============================ Resumen del día ============================
class ProductoVendido {
  ProductoVendido(this.nombre, this.categoria);
  final String nombre;
  final String categoria;
  double unidades = 0;
  double total = 0;
  double precioMin = double.infinity;
  double precioMax = 0;

  /// Precio único si no cambió durante el día (para mostrar "4 × $18.500").
  double? get precioUnico => precioMin == precioMax ? precioMin : null;
}

class CategoriaVendida {
  CategoriaVendida(this.nombre);
  final String nombre;
  final List<ProductoVendido> productos = [];
  double get unidades => productos.fold(0.0, (s, p) => s + p.unidades);
  double get total => productos.fold(0.0, (s, p) => s + p.total);
}

class Acumulado {
  int ventas = 0;
  double total = 0;
}

/// Los "apuntes del día": se calculan en el celular a partir de las ventas (sin pedir nada más al servidor).
class ResumenDia {
  ResumenDia._();

  int ventas = 0;
  double total = 0;
  double unidades = 0;
  int anuladas = 0;
  double totalAnuladas = 0;
  int pendientes = 0;
  double totalPendientes = 0;
  final Map<String, Acumulado> porMetodo = {};
  final Map<int, Acumulado> porHora = {};
  final List<CategoriaVendida> categorias = [];

  double get ticketPromedio => ventas == 0 ? 0 : total / ventas;

  List<MapEntry<String, Acumulado>> get metodosOrdenados => porMetodo.entries.toList()..sort((a, b) => b.value.total.compareTo(a.value.total));

  factory ResumenDia.desde(Iterable<Venta> lista, {List<String> ordenCategorias = const []}) {
    final r = ResumenDia._();
    final productos = <String, ProductoVendido>{};
    for (final v in lista) {
      if (v.anulada) {
        r.anuladas++;
        r.totalAnuladas += v.total;
        continue;
      }
      if (v.pendiente) {
        r.pendientes++;
        r.totalPendientes += v.total;
      }
      r.ventas++;
      r.total += v.total;
      (r.porMetodo[v.metodoPago] ??= Acumulado())
        ..ventas += 1
        ..total += v.total;
      (r.porHora[v.creado.toLocal().hour] ??= Acumulado())
        ..ventas += 1
        ..total += v.total;
      for (final i in v.items) {
        r.unidades += i.cantidad;
        final p = productos[i.productoId != null ? '${i.productoId}' : 'n:${i.nombre}'] ??= ProductoVendido(i.nombre, i.categoria);
        p.unidades += i.cantidad;
        p.total += i.total;
        if (i.precioUnit < p.precioMin) p.precioMin = i.precioUnit;
        if (i.precioUnit > p.precioMax) p.precioMax = i.precioUnit;
      }
    }
    final cats = <String, CategoriaVendida>{};
    for (final p in productos.values) {
      (cats[p.categoria] ??= CategoriaVendida(p.categoria)).productos.add(p);
    }
    for (final c in cats.values) {
      c.productos.sort((a, b) => b.unidades != a.unidades ? b.unidades.compareTo(a.unidades) : a.nombre.compareTo(b.nombre));
    }
    int orden(String c) {
      final i = ordenCategorias.indexOf(c);
      return i < 0 ? 999 : i;
    }

    r.categorias.addAll(
      cats.values.toList()..sort((a, b) => orden(a.nombre) != orden(b.nombre) ? orden(a.nombre).compareTo(orden(b.nombre)) : a.nombre.compareTo(b.nombre)),
    );
    return r;
  }

  /// Texto para pegar en WhatsApp o en una nota.
  String comoTexto({required String negocio, required String fecha}) {
    final b = StringBuffer()
      ..writeln('*$negocio – Ventas del ${fechaCorta(fecha)}*')
      ..writeln('Total: ${dinero(total)} ($ventas ${ventas == 1 ? 'venta' : 'ventas'}, ${cantidad(unidades)} productos)');
    for (final c in categorias) {
      b
        ..writeln()
        ..writeln('_${c.nombre}_');
      for (final p in c.productos) {
        final pu = p.precioUnico;
        b.writeln('${cantidad(p.unidades)} × ${p.nombre}${pu != null ? ' (${dinero(pu)})' : ''} = ${dinero(p.total)}');
      }
    }
    if (anuladas > 0) {
      b
        ..writeln()
        ..writeln('Anuladas: $anuladas (${dinero(totalAnuladas)})');
    }
    if (pendientes > 0) b.writeln('Sin enviar al servidor: $pendientes (${dinero(totalPendientes)})');
    return b.toString().trimRight();
  }
}
