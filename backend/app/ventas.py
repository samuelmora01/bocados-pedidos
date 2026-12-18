"""Ventas: lo que usan los celulares (y la pantalla de ventas de la web).

Todo lo de aquí es público (no pide PIN) y por eso NUNCA devuelve costos:
los costos y márgenes solo salen por las rutas de administración (cuentas.py).
"""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Header
from pydantic import BaseModel, Field

from . import db
from .comun import bad, eventos, json_crudo, no_encontrado, rapido, requiere_admin, txt, validar_fecha
from .db import COL, ahora_iso, fecha_local, row, rows, run, tx

router = APIRouter(prefix="/api", tags=["Ventas (celulares)"])

DIAS_MAX_ATRASO = 30  # una venta guardada sin conexión se acepta hasta 30 días después

# Solo los campos que necesita quien registra ventas: sin costos y sin datos que no se usan
# (respuestas más pequeñas = más rápidas en wifi y celulares lentos).
_COLS_VENTA = ["id", "uid", "numero", "fecha", "creado", "estado", "metodo_pago", "recibido", "notas",
               "descuento", "subtotal", "total", "motivo_cancelacion"]
_COLS_ITEM = ["producto_id", "nombre", "categoria", "cantidad", "precio_unit", "nota"]
_SQL_LISTA = f"""
SELECT COALESCE(json_group_array(json(j)), '[]') FROM (
  SELECT json_object({', '.join(f"'{c}', p.{c}" for c in _COLS_VENTA)},
    'pagado', json(CASE WHEN p.pagado THEN 'true' ELSE 'false' END),
    'items', (SELECT COALESCE(json_group_array(json_object({', '.join(f"'{c}', i.{c}" for c in _COLS_ITEM)})), '[]')
              FROM (SELECT * FROM pedido_items WHERE pedido_id = p.id ORDER BY id) i)) AS j
  FROM pedidos p WHERE {{where}} ORDER BY {{orden}})
"""
VALIDAS = "p.pagado = 1 AND p.estado != 'cancelado'"


def ventas_json(where: str, orden: str, *args) -> str:
    """Lista de ventas con sus productos, armada como JSON por SQLite (en C, sin crear objetos Python)."""
    return run(_SQL_LISTA.format(where=where, orden=orden), *args).fetchone()[0]


def venta_publica(vid: int) -> Optional[dict]:
    v = row(f"SELECT {', '.join(_COLS_VENTA)}, pagado FROM pedidos WHERE id = ?", vid)
    if not v:
        return None
    v["pagado"] = bool(v["pagado"])
    v["items"] = rows(f"SELECT {', '.join(_COLS_ITEM)} FROM pedido_items WHERE pedido_id = ? ORDER BY id", vid)
    return v


# ============================ Modelos ============================
class ItemIn(BaseModel):
    producto_id: Optional[int] = Field(None, ge=1)
    cantidad: float = Field(1, gt=0, le=999)
    # Respaldo por si el producto ya no existe cuando llega una venta hecha sin conexión:
    nombre: str = Field("", max_length=120)
    precio_unit: Optional[float] = Field(None, ge=0, le=10_000_000)
    # Opciones elegidas ("Sabores: Vainilla · Salsas: Mora") o, en adiciones, a qué producto pertenecen
    nota: str = Field("", max_length=300)


class VentaIn(BaseModel):
    items: list[ItemIn] = Field(max_length=100)
    metodo_pago: str = Field(max_length=40)
    recibido: Optional[float] = Field(None, ge=0, le=100_000_000, description="Efectivo recibido (para las vueltas)")
    descuento: float = Field(0, ge=0, le=100_000_000)
    notas: str = Field("", max_length=300, description="Nota opcional de la venta")
    uid: Optional[str] = Field(None, pattern=r"^[A-Za-z0-9_-]{8,64}$",
                               description="Identificador único que genera el celular. Si la misma venta llega dos veces "
                                           "(reintento por mala señal), se devuelve la ya registrada en vez de duplicarla.")
    creado: Optional[str] = Field(None, max_length=40,
                                  description="Hora real de la venta (ISO 8601) cuando se registró sin conexión y se envía después.")


class EditarIn(BaseModel):
    items: list[ItemIn] = Field(max_length=100)
    notas: Optional[str] = Field(None, max_length=300)


class AnularIn(BaseModel):
    motivo: str = Field("", max_length=200)


# ============================ Lógica ============================
def _momento(creado: Optional[str]) -> tuple[str, str]:
    """Devuelve (creado_iso_utc, fecha_local) respetando la hora real de ventas hechas sin conexión."""
    ahora = datetime.now(timezone.utc)
    t = ahora
    if creado:
        try:
            t = datetime.fromisoformat(creado.replace("Z", "+00:00"))
        except ValueError:
            bad("Hora de la venta inválida")
        if t.tzinfo is None:
            t = t.replace(tzinfo=timezone.utc)
        if t > ahora + timedelta(minutes=10):  # reloj del celular adelantado
            t = ahora
        if t < ahora - timedelta(days=DIAS_MAX_ATRASO):
            bad(f"La venta es de hace más de {DIAS_MAX_ATRASO} días; regístrala desde la web del administrador")
    iso = t.astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    return iso, t.astimezone(COL).date().isoformat()


def _preparar_items(items: list[ItemIn]) -> list[dict]:
    if not items:
        bad("La venta no tiene productos")
    ids = sorted({i.producto_id for i in items if i.producto_id})
    productos = {p["id"]: p for p in rows(f"SELECT id, nombre, categoria, precio FROM productos WHERE id IN ({','.join('?' * len(ids))})", *ids)} if ids else {}
    cx = db.costos()
    out = []
    for it in items:
        p = productos.get(it.producto_id) if it.producto_id else None
        if p:  # el precio lo pone el servidor, no el celular
            out.append({"producto_id": p["id"], "nombre": p["nombre"], "categoria": p["categoria"], "cantidad": it.cantidad,
                        "precio_unit": p["precio"], "costo_unit": cx.producto(p["id"]), "nota": txt(it.nota, 300)})
        elif it.nombre.strip() and it.precio_unit is not None:
            # Producto fuera de carta (o que se borró de la carta antes de que llegara una venta sin conexión)
            out.append({"producto_id": None, "nombre": txt(it.nombre, 120), "categoria": "Otros", "cantidad": it.cantidad,
                        "precio_unit": it.precio_unit, "costo_unit": 0.0, "nota": txt(it.nota, 300)})
        else:
            bad(f"El producto {it.producto_id} no existe en la carta")
    return out


def registrar_venta(b: VentaIn) -> tuple[dict, bool]:
    """Devuelve (venta, nueva). Si el uid ya existía, devuelve la venta original y nueva=False."""
    if b.uid and (prev := row("SELECT id FROM pedidos WHERE uid = ?", b.uid)):
        return venta_publica(prev["id"]), False
    metodo = txt(b.metodo_pago, 40) or bad("Elige el método de pago")
    creado, fecha = _momento(b.creado)
    items = _preparar_items(b.items)
    subtotal = sum(i["cantidad"] * i["precio_unit"] for i in items)
    costo = sum(i["cantidad"] * i["costo_unit"] for i in items)
    descuento = min(subtotal, b.descuento)
    total = subtotal - descuento
    if metodo == "Efectivo" and b.recibido is not None and b.recibido < total:
        bad("El efectivo recibido es menor que el total")
    with tx():
        if b.uid and (prev := row("SELECT id FROM pedidos WHERE uid = ?", b.uid)):  # dos reintentos simultáneos
            return venta_publica(prev["id"]), False
        numero = row("SELECT COALESCE(MAX(numero),0)+1 n FROM pedidos WHERE fecha = ?", fecha)["n"]
        vid = run("""INSERT INTO pedidos(numero, fecha, creado, actualizado, tipo, estado, pagado, metodo_pago, recibido, pagado_en,
                                         descuento, subtotal, total, costo, uid, notas)
                     VALUES (?,?,?,?,'mostrador','entregado',1,?,?,?,?,?,?,?,?,?)""",
                  numero, fecha, creado, ahora_iso(), metodo, b.recibido, creado, descuento, subtotal, total, costo, b.uid,
                  txt(b.notas, 300)).lastrowid
        for i in items:
            run("INSERT INTO pedido_items(pedido_id, producto_id, nombre, categoria, cantidad, precio_unit, costo_unit, nota) VALUES (?,?,?,?,?,?,?,?)",
                vid, i["producto_id"], i["nombre"], i["categoria"], i["cantidad"], i["precio_unit"], i["costo_unit"], i["nota"])
    return venta_publica(vid), True


def resumen_dia(f: str) -> dict:
    """Apuntes del día sin costos: cuánto se vendió de cada producto, por método de pago y por hora."""
    tot = row(f"SELECT COUNT(*) ventas, COALESCE(SUM(total),0) total, COALESCE(SUM(descuento),0) descuentos FROM pedidos p WHERE p.fecha = ? AND {VALIDAS}", f)
    unidades = row(f"SELECT COALESCE(SUM(i.cantidad),0) u FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id WHERE p.fecha = ? AND {VALIDAS}", f)["u"]
    anuladas = row("SELECT COUNT(*) ventas, COALESCE(SUM(total),0) total FROM pedidos WHERE fecha = ? AND estado = 'cancelado'", f)
    por_metodo = rows(f"""SELECT metodo_pago nombre, COUNT(*) ventas, SUM(total) total FROM pedidos p
                          WHERE p.fecha = ? AND {VALIDAS} GROUP BY metodo_pago ORDER BY total DESC""", f)
    por_producto = rows(f"""SELECT i.producto_id, i.nombre, i.categoria, SUM(i.cantidad) unidades, SUM(i.cantidad * i.precio_unit) total,
                                   MIN(i.precio_unit) precio_min, MAX(i.precio_unit) precio_max
                            FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id WHERE p.fecha = ? AND {VALIDAS}
                            GROUP BY COALESCE(i.producto_id, -1), CASE WHEN i.producto_id IS NULL THEN i.nombre END
                            ORDER BY total DESC""", f)
    por_categoria = rows(f"""SELECT i.categoria nombre, SUM(i.cantidad) unidades, SUM(i.cantidad * i.precio_unit) total
                             FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id WHERE p.fecha = ? AND {VALIDAS}
                             GROUP BY i.categoria ORDER BY total DESC""", f)
    por_hora = rows(f"""SELECT CAST(strftime('%H', p.creado, '-5 hours') AS INTEGER) hora, COUNT(*) ventas, SUM(p.total) total
                        FROM pedidos p WHERE p.fecha = ? AND {VALIDAS} GROUP BY hora ORDER BY hora""", f)
    d = date.fromisoformat(f)

    def total_de(dia: date) -> float:
        return row(f"SELECT COALESCE(SUM(total),0) t FROM pedidos p WHERE p.fecha = ? AND {VALIDAS}", dia.isoformat())["t"]

    return {
        "fecha": f, "hoy": fecha_local(),
        "total": tot["total"], "ventas": tot["ventas"], "unidades": unidades, "descuentos": tot["descuentos"],
        "ticket_promedio": tot["total"] / tot["ventas"] if tot["ventas"] else 0,
        "anuladas": anuladas,
        "por_metodo": por_metodo, "por_producto": por_producto, "por_categoria": por_categoria, "por_hora": por_hora,
        "comparacion": {"dia_anterior": total_de(d - timedelta(days=1)), "semana_anterior": total_de(d - timedelta(days=7))},
    }


# ============================ Rutas ============================
@router.get("/ventas", summary="Ventas de un día (hoy por defecto)")
def listar(fecha: Optional[str] = None):
    """Devuelve `{"fecha", "hoy", "ventas": [...]}`. Las más recientes primero. Incluye las anuladas (estado "cancelado")."""
    f = validar_fecha(fecha)
    lista = ventas_json("p.fecha = ?", "p.creado DESC, p.id DESC", f)
    return json_crudo(f'{{"fecha":"{f}","hoy":"{fecha_local()}","ventas":{lista}}}')


@router.get("/ventas/{vid}", summary="Una venta")
def ver(vid: int):
    return rapido(venta_publica(vid) or no_encontrado("Venta no encontrada"))


@router.post("/ventas", summary="Registrar una venta cobrada")
def registrar(b: VentaIn):
    """Registra la venta ya cobrada en un solo paso. Es idempotente si se envía `uid`."""
    v, nueva = registrar_venta(b)
    if nueva:
        eventos.emitir("pedidos", {"id": v["id"], "nuevo": True, "venta": v})
    return rapido(v)


@router.post("/ventas/{vid}/anular", summary="Anular una venta registrada por error")
def anular(vid: int, b: AnularIn, x_pin: Optional[str] = Header(None)):
    """Las ventas de hoy las puede anular cualquiera; las de días anteriores solo el administrador (PIN)."""
    prev = row("SELECT fecha, estado FROM pedidos WHERE id = ?", vid) or no_encontrado("Venta no encontrada")
    if prev["fecha"] != fecha_local():
        requiere_admin(x_pin)
    if prev["estado"] == "cancelado":
        bad("La venta ya estaba anulada")
    run("""UPDATE pedidos SET estado='cancelado', pagado=0, metodo_pago='', recibido=NULL, pagado_en=NULL,
           motivo_cancelacion=?, actualizado=? WHERE id=?""", txt(b.motivo, 200) or "Anulada", ahora_iso(), vid)
    v = venta_publica(vid)
    eventos.emitir("pedidos", {"id": vid, "venta": v})
    return rapido(v)


@router.put("/ventas/{vid}", summary="Editar los productos de una venta (agregar o quitar)")
def editar(vid: int, b: EditarIn, x_pin: Optional[str] = Header(None)):
    """Reemplaza los productos de la venta y recalcula el total. Hoy cualquiera; días anteriores, el administrador."""
    prev = row("SELECT fecha, estado, descuento FROM pedidos WHERE id = ?", vid) or no_encontrado("Venta no encontrada")
    if prev["fecha"] != fecha_local():
        requiere_admin(x_pin)
    if prev["estado"] == "cancelado":
        bad("La venta está anulada: no se puede editar")
    items = _preparar_items(b.items)
    subtotal = sum(i["cantidad"] * i["precio_unit"] for i in items)
    costo = sum(i["cantidad"] * i["costo_unit"] for i in items)
    descuento = min(subtotal, prev["descuento"] or 0)
    with tx():
        run("UPDATE pedidos SET subtotal=?, descuento=?, total=?, costo=?, recibido=NULL, actualizado=? WHERE id=?",
            subtotal, descuento, subtotal - descuento, costo, ahora_iso(), vid)
        if b.notas is not None:
            run("UPDATE pedidos SET notas = ? WHERE id = ?", txt(b.notas, 300), vid)
        run("DELETE FROM pedido_items WHERE pedido_id = ?", vid)
        for i in items:
            run("INSERT INTO pedido_items(pedido_id, producto_id, nombre, categoria, cantidad, precio_unit, costo_unit, nota) VALUES (?,?,?,?,?,?,?,?)",
                vid, i["producto_id"], i["nombre"], i["categoria"], i["cantidad"], i["precio_unit"], i["costo_unit"], i["nota"])
    v = venta_publica(vid)
    eventos.emitir("pedidos", {"id": vid, "venta": v})
    return rapido(v)


@router.get("/resumen", summary="Resumen del día (sin costos)")
def resumen(fecha: Optional[str] = None):
    """Total, ventas, unidades, por método de pago, por producto (unidades × precio = total), por categoría,
    por hora, anuladas y comparación con el día anterior y el mismo día de la semana pasada."""
    return rapido(resumen_dia(validar_fecha(fecha)))
