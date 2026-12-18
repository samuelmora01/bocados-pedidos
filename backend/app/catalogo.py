"""Carta: menú público para vender y catálogo con costos para el administrador."""
from __future__ import annotations

from datetime import date, timedelta
from typing import Optional

from fastapi import APIRouter, Header, Request

from . import db
from .comun import bad, catalogo_cambio, leer_json, num, rapido, requiere_admin, txt
from .db import ahora_iso, fecha_local, get_config, row, rows, run, tx

router = APIRouter(prefix="/api", tags=["Carta"])

DIAS_MAS_VENDIDOS = 14
N_MAS_VENDIDOS = 8


@router.get("/menu", summary="Carta para vender (sin costos)")
def menu():
    """Productos visibles con su precio, categorías en el orden de la carta y los más vendidos de las últimas 2 semanas."""
    cats = [c["nombre"] for c in rows("SELECT nombre FROM categorias ORDER BY orden, nombre")]
    productos = rows("SELECT id, nombre, categoria, precio FROM productos WHERE activo = 1 ORDER BY nombre")
    usadas = {p["categoria"] for p in productos}
    desde = (date.fromisoformat(fecha_local()) - timedelta(days=DIAS_MAS_VENDIDOS)).isoformat()
    mas_vendidos = [r["producto_id"] for r in rows(
        """SELECT i.producto_id FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id JOIN productos pr ON pr.id = i.producto_id
           WHERE p.fecha >= ? AND p.pagado = 1 AND p.estado != 'cancelado' AND pr.activo = 1
           GROUP BY i.producto_id ORDER BY SUM(i.cantidad) DESC LIMIT ?""", desde, N_MAS_VENDIDOS)]
    from .opciones import datos_menu
    return rapido({"categorias": [c for c in cats if c in usadas], "productos": productos, "mas_vendidos": mas_vendidos,
                   **datos_menu(productos)})


def _lineas_dto(cx: db.Costos, tipo: str, did: int):
    return [{"id": l["id"], "nombre": l["nombre"], "cantidad": l["cantidad"], "unidad": l["unidad"], "insumo_id": l["insumo_id"],
             "preparacion_id": l["preparacion_id"], "costo_fijo": l["costo_fijo"], "costo": cx.linea(l)}
            for l in cx.lineas_de.get((tipo, did), [])]


@router.get("/catalogo", summary="Catálogo con costos (administrador)")
def catalogo(x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    cx = db.costos()
    cfg = get_config()
    fco = num(cfg["food_cost_objetivo"], 0.33) or 0.33
    imp = num(cfg["impoconsumo"], 0.08) if cfg["cobra_impoconsumo"] == "1" else 0
    insumos = [{**i, "costo_unidad": cx.costo_insumo.get(i["id"], 0)} for i in rows("SELECT * FROM insumos ORDER BY nombre")]
    preps = [{**p, "costo_unidad": cx.costo_prep.get(p["id"], 0), "lineas": _lineas_dto(cx, "preparacion", p["id"])}
             for p in rows("SELECT * FROM preparaciones ORDER BY nombre")]
    usos = rows("SELECT insumo_id, preparacion_id, dueno_tipo, dueno_id FROM receta_lineas")
    productos = []
    for p in rows("""SELECT p.* FROM productos p LEFT JOIN categorias c ON c.nombre = p.categoria
                     ORDER BY COALESCE(c.orden, 9999), p.categoria, p.nombre"""):
        costo = cx.producto(p["id"])
        neto = p["precio"] / (1 + imp)
        productos.append({**p, "activo": bool(p["activo"]), "costo": costo, "sin_receta": not cx.lineas_de.get(("producto", p["id"])),
                          "margen": neto - costo, "food_cost": costo / neto if neto > 0 else None,
                          "precio_sugerido": -(-(costo / fco) * (1 + imp) // 500) * 500,
                          "lineas": _lineas_dto(cx, "producto", p["id"])})
    return rapido({"productos": productos, "insumos": insumos, "preparaciones": preps,
                   "categorias": rows("SELECT nombre, orden FROM categorias ORDER BY orden, nombre"), "usos": usos})


# ---------------- Productos ----------------
@router.post("/productos", summary="Crear producto")
async def producto_crear(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_producto(None, await leer_json(request))


@router.put("/productos/{pid}", summary="Editar producto (precio, receta, visible…)")
async def producto_editar(pid: int, request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_producto(pid, await leer_json(request))


@router.delete("/productos/{pid}", summary="Eliminar producto")
def producto_borrar(pid: int, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    with tx():
        run("DELETE FROM receta_lineas WHERE dueno_tipo='producto' AND dueno_id=?", pid)
        run("DELETE FROM productos WHERE id=?", pid)
    catalogo_cambio()
    return {"ok": True}


def _guardar_producto(pid: Optional[int], b: dict):
    nombre = txt(b.get("nombre"), 120) or bad("Falta el nombre")
    categoria = txt(b.get("categoria"), 60) or "Otros"
    precio = num(b.get("precio"))
    if not 0 <= precio <= 10_000_000:
        bad("Precio inválido")
    with tx():
        run("INSERT OR IGNORE INTO categorias(nombre, orden) VALUES (?, (SELECT COALESCE(MAX(orden),0)+1 FROM categorias))", categoria)
        vals = (nombre, categoria, precio, txt(b.get("descripcion"), 500), 0 if b.get("activo") is False else 1)
        if pid:
            if not row("SELECT 1 FROM productos WHERE id = ?", pid):
                bad("El producto no existe")
            run("UPDATE productos SET nombre=?, categoria=?, precio=?, descripcion=?, activo=? WHERE id=?", *vals, pid)
        else:
            pid = run("INSERT INTO productos(nombre, categoria, precio, descripcion, activo) VALUES (?,?,?,?,?)", *vals).lastrowid
        if isinstance(b.get("lineas"), list):
            db.guardar_lineas("producto", pid, b["lineas"][:100])
    catalogo_cambio()
    return {"id": pid}


# ---------------- Insumos ----------------
@router.post("/insumos", summary="Crear insumo")
async def insumo_crear(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_insumo(None, await leer_json(request))


@router.put("/insumos/{iid}", summary="Editar insumo (p. ej. nuevo precio de compra)")
async def insumo_editar(iid: int, request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_insumo(iid, await leer_json(request))


@router.delete("/insumos/{iid}", summary="Eliminar insumo")
def insumo_borrar(iid: int, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    n = row("SELECT COUNT(*) n FROM receta_lineas WHERE insumo_id = ?", iid)["n"]
    if n:
        bad(f"Este insumo se usa en {n} receta(s). Quítalo de las recetas antes de borrarlo.")
    run("DELETE FROM insumos WHERE id = ?", iid)
    return {"ok": True}


def _guardar_insumo(iid: Optional[int], b: dict):
    nombre = txt(b.get("nombre"), 120) or bad("Falta el nombre")
    pres = num(b.get("presentacion"), 1)
    if pres <= 0:
        bad("La presentación debe ser mayor que 0")
    vals = (nombre, txt(b.get("tipo"), 40) or "ALIMENTO", txt(b.get("categoria"), 60) or "Otros", txt(b.get("proveedor"), 120),
            pres, txt(b.get("unidad"), 10) or "gr", max(0, num(b.get("precio_presentacion"))), ahora_iso())
    if iid:
        run("UPDATE insumos SET nombre=?, tipo=?, categoria=?, proveedor=?, presentacion=?, unidad=?, precio_presentacion=?, actualizado=? WHERE id=?", *vals, iid)
    else:
        iid = run("INSERT INTO insumos(nombre, tipo, categoria, proveedor, presentacion, unidad, precio_presentacion, actualizado) VALUES (?,?,?,?,?,?,?,?)", *vals).lastrowid
    catalogo_cambio()
    return {"id": iid}


# ---------------- Preparaciones ----------------
@router.post("/preparaciones", summary="Crear preparación (sub-receta)")
async def prep_crear(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_prep(None, await leer_json(request))


@router.put("/preparaciones/{pid}", summary="Editar preparación")
async def prep_editar(pid: int, request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return _guardar_prep(pid, await leer_json(request))


@router.delete("/preparaciones/{pid}", summary="Eliminar preparación")
def prep_borrar(pid: int, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    n = row("SELECT COUNT(*) n FROM receta_lineas WHERE preparacion_id = ?", pid)["n"]
    if n:
        bad(f"Esta preparación se usa en {n} receta(s).")
    with tx():
        run("DELETE FROM receta_lineas WHERE dueno_tipo='preparacion' AND dueno_id=?", pid)
        run("DELETE FROM preparaciones WHERE id=?", pid)
    return {"ok": True}


def _guardar_prep(pid: Optional[int], b: dict):
    nombre = txt(b.get("nombre"), 120) or bad("Falta el nombre")
    rend = num(b.get("rendimiento"), 1)
    if rend <= 0:
        bad("El rendimiento debe ser mayor que 0")
    unidad = txt(b.get("unidad"), 10) or "gr"
    with tx():
        if pid:
            run("UPDATE preparaciones SET nombre=?, rendimiento=?, unidad=? WHERE id=?", nombre, rend, unidad, pid)
        else:
            pid = run("INSERT INTO preparaciones(nombre, rendimiento, unidad) VALUES (?,?,?)", nombre, rend, unidad).lastrowid
        if isinstance(b.get("lineas"), list):
            db.guardar_lineas("preparacion", pid, [l for l in b["lineas"][:100] if num(l.get("preparacion_id"), -1) != pid])
    catalogo_cambio()
    return {"id": pid}


# ---------------- Categorías ----------------
@router.put("/categorias", summary="Ordenar categorías")
async def categorias_orden(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    orden = (await leer_json(request)).get("orden")
    if not isinstance(orden, list):
        bad("Lista inválida")
    with tx():
        for n, nombre in enumerate(orden[:200]):
            run("INSERT INTO categorias(nombre, orden) VALUES (?, ?) ON CONFLICT(nombre) DO UPDATE SET orden = excluded.orden", txt(nombre, 60), n)
    catalogo_cambio()
    return {"ok": True}


@router.put("/categorias/renombrar", summary="Renombrar categoría")
async def categorias_renombrar(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    b = await leer_json(request)
    de, nuevo = txt(b.get("de"), 60), txt(b.get("a"), 60)
    if not nuevo:
        bad("Nombre vacío")
    with tx():
        run("INSERT OR IGNORE INTO categorias(nombre, orden) SELECT ?, orden FROM categorias WHERE nombre = ?", nuevo, de)
        run("UPDATE productos SET categoria = ? WHERE categoria = ?", nuevo, de)
        if nuevo != de:
            run("DELETE FROM categorias WHERE nombre = ?", de)
    catalogo_cambio()
    return {"ok": True}
