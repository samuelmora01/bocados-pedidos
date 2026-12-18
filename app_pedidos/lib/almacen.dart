import 'package:shared_preferences/shared_preferences.dart';

/// Lo que la app guarda en el celular: la carta (para poder vender sin conexión),
/// la configuración y las ventas que aún no llegan al servidor.
abstract class Almacen {
  String? leer(String clave);
  Future<void> guardar(String clave, String valor);
  Future<void> borrar(String clave);
}

class AlmacenPrefs implements Almacen {
  AlmacenPrefs(this._p);
  final SharedPreferences _p;

  @override
  String? leer(String clave) => _p.getString(clave);
  @override
  Future<void> guardar(String clave, String valor) => _p.setString(clave, valor);
  @override
  Future<void> borrar(String clave) => _p.remove(clave);
}

/// Para pruebas.
class AlmacenMemoria implements Almacen {
  final Map<String, String> datos = {};
  @override
  String? leer(String clave) => datos[clave];
  @override
  Future<void> guardar(String clave, String valor) async => datos[clave] = valor;
  @override
  Future<void> borrar(String clave) async => datos.remove(clave);
}

class Claves {
  static const servidor = 'servidor';
  static const menu = 'cache_menu';
  static const config = 'cache_config';
  static const cola = 'cola_ventas';
  static const ultimoMetodo = 'ultimo_metodo';
  static const clave = 'clave_acceso';
  static const tema = 'tema'; // light | dark | system
  static const modoCocina = 'modo_cocina'; // '1' = este equipo es la pantalla de cocina
  static const cocina = 'ajustes_cocina';
}
