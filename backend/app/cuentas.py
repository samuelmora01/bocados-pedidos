"""Cuentas del administrador (todo con PIN): reportes con costos, Excel, gastos y caja."""
from __future__ import annotations

import csv
import io
import json
from datetime import date, timedelta
from typing import Optional

from fastapi import APIRouter, Header, Request
from fastapi.responses import Response

from .comun import FECHA_RE, bad, eventos, leer_json, num, rapido, requiere_admin, txt, validar_fecha
from .db import ahora_iso, fecha_local, get_config, row, rows, run

router = APIRouter(prefix="/api", tags=["Cuentas (administrador)"])

DIAS_MAX_EXPORTAR = 400


def rango(desde: Optional[str], hasta: Optional[str], max_dias: Optional[int] = None) -> tuple[str, str]:
    d = validar_fecha(desde)
    h = validar_fecha(hasta, d)
    if h < d:
        d, h = h, d
    if max_dias and (date.fromisoformat(h) - date.fromisoformat(d)).days >= max_dias:
        bad(f"El periodo es muy largo (máximo {max_dias} días)")
    return d, h


def _hora_local(iso: str) -> int:
    """Hora (0-23) en Colombia de un ISO UTC 'AAAA-MM-DDTHH:MM…Z' sin parsear fechas completas (rápido)."""
    try:
        return (int(iso[11:13]) - 5) % 24
    except (ValueError, IndexError):
        return 0


def reporte(desde: str, hasta: str) -> dict:
    cfg = get_config()
    imp = num(cfg["impoconsumo"], 0.08) if cfg["cobra_impoconsumo"] == "1" else 0
    pedidos = rows("SELECT * FROM pedidos WHERE fecha BETWEEN ? AND ?", desde, hasta)
    cobrados = [p for p in pedidos if p["pagado"] and p["estado"] != "cancelado"]
    pendientes = [p for p in pedidos if not p["pagado"] and p["estado"] != "cancelado"]
    cancelados = [p for p in pedidos if p["estado"] == "cancelado"]
    s = lambda lst, f: sum(f(x) for x in lst)
    ventas_prod = s(cobrados, lambda p: p["subtotal"] - p["descuento"])
    ingresos = s(cobrados, lambda p: p["total"])
    costo = s(cobrados, lambda p: p["costo"])
    impuesto = ventas_prod - ventas_prod / (1 + imp)
    netas = ventas_prod - impuesto
    gastos = rows("SELECT * FROM gastos WHERE fecha BETWEEN ? AND ? ORDER BY fecha DESC, id DESC", desde, hasta)
    total_gastos = s(gastos, lambda g: g["valor"])

    def agrupar(lst, key, val):
        m: dict[str, float] = {}
        for x in lst:
            k = key(x) or "—"
            m[k] = m.get(k, 0) + val(x)
        return sorted(({"nombre": k, "valor": v} for k, v in m.items()), key=lambda r: -r["valor"])

    ids = [p["id"] for p in cobrados]
    items = rows(f"SELECT * FROM pedido_items WHERE pedido_id IN ({','.join('?' * len(ids))})", *ids) if ids else []
    por_prod: dict[str, dict] = {}
    for i in items:
        k = f"p{i['producto_id']}" if i["producto_id"] else f"l{i['nombre']}"
        r = por_prod.setdefault(k, {"producto_id": i["producto_id"], "nombre": i["nombre"], "categoria": i["categoria"],
                                    "unidades": 0, "ventas": 0, "costo": 0, "sin_costo": False})
        r["unidades"] += i["cantidad"]
        r["ventas"] += i["cantidad"] * i["precio_unit"]
        r["costo"] += i["cantidad"] * i["costo_unit"]
        r["sin_costo"] = r["sin_costo"] or not i["costo_unit"]
    productos = sorted(({**r, "margen": r["ventas"] / (1 + imp) - r["costo"]} for r in por_prod.values()), key=lambda r: -r["ventas"])
    # Ingeniería de menú (Kasavana & Smith)
    n_activos = row("SELECT COUNT(*) n FROM productos WHERE activo = 1")["n"] or 1
    total_unid = s(productos, lambda p: p["unidades"])
    margen_prom = s(productos, lambda p: p["margen"]) / total_unid if total_unid else 0
    umbral = (total_unid / n_activos) * 0.7 if total_unid else 0
    for p in productos:
        popular = p["unidades"] >= umbral
        rentable = p["unidades"] and p["margen"] / p["unidades"] >= margen_prom
        p["clase"] = "Estrella" if popular and rentable else "Caballo de batalla" if popular else "Rompecabezas" if rentable else "Perro"
    # Ventas de productos sin receta: su costo es 0, así que bajan artificialmente el food cost
    ventas_sin_costo = s([i for i in items if not i["costo_unit"]], lambda i: i["cantidad"] * i["precio_unit"])

    por_dia: dict[str, dict] = {}
    for p in cobrados:
        d = por_dia.setdefault(p["fecha"], {"fecha": p["fecha"], "ventas": 0, "pedidos": 0, "costo": 0})
        d["ventas"] += p["total"]; d["pedidos"] += 1; d["costo"] += p["costo"]
    for g in gastos:
        d = por_dia.setdefault(g["fecha"], {"fecha": g["fecha"], "ventas": 0, "pedidos": 0, "costo": 0})
        d["gastos"] = d.get("gastos", 0) + g["valor"]

    por_hora: dict[int, dict] = {}
    for p in cobrados:
        h = por_hora.setdefault(_hora_local(p["creado"]), {"ventas": 0, "total": 0})
        h["ventas"] += 1; h["total"] += p["total"]

    # Mismo número de días justo antes, para comparar
    n_dias = (date.fromisoformat(hasta) - date.fromisoformat(desde)).days + 1
    ant_h = date.fromisoformat(desde) - timedelta(days=1)
    ant_d = ant_h - timedelta(days=n_dias - 1)
    ant = row("""SELECT COUNT(*) pedidos, COALESCE(SUM(total),0) ingresos, COALESCE(SUM(costo),0) costo FROM pedidos
                 WHERE fecha BETWEEN ? AND ? AND pagado = 1 AND estado != 'cancelado'""", ant_d.isoformat(), ant_h.isoformat())

    caja = None
    if desde == hasta:
        c = row("SELECT * FROM cajas WHERE fecha = ?", desde) or {"fecha": desde, "base": 0, "contado": None}
        ef_v = s([p for p in cobrados if p["metodo_pago"] == "Efectivo"], lambda p: p["total"])
        ef_g = s([g for g in gastos if g["metodo_pago"] == "Efectivo"], lambda g: g["valor"])
        esperado = (c.get("base") or 0) + ef_v - ef_g
        caja = {**c, "efectivo_ventas": ef_v, "efectivo_gastos": ef_g, "esperado": esperado,
                "diferencia": c["contado"] - esperado if c.get("contado") is not None else None}

    tipos = {"mostrador": "Mostrador", "mesa": "Mesa", "llevar": "Para llevar", "domicilio": "Domicilio"}
    return {
        "desde": desde, "hasta": hasta,
        "resumen": {
            "pedidos": len(cobrados), "ingresos": ingresos, "ventas_productos": ventas_prod,
            "domicilios": s(cobrados, lambda p: p["domicilio"]), "descuentos": s(cobrados, lambda p: p["descuento"]),
            "impuesto": impuesto, "ventas_netas": netas, "costo": costo, "utilidad_bruta": netas - costo,
            "food_cost": costo / netas if netas else 0, "ticket_promedio": ingresos / len(cobrados) if cobrados else 0,
            "unidades": total_unid, "gastos": total_gastos, "flujo_caja": ingresos - total_gastos,
            "pendientes": len(pendientes), "pendientes_valor": s(pendientes, lambda p: p["total"]),
            "cancelados": len(cancelados), "cancelados_valor": s(cancelados, lambda p: p["total"]),
            "ventas_sin_costo": ventas_sin_costo,
        },
        "anterior": {"desde": ant_d.isoformat(), "hasta": ant_h.isoformat(), **ant},
        "por_metodo": agrupar(cobrados, lambda p: p["metodo_pago"], lambda p: p["total"]),
        "por_tipo": agrupar(cobrados, lambda p: tipos.get(p["tipo"]), lambda p: p["total"]),
        "por_categoria": agrupar(items, lambda i: i["categoria"], lambda i: i["cantidad"] * i["precio_unit"]),
        "por_hora": [{"hora": h, **v} for h, v in sorted(por_hora.items())],
        "gastos_por_categoria": agrupar(gastos, lambda g: g["categoria"], lambda g: g["valor"]),
        "gastos_por_metodo": agrupar(gastos, lambda g: g["metodo_pago"], lambda g: g["valor"]),
        "por_dia": sorted(por_dia.values(), key=lambda d: d["fecha"]),
        "productos": productos, "margen_promedio": margen_prom, "gastos": gastos, "caja": caja,
    }


@router.get("/reportes", summary="Reporte con costos, márgenes, caja y comparación")
def reportes(desde: Optional[str] = None, hasta: Optional[str] = None, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    return rapido(reporte(*rango(desde, hasta, DIAS_MAX_EXPORTAR)))


@router.get("/exportar/ventas.xlsx", summary="Descargar ventas en Excel")
def exportar_excel(desde: Optional[str] = None, hasta: Optional[str] = None, x_pin: Optional[str] = Header(None)):
    """Hojas: Resumen por día, Ventas, Detalle (con costos), Por producto, Por categoría y Gastos."""
    requiere_admin(x_pin)
    from .excel import generar_xlsx  # se carga solo al exportar: no ocupa memoria en el día a día
    d, h = rango(desde, hasta, DIAS_MAX_EXPORTAR)
    nombre = f"ventas_{d}" + ("" if d == h else f"_al_{h}") + ".xlsx"
    return Response(generar_xlsx(d, h, get_config()["negocio"]),
                    media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    headers={"Content-Disposition": f'attachment; filename="{nombre}"'})


@router.get("/exportar/ventas.csv", summary="Descargar ventas en CSV (para otros programas contables)")
def exportar_csv(desde: Optional[str] = None, hasta: Optional[str] = None, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    d, h = rango(desde, hasta, DIAS_MAX_EXPORTAR)
    cols = ["fecha", "numero", "creado", "metodo_pago", "estado", "nombre", "categoria", "cantidad", "precio_unit", "costo_unit"]
    data = rows("""SELECT p.fecha, p.numero, p.creado, p.metodo_pago, p.estado, i.nombre, i.categoria, i.cantidad, i.precio_unit, i.costo_unit
                   FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id WHERE p.fecha BETWEEN ? AND ? ORDER BY p.fecha, p.numero""", d, h)
    buf = io.StringIO()
    w = csv.writer(buf, delimiter=";")
    w.writerow(cols)
    for r in data:
        w.writerow([r[c] for c in cols])
    return Response("﻿" + buf.getvalue(), media_type="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="ventas_{d}_{h}.csv"'})


@router.get("/respaldo", summary="Exportar todos los datos en JSON")
def respaldo_json(x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    out = {"generado": ahora_iso()}
    for t in ("config", "insumos", "preparaciones", "categorias", "productos", "receta_lineas", "pedidos", "pedido_items", "gastos", "cajas"):
        out[t] = rows(f"SELECT * FROM {t}")
    out["config"] = [c for c in out["config"] if c["clave"] != "pin_admin"]  # el PIN no sale en archivos
    return Response(json.dumps(out, ensure_ascii=False), media_type="application/json",
                    headers={"Content-Disposition": f'attachment; filename="bocados_respaldo_{fecha_local()}.json"'})


@router.post("/gastos", summary="Registrar un gasto")
async def gasto_crear(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    b = await leer_json(request)
    concepto = txt(b.get("concepto"), 200) or bad("Falta el concepto")
    valor = num(b.get("valor"))
    if not 0 < valor <= 100_000_000:
        bad("El valor debe ser mayor que 0")
    fecha = b.get("fecha") if FECHA_RE.match(str(b.get("fecha") or "")) else fecha_local()
    gid = run("INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas) VALUES (?,?,?,?,?,?,?)",
              fecha, ahora_iso(), concepto, txt(b.get("categoria"), 60) or "Otros", valor,
              txt(b.get("metodo_pago"), 40) or "Efectivo", txt(b.get("notas"), 500)).lastrowid
    eventos.emitir("cuentas")
    return {"id": gid}


@router.delete("/gastos/{gid}", summary="Eliminar un gasto")
def gasto_borrar(gid: int, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    run("DELETE FROM gastos WHERE id = ?", gid)
    eventos.emitir("cuentas")
    return {"ok": True}


@router.put("/caja/{fecha}", summary="Base y cierre de caja de un día")
async def caja_guardar(fecha: str, request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    fecha = validar_fecha(fecha)
    b = await leer_json(request)
    prev = row("SELECT * FROM cajas WHERE fecha = ?", fecha) or {}
    base = max(0, num(b["base"])) if b.get("base") is not None else prev.get("base", 0)
    if "contado" in b:
        contado = None if b["contado"] is None else num(b["contado"])
    else:
        contado = prev.get("contado")
    notas = txt(b.get("notas", prev.get("notas", "")), 500)
    run("""INSERT INTO cajas(fecha, base, abierta_en, contado, cerrada_en, notas) VALUES (?,?,?,?,?,?)
           ON CONFLICT(fecha) DO UPDATE SET base=excluded.base, contado=excluded.contado, cerrada_en=excluded.cerrada_en, notas=excluded.notas""",
        fecha, base, prev.get("abierta_en") or ahora_iso(), contado, ahora_iso() if contado is not None else None, notas)
    eventos.emitir("cuentas")
    return {"ok": True}
