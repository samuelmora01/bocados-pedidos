"""Base de datos SQLite y cálculo de costos.

Pensado para equipos de pocos recursos: sqlite3 de la librería estándar (sin ORM),
una conexión por hilo y modo WAL para que lecturas y escrituras no se bloqueen.
"""
from __future__ import annotations

import json
import os
import sqlite3
import threading
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
DATA_DIR = RAIZ / "data"
SEED_PATH = DATA_DIR / "seed.json"


def db_path() -> Path:
    return Path(os.environ.get("BOCADOS_DB", DATA_DIR / "bocados.db"))


SCHEMA = """
CREATE TABLE IF NOT EXISTS config (clave TEXT PRIMARY KEY, valor TEXT);
CREATE TABLE IF NOT EXISTS insumos (
  id INTEGER PRIMARY KEY, nombre TEXT NOT NULL, tipo TEXT DEFAULT 'ALIMENTO', categoria TEXT DEFAULT 'Otros',
  proveedor TEXT DEFAULT '', presentacion REAL NOT NULL DEFAULT 1, unidad TEXT NOT NULL DEFAULT 'gr',
  precio_presentacion REAL NOT NULL DEFAULT 0, actualizado TEXT);
CREATE TABLE IF NOT EXISTS preparaciones (
  id INTEGER PRIMARY KEY, nombre TEXT NOT NULL, rendimiento REAL NOT NULL DEFAULT 1, unidad TEXT NOT NULL DEFAULT 'gr');
CREATE TABLE IF NOT EXISTS categorias (nombre TEXT PRIMARY KEY, orden INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS productos (
  id INTEGER PRIMARY KEY, nombre TEXT NOT NULL, categoria TEXT NOT NULL, precio REAL NOT NULL DEFAULT 0,
  descripcion TEXT DEFAULT '', activo INTEGER NOT NULL DEFAULT 1);
CREATE TABLE IF NOT EXISTS receta_lineas (
  id INTEGER PRIMARY KEY, dueno_tipo TEXT NOT NULL CHECK (dueno_tipo IN ('producto','preparacion')),
  dueno_id INTEGER NOT NULL, orden INTEGER DEFAULT 0, nombre TEXT DEFAULT '', cantidad REAL NOT NULL DEFAULT 0,
  unidad TEXT DEFAULT '', insumo_id INTEGER REFERENCES insumos(id) ON DELETE SET NULL,
  preparacion_id INTEGER REFERENCES preparaciones(id) ON DELETE SET NULL, costo_fijo REAL);
CREATE INDEX IF NOT EXISTS ix_lineas_dueno ON receta_lineas(dueno_tipo, dueno_id);
CREATE TABLE IF NOT EXISTS pedidos (
  id INTEGER PRIMARY KEY, numero INTEGER NOT NULL, fecha TEXT NOT NULL, creado TEXT NOT NULL, actualizado TEXT NOT NULL,
  tipo TEXT NOT NULL DEFAULT 'mesa', mesa TEXT DEFAULT '', cliente TEXT DEFAULT '', telefono TEXT DEFAULT '',
  direccion TEXT DEFAULT '', domicilio REAL NOT NULL DEFAULT 0, descuento REAL NOT NULL DEFAULT 0, notas TEXT DEFAULT '',
  estado TEXT NOT NULL DEFAULT 'nuevo', pagado INTEGER NOT NULL DEFAULT 0, metodo_pago TEXT DEFAULT '', recibido REAL,
  pagado_en TEXT, subtotal REAL NOT NULL DEFAULT 0, total REAL NOT NULL DEFAULT 0, costo REAL NOT NULL DEFAULT 0,
  motivo_cancelacion TEXT DEFAULT '');
CREATE INDEX IF NOT EXISTS ix_pedidos_fecha ON pedidos(fecha);
CREATE INDEX IF NOT EXISTS ix_pedidos_abiertos ON pedidos(estado, pagado);
CREATE TABLE IF NOT EXISTS pedido_items (
  id INTEGER PRIMARY KEY, pedido_id INTEGER NOT NULL REFERENCES pedidos(id) ON DELETE CASCADE, producto_id INTEGER,
  nombre TEXT NOT NULL, categoria TEXT DEFAULT '', cantidad REAL NOT NULL DEFAULT 1, precio_unit REAL NOT NULL,
  costo_unit REAL NOT NULL DEFAULT 0, nota TEXT DEFAULT '');
CREATE INDEX IF NOT EXISTS ix_items_pedido ON pedido_items(pedido_id);
CREATE TABLE IF NOT EXISTS gastos (
  id INTEGER PRIMARY KEY, fecha TEXT NOT NULL, creado TEXT NOT NULL, concepto TEXT NOT NULL,
  categoria TEXT NOT NULL DEFAULT 'Insumos', valor REAL NOT NULL, metodo_pago TEXT NOT NULL DEFAULT 'Efectivo', notas TEXT DEFAULT '');
CREATE INDEX IF NOT EXISTS ix_gastos_fecha ON gastos(fecha);
-- Cierre del día (cuadre de caja), con la misma estructura del Excel "Cuadre caja"
CREATE TABLE IF NOT EXISTS cierres (
  fecha TEXT PRIMARY KEY,
  base REAL NOT NULL DEFAULT 150000,
  saldo_anterior REAL NOT NULL DEFAULT 0,
  venta_dia REAL NOT NULL DEFAULT 0,          -- copia de las ventas registradas al confirmar
  anchetas REAL NOT NULL DEFAULT 0,
  ventas_aliadas REAL NOT NULL DEFAULT 0,
  prestamos REAL NOT NULL DEFAULT 0,
  anticipos REAL NOT NULL DEFAULT 0,
  otros_ingresos REAL NOT NULL DEFAULT 0,
  consignar REAL NOT NULL DEFAULT 0,
  billetes REAL NOT NULL DEFAULT 0,
  monedas REAL NOT NULL DEFAULT 0,
  ahorro REAL NOT NULL DEFAULT 0,
  notas TEXT DEFAULT '',
  confirmado INTEGER NOT NULL DEFAULT 0,
  actualizado TEXT,
  origen TEXT NOT NULL DEFAULT 'app'           -- app | importado
);
CREATE TABLE IF NOT EXISTS sabores_dia (fecha TEXT PRIMARY KEY, sabores TEXT NOT NULL, actualizado TEXT);
-- Recibos de pagos a distribuidores leídos con el escáner (código único: no se registran dos veces)
CREATE TABLE IF NOT EXISTS recibos (
  id INTEGER PRIMARY KEY, fecha TEXT NOT NULL, creado TEXT NOT NULL, codigo TEXT NOT NULL UNIQUE, formato TEXT DEFAULT '',
  proveedor TEXT NOT NULL, valor REAL NOT NULL, notas TEXT DEFAULT ''
);
-- Turnos de las trabajadoras: horas trabajadas y su pago (el pago queda también en gastos como "Nomina <nombre>")
CREATE TABLE IF NOT EXISTS turnos (
  id INTEGER PRIMARY KEY, fecha TEXT NOT NULL, creado TEXT NOT NULL, nombre TEXT NOT NULL, entrada TEXT NOT NULL, salida TEXT NOT NULL,
  horas REAL NOT NULL, valor_hora REAL NOT NULL DEFAULT 0, valor REAL NOT NULL, gasto_id INTEGER, notas TEXT DEFAULT ''
);
CREATE INDEX IF NOT EXISTS ix_turnos_fecha ON turnos(fecha);
-- Pendientes: cosas que faltan (comprar, hacer…). Se marcan como listas y salen de la lista.
CREATE TABLE IF NOT EXISTS pendientes (
  id INTEGER PRIMARY KEY, texto TEXT NOT NULL, notas TEXT DEFAULT '', creado TEXT NOT NULL, hecho INTEGER NOT NULL DEFAULT 0, hecho_en TEXT
);
CREATE TABLE IF NOT EXISTS cajas (
  fecha TEXT PRIMARY KEY, base REAL NOT NULL DEFAULT 0, abierta_en TEXT, contado REAL, cerrada_en TEXT, notas TEXT DEFAULT '');
"""

_local = threading.local()


def conn() -> sqlite3.Connection:
    """Conexión SQLite del hilo actual (FastAPI ejecuta endpoints síncronos en un pool de hilos)."""
    c = getattr(_local, "conn", None)
    path = str(db_path())
    if c is None or getattr(_local, "path", None) != path:
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        c = sqlite3.connect(path, isolation_level=None, check_same_thread=False, timeout=10)
        c.row_factory = sqlite3.Row
        c.execute("PRAGMA journal_mode = WAL")
        c.execute("PRAGMA synchronous = NORMAL")   # seguro con WAL y mucho más rápido en discos lentos
        c.execute("PRAGMA foreign_keys = ON")
        _local.conn, _local.path = c, path
    return c


def rows(sql: str, *args) -> list[dict]:
    return [dict(r) for r in conn().execute(sql, args).fetchall()]


def row(sql: str, *args) -> dict | None:
    r = conn().execute(sql, args).fetchone()
    return dict(r) if r else None


def run(sql: str, *args) -> sqlite3.Cursor:
    return conn().execute(sql, args)


_tx_lock = threading.RLock()


@contextmanager
def tx():
    """Transacción serializada (SQLite admite un escritor a la vez)."""
    with _tx_lock:
        c = conn()
        c.execute("BEGIN IMMEDIATE")
        try:
            yield c
            c.execute("COMMIT")
        except Exception:
            c.execute("ROLLBACK")
            raise


# ---------------- Fechas (Colombia, UTC-5 sin horario de verano) ----------------
COL = timezone(timedelta(hours=-5))


def ahora_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def fecha_local() -> str:
    return datetime.now(COL).date().isoformat()


# ---------------- Configuración ----------------
CONFIG_DEFAULT = {
    "negocio": "Bocados",
    "food_cost_objetivo": "0.33",
    "impoconsumo": "0.08",
    "cobra_impoconsumo": "0",
    "metodos_pago": "Efectivo,Nequi,Daviplata,Transferencia,Tarjeta",
    "categorias_gasto": "Insumos,Desechables,Servicios,Arriendo,Nómina,Transporte,Mantenimiento,Publicidad,Otros",
    "pin_admin": "",
    "whatsapp": "573000000000",
    "carpeta_respaldo_extra": "",   # p. ej. una carpeta de Google Drive/OneDrive o una USB
    "base_diaria": "150000",        # base de caja de cada día (cuadre de caja)
}


def get_config() -> dict:
    cfg = dict(CONFIG_DEFAULT)
    for r in rows("SELECT clave, valor FROM config"):
        cfg[r["clave"]] = r["valor"]
    return cfg


def set_config(obj: dict) -> None:
    for k, v in obj.items():
        if k in CONFIG_DEFAULT:
            run("INSERT INTO config(clave, valor) VALUES (?, ?) ON CONFLICT(clave) DO UPDATE SET valor = excluded.valor",
                k, "" if v is None else str(v))


# ---------------- Inicialización y semilla ----------------
def _columnas(tabla: str) -> set[str]:
    return {r["name"] for r in rows(f"PRAGMA table_info({tabla})")}


def migrar() -> None:
    """Cambios de estructura para bases creadas con versiones anteriores (idempotente)."""
    if "uid" not in _columnas("pedidos"):
        # Identificador que pone el celular a cada venta: si reintenta por mala señal, no se duplica
        run("ALTER TABLE pedidos ADD COLUMN uid TEXT")
    run("CREATE UNIQUE INDEX IF NOT EXISTS ix_pedidos_uid ON pedidos(uid)")
    run("CREATE INDEX IF NOT EXISTS ix_items_producto ON pedido_items(producto_id)")
    if "origen" not in _columnas("gastos"):
        # De dónde vino el gasto: web (Cuentas), cierre (app) o importado (Excel de cuadre)
        run("ALTER TABLE gastos ADD COLUMN origen TEXT NOT NULL DEFAULT 'web'")
    if "gasto_id" not in _columnas("recibos"):
        # El pago (gasto) que generó el recibo: al borrar uno se borra el otro
        run("ALTER TABLE recibos ADD COLUMN gasto_id INTEGER")
    _agregar_desayunos()
    if "notas" not in _columnas("turnos"):
        run("ALTER TABLE turnos ADD COLUMN notas TEXT DEFAULT ''")


# Desayunos (regalos por encargo): última categoría de la carta. Al venderlos solo se anota una nota.
DESAYUNOS = [
    ("Desayuno sorpresa #1", 52000, "Sánduche clásico, jugo y fruta."), ("Desayuno sorpresa #2", 68000, "Sánduche cubano, jugo, fruta y galleta."),
    ("Desayuno sorpresa #3", 88000, "Dos sánduches, malteada, fruta y tarjeta."), ("Desayuno infantil", 45000, "Waffle con fruta y jugo."),
    ("Mini desayuno", 34000, "Sánduche, jugo y galleta."), ("Bandeja de picnic", 40000, "Fruta, sánduche de jamón y queso…"),
]


def _agregar_desayunos() -> None:
    if row("SELECT COUNT(*) n FROM productos")["n"] == 0 or row("SELECT 1 FROM categorias WHERE nombre = 'Desayunos'"):
        return  # base nueva (la semilla aún no se carga) o ya están
    run("INSERT INTO categorias(nombre, orden) VALUES ('Desayunos', (SELECT COALESCE(MAX(orden),0)+100 FROM categorias))")
    for nombre, precio, desc in DESAYUNOS:
        if not row("SELECT 1 FROM productos WHERE nombre = ?", nombre):
            run("INSERT INTO productos(nombre, categoria, precio, descripcion, activo) VALUES (?, 'Desayunos', ?, ?, 1)", nombre, precio, desc)


def verificar_sqlite() -> None:
    """Las listas de ventas las arma SQLite como JSON (más rápido en equipos viejos): requiere funciones JSON."""
    try:
        conn().execute("SELECT json_group_array(json_object('a', 1))").fetchone()
    except sqlite3.OperationalError as e:
        raise RuntimeError(
            f"El SQLite de este Python ({sqlite3.sqlite_version}) no tiene funciones JSON. "
            "Instala Python 3.10 o más reciente desde python.org y vuelve a iniciar Bocados.") from e


def init_db() -> bool:
    verificar_sqlite()
    conn().executescript(SCHEMA)
    migrar()
    if row("SELECT COUNT(*) n FROM productos")["n"] > 0 or not SEED_PATH.exists():
        return False
    seed = json.loads(SEED_PATH.read_text(encoding="utf-8"))
    hoy = ahora_iso()
    with tx():
        for i in seed["insumos"]:
            run("INSERT INTO insumos(id,nombre,tipo,categoria,proveedor,presentacion,unidad,precio_presentacion,actualizado) VALUES (?,?,?,?,?,?,?,?,?)",
                i["id"], i["nombre"], i["tipo"], i["categoria"], i["proveedor"], i["presentacion"], i["unidad"], i["precio_presentacion"], hoy)
        for p in seed["preparaciones"]:
            run("INSERT INTO preparaciones(id,nombre,rendimiento,unidad) VALUES (?,?,?,?)", p["id"], p["nombre"], p["rendimiento"], p.get("unidad") or "gr")
        for n, c in enumerate(seed["categorias"]):
            run("INSERT OR IGNORE INTO categorias(nombre,orden) VALUES (?,?)", c, n)
        for p in seed["productos"]:
            run("INSERT INTO productos(id,nombre,categoria,precio,descripcion,activo) VALUES (?,?,?,?,?,?)",
                p["id"], p["nombre"], p["categoria"], p["precio"], p.get("descripcion", ""), 1 if p["activo"] else 0)
        for p in seed["preparaciones"]:
            guardar_lineas("preparacion", p["id"], p["lineas"])
        for p in seed["productos"]:
            guardar_lineas("producto", p["id"], p["lineas"])
    _agregar_desayunos()
    return True


def guardar_lineas(dueno_tipo: str, dueno_id: int, lineas: list[dict]) -> None:
    run("DELETE FROM receta_lineas WHERE dueno_tipo = ? AND dueno_id = ?", dueno_tipo, dueno_id)
    for n, l in enumerate(lineas or []):
        insumo = int(l["insumo_id"]) if l.get("insumo_id") else None
        prep = int(l["preparacion_id"]) if not insumo and l.get("preparacion_id") else None
        fijo = float(l.get("costo_fijo") or 0) if not insumo and not prep else None
        run("""INSERT INTO receta_lineas(dueno_tipo,dueno_id,orden,nombre,cantidad,unidad,insumo_id,preparacion_id,costo_fijo)
               VALUES (?,?,?,?,?,?,?,?,?)""",
            dueno_tipo, dueno_id, n, str(l.get("nombre") or ""), float(l.get("cantidad") or 0), str(l.get("unidad") or ""), insumo, prep, fijo)


# ---------------- Costos ----------------
_cache_costos: dict[str, "Costos"] = {}


def costos() -> "Costos":
    """Costos en caché: se recalculan solo cuando cambia la carta, no en cada pedido."""
    clave = str(db_path())
    cx = _cache_costos.get(clave)
    if cx is None:
        cx = _cache_costos[clave] = Costos()
    return cx


def invalidar_costos() -> None:
    _cache_costos.pop(str(db_path()), None)


class Costos:
    """Calcula en memoria el costo de insumos, preparaciones (con sub-recetas) y productos."""

    def __init__(self):
        self.costo_insumo = {i["id"]: (i["precio_presentacion"] / i["presentacion"] if i["presentacion"] else 0)
                             for i in rows("SELECT id, presentacion, precio_presentacion FROM insumos")}
        self.preps = {p["id"]: p for p in rows("SELECT * FROM preparaciones")}
        self.lineas_de: dict[tuple[str, int], list[dict]] = {}
        for l in rows("SELECT * FROM receta_lineas ORDER BY dueno_tipo, dueno_id, orden"):
            self.lineas_de.setdefault((l["dueno_tipo"], l["dueno_id"]), []).append(l)
        self.costo_prep: dict[int, float] = {}
        self._visitando: set[int] = set()
        for pid in self.preps:
            self.unit_prep(pid)

    def unit_prep(self, pid: int) -> float:
        if pid in self.costo_prep:
            return self.costo_prep[pid]
        if pid in self._visitando or pid not in self.preps:
            return 0.0  # evita ciclos
        self._visitando.add(pid)
        total = sum(self.linea(l) for l in self.lineas_de.get(("preparacion", pid), []))
        self._visitando.discard(pid)
        u = total / (self.preps[pid]["rendimiento"] or 1)
        self.costo_prep[pid] = u
        return u

    def linea(self, l: dict) -> float:
        if l.get("insumo_id"):
            return l["cantidad"] * self.costo_insumo.get(l["insumo_id"], 0)
        if l.get("preparacion_id"):
            return l["cantidad"] * self.unit_prep(l["preparacion_id"])
        return l.get("costo_fijo") or 0

    def producto(self, pid: int) -> float:
        return sum(self.linea(l) for l in self.lineas_de.get(("producto", pid), []))
