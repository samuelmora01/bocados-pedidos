"""Modo demo (BOCADOS_DEMO=1): base de datos de ejemplo que se siembra sola y se reinicia periódicamente.

Pensado para desplegar la web de administración gratis (por ejemplo en Vercel, donde el disco es efímero):
- Siembra la carta de ejemplo (data/seed.json) y ~2 semanas de ventas, gastos, turnos y pendientes INVENTADOS,
  calculados respecto a la fecha de hoy para que la web siempre se vea "viva".
- Sin PIN: cualquiera que abra la demo puede explorar y editar.
- Cada DEMO_TTL_MIN minutos (30 por defecto) o al pulsar "Restablecer datos", todo vuelve al estado inicial.
"""
from __future__ import annotations

import os
import random
import threading
import time
from datetime import datetime, timedelta, timezone

from . import db
from .db import COL, fecha_local, row, rows, run, tx

ACTIVO = bool(os.environ.get("BOCADOS_DEMO"))
TTL = float(os.environ.get("DEMO_TTL_MIN", "30")) * 60
_lock = threading.Lock()
_sembrado_en = 0.0

PROVEEDORES = ["Panadería Aurora", "Lácteos Monteverde", "Carnes La Pradera", "Frutas y Verduras del Valle", "Helados Nube",
               "Mayorista Central", "Empaques Express", "Granja Los Sauces"]
TRABAJADORAS = [("Ana", 8000), ("Bruno", 8000), ("Carla", 8500), ("Diego", 8000)]
METODOS = ["Efectivo"] * 5 + ["Nequi"] * 3 + ["Transferencia", "Tarjeta"]
# Popularidad relativa de cada producto (los que no aparecen casi no se venden)
PESOS = {"Clásico de pollo": 10, "Jamón y queso": 8, "Cubano": 6, "Veggie": 3, "Miel y mostaza": 5, "Crepe de pollo": 3, "Crepe de fresa": 3,
         "Copa Brisa": 5, "Copa Volcán": 4, "Copa Tropical": 3, "Banana split": 3, "Conito feliz": 5, "Osito de fresa": 3,
         "Waffle clásico": 5, "Waffle de frutas": 3, "Malteada de vainilla": 4, "Malteada de chocolate": 5, "Malteada de fresa": 3,
         "Tinto": 8, "Capuchino": 5, "Chocolate caliente": 3, "Agua embotellada": 4, "Jugo de mango": 3, "Jugo de mora": 3,
         "Limonada natural": 5, "Limonada de mango": 3, "Cono sencillo": 7, "Cono doble": 5, "Brownie con helado": 3,
         "Oblea con arequipe": 4, "Papas chips": 4, "Galleta de avena": 3, "Bola de helado": 3}
DIAS = 14


def _utc(dia: datetime, hora: int, minuto: int) -> str:
    local = dia.replace(hour=hora, minute=minuto, second=random.randint(0, 59), microsecond=0, tzinfo=COL)
    return local.astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def sembrar() -> None:
    """Agrega datos de ejemplo si la base está vacía (después de db.init_db())."""
    global _sembrado_en
    _sembrado_en = time.time()
    if row("SELECT COUNT(*) n FROM pedidos")["n"]:
        return
    rnd = random.Random(2026)
    random.seed(2026)
    productos = {p["nombre"]: p for p in rows("SELECT id, nombre, categoria, precio FROM productos WHERE activo = 1")}
    nombres = [n for n in PESOS if n in productos]
    pesos = [PESOS[n] for n in nombres]
    costos = db.costos()
    hoy = datetime.now(COL).replace(hour=0, minute=0, second=0, microsecond=0)
    with tx():
        for atras in range(DIAS, -1, -1):
            dia = hoy - timedelta(days=atras)
            f = dia.date().isoformat()
            finde = dia.weekday() >= 5
            n_ventas = rnd.randint(28, 40) if finde else rnd.randint(16, 28)
            horas = sorted(rnd.choices(range(10, 21), weights=[2, 3, 6, 8, 5, 3, 4, 6, 7, 5, 2], k=n_ventas))
            for num, h in enumerate(horas, 1):
                items = {}
                for _ in range(rnd.choice([1, 1, 2, 2, 3])):
                    items[rnd.choices(nombres, pesos)[0]] = rnd.choice([1, 1, 1, 2])
                lineas = [(productos[n], c) for n, c in items.items()]
                subtotal = sum(p["precio"] * c for p, c in lineas)
                costo = sum(costos.producto(p["id"]) * c for p, c in lineas)
                creado = _utc(dia, h, rnd.randint(0, 59))
                vid = run("""INSERT INTO pedidos(numero, fecha, creado, actualizado, tipo, estado, pagado, metodo_pago, pagado_en,
                                                  descuento, subtotal, total, costo, uid) VALUES (?,?,?,?,'mostrador','entregado',1,?,?,0,?,?,?,?)""",
                          num, f, creado, creado, rnd.choice(METODOS), creado, subtotal, subtotal, costo, f"demo-{f}-{num}").lastrowid
                for p, c in lineas:
                    run("INSERT INTO pedido_items(pedido_id, producto_id, nombre, categoria, cantidad, precio_unit, costo_unit, nota) VALUES (?,?,?,?,?,?,?,'')",
                        vid, p["id"], p["nombre"], p["categoria"], c, p["precio"], costos.producto(p["id"]))
            # Compras a proveedores (Costos), servicios y nómina (Gastos)
            for prov in rnd.sample(PROVEEDORES, rnd.randint(1, 3)):
                run("INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen) VALUES (?,?,?,?,?,?,?,'app')",
                    f, _utc(dia, 9, 30), prov, "Costos", rnd.randrange(30, 120) * 1000, rnd.choice(["Efectivo", "Efectivo", "Transferencia"]), "Compra de insumos")
            if dia.day in (1, 15) or atras == 7:
                run("INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen) VALUES (?,?,?,?,?,?,?,'app')",
                    f, _utc(dia, 8, 0), "Servicios públicos", "Gastos", rnd.randrange(180, 320) * 1000, "Transferencia", "")
            if atras >= 1:
                for nombre, vh in rnd.sample(TRABAJADORAS, 2):
                    entrada, salida = ("09:00", "17:00") if rnd.random() < .6 else ("11:00", "20:00")
                    horas_t = (int(salida[:2]) - int(entrada[:2]))
                    valor = horas_t * vh
                    gid = run("INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen) VALUES (?,?,?,'Gastos',?,'Efectivo','','turno')",
                              f, _utc(dia, 20, 30), f"Nomina {nombre}", valor).lastrowid
                    run("INSERT INTO turnos(fecha, creado, nombre, entrada, salida, horas, valor_hora, valor, gasto_id, notas) VALUES (?,?,?,?,?,?,?,?,?,'')",
                        f, _utc(dia, 20, 30), nombre, entrada, salida, horas_t, vh, valor, gid)
        run("INSERT OR REPLACE INTO sabores_dia(fecha, sabores, actualizado) VALUES (?,?,?)",
            fecha_local(), '["Chocolate", "Fresa", "Vainilla", "Arequipe", "Maracuyá", "Mora"]', db.ahora_iso())
        for texto, notas in [("Comprar vasos de 12 oz", "Quedan pocos para el fin de semana"), ("Pedir helado de maracuyá", "Hablar con Helados Nube"),
                             ("Revisar la nevera de helados", "Hace ruido"), ("Imprimir la carta nueva", "")]:
            run("INSERT INTO pendientes(texto, notas, creado) VALUES (?,?,?)", texto, notas, db.ahora_iso())
    db.invalidar_costos()


def reiniciar() -> None:
    """Borra todos los datos y vuelve a sembrar el estado inicial."""
    global _sembrado_en
    with _lock:
        c = db.conn()
        tablas = [r["name"] for r in rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")]
        with tx():
            for t in tablas:
                run(f"DELETE FROM {t}")
        db.invalidar_costos()
        db.init_db()
        sembrar()
        _sembrado_en = time.time()


def iniciar() -> None:
    db.init_db()
    sembrar()


def vencido() -> bool:
    return ACTIVO and _sembrado_en and time.time() - _sembrado_en > TTL


class Middleware:
    """Reinicia la demo cuando pasa el tiempo y arma la base la primera vez (también en funciones serverless)."""

    def __init__(self, app_asgi):
        self.app = app_asgi

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http":
            if not _sembrado_en:
                iniciar()
            elif vencido():
                reiniciar()
        await self.app(scope, receive, send)
