"""Exportación de ventas a Excel (.xlsx) para el administrador.

Hojas:
  1. Resumen por día   – # ventas, ventas, costo, utilidad, food cost, gastos y flujo de caja
  2. Ventas            – una fila por venta (lo que antes se anotaba a mano)
  3. Detalle           – una fila por producto vendido, con costo y margen
  4. Por producto      – unidades, ventas, costo y margen por producto
  5. Por categoría     – lo mismo agrupado por categoría de la carta
  6. Gastos            – gastos registrados en el periodo

Los valores son números reales con formato de pesos y los totales son fórmulas
(SUBTOTAL, que respeta los filtros), para que el administrador siga trabajando el archivo.
"""
from __future__ import annotations

import io
from datetime import date, datetime, timedelta, timezone

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

from .db import rows

TURQUESA = "00A49C"
TURQUESA_CLARO = "D9F1EE"
PESOS = '"$" #,##0'
PCT = "0%"
FECHA = "DD/MM/YYYY"
COL = timezone(timedelta(hours=-5))

Columna = tuple[str, int, str | None]  # (encabezado, ancho, formato numérico)


def _hora_local(iso: str) -> str:
    try:
        return datetime.fromisoformat(iso.replace("Z", "+00:00")).astimezone(COL).strftime("%H:%M")
    except ValueError:
        return ""


def _d(f: str) -> date:
    return datetime.strptime(f, "%Y-%m-%d").date()


def _cant(v: float) -> str:
    return str(int(v)) if v == int(v) else str(v).replace(".", ",")


def _hoja(wb: Workbook, nombre: str, columnas: list[Columna], filas: list[list], *, totales: dict[int, str],
          titulo: list[str] | None = None, primera: bool = False):
    """Hoja con encabezado de marca, formatos, filtro, paneles fijos y fila de totales.

    En las filas, cualquier texto con "{r}" se reemplaza por el número de fila real
    (así las fórmulas por fila no dependen de dónde empiece la tabla).
    totales: {columna (1..n): "SUM" | fórmula con {r} y {a}..{b} | texto}
    """
    ws = wb.active if primera else wb.create_sheet()
    ws.title = nombre
    off = 0
    if titulo:
        ws.cell(row=1, column=1, value=titulo[0]).font = Font(bold=True, size=14, color=TURQUESA)
        for k, linea in enumerate(titulo[1:], start=2):
            ws.cell(row=k, column=1, value=linea).font = Font(italic=True, color="5F6B6A")
        off = len(titulo) + 1  # deja una fila en blanco
    h = off + 1  # fila del encabezado
    for c, (texto, ancho, _) in enumerate(columnas, 1):
        celda = ws.cell(row=h, column=c, value=texto)
        celda.font = Font(bold=True, color="FFFFFF")
        celda.fill = PatternFill("solid", fgColor=TURQUESA)
        celda.alignment = Alignment(vertical="center", wrap_text=True)
        ws.column_dimensions[get_column_letter(c)].width = ancho
    ws.row_dimensions[h].height = 30
    a, b = h + 1, h + len(filas)  # primera y última fila de datos
    for k, fila in enumerate(filas):
        r = a + k
        for c, v in enumerate(fila, 1):
            celda = ws.cell(row=r, column=c, value=v.replace("{r}", str(r)) if isinstance(v, str) else v)
            fmt = columnas[c - 1][2]
            if fmt:
                celda.number_format = fmt
    ws.freeze_panes = ws.cell(row=a, column=1)
    if filas:
        ws.auto_filter.ref = f"A{h}:{get_column_letter(len(columnas))}{b}"
        t = b + 1
        for c in range(1, len(columnas) + 1):
            celda = ws.cell(row=t, column=c)
            celda.fill = PatternFill("solid", fgColor=TURQUESA_CLARO)
            celda.border = Border(top=Side(style="thin", color=TURQUESA))
            celda.font = Font(bold=True)
            accion = totales.get(c)
            if accion == "SUM":
                l = get_column_letter(c)
                celda.value = f"=SUBTOTAL(109,{l}{a}:{l}{b})"
            elif accion:
                celda.value = accion.replace("{r}", str(t))
            if accion and accion != "TOTAL":
                celda.number_format = columnas[c - 1][2] or "General"
    return ws


def generar_xlsx(desde: str, hasta: str, negocio: str = "Bocados") -> bytes:
    pedidos = rows("SELECT * FROM pedidos WHERE fecha BETWEEN ? AND ? ORDER BY fecha, numero", desde, hasta)
    ids = [p["id"] for p in pedidos]
    items_por: dict[int, list[dict]] = {}
    if ids:
        for i in rows(f"SELECT * FROM pedido_items WHERE pedido_id IN ({','.join('?' * len(ids))}) ORDER BY id", *ids):
            items_por.setdefault(i["pedido_id"], []).append(i)
    validas = [p for p in pedidos if p["pagado"] and p["estado"] != "cancelado"]
    metodos: list[str] = []  # ya no se distingue efectivo / transferencia
    gastos = rows("SELECT * FROM gastos WHERE fecha BETWEEN ? AND ? ORDER BY fecha, id", desde, hasta)
    wb = Workbook()

    # ---------- 1. Resumen por día ----------
    dias: dict[str, dict] = {}
    for p in validas:
        d = dias.setdefault(p["fecha"], {"v": 0.0, "c": 0.0, "n": 0})
        d["v"] += p["total"]; d["c"] += p["costo"]; d["n"] += 1
        d[p["metodo_pago"]] = d.get(p["metodo_pago"], 0) + p["total"]
    gastos_dia: dict[str, float] = {}
    for g in gastos:
        gastos_dia[g["fecha"]] = gastos_dia.get(g["fecha"], 0) + g["valor"]
    filas = []
    for f in sorted(set(dias) | set(gastos_dia)):
        d = dias.get(f, {"v": 0, "c": 0, "n": 0})
        filas.append([_d(f), d["n"], d["v"], d["c"], "=C{r}-D{r}", "=IF(C{r}=0,0,D{r}/C{r})",
                      gastos_dia.get(f, 0), "=C{r}-G{r}", *[d.get(m, 0) for m in metodos]])
    rango = f"{desde[8:]}/{desde[5:7]}/{desde[:4]}" + ("" if desde == hasta else f" al {hasta[8:]}/{hasta[5:7]}/{hasta[:4]}")
    _hoja(wb, "Resumen por día",
          [("Fecha", 12, FECHA), ("# Ventas", 10, "0"), ("Ventas", 14, PESOS), ("Costo recetas", 15, PESOS),
           ("Utilidad bruta", 15, PESOS), ("Food cost", 11, PCT), ("Gastos", 13, PESOS), ("Flujo de caja", 15, PESOS),
           *[(m, 14, PESOS) for m in metodos]],
          filas,
          totales={1: "TOTAL", 2: "SUM", 3: "SUM", 4: "SUM", 5: "SUM", 6: "=IF(C{r}=0,0,D{r}/C{r})", 7: "SUM", 8: "SUM",
                   **{9 + k: "SUM" for k in range(len(metodos))}},
          titulo=[f"{negocio} – Ventas {rango}",
                  f"Generado el {datetime.now(COL).strftime('%d/%m/%Y %H:%M')}. Solo cuenta ventas cobradas (sin anuladas)."],
          primera=True)

    # ---------- 2. Ventas ----------
    filas = []
    for p in pedidos:
        its = items_por.get(p["id"], [])
        anulada = p["estado"] == "cancelado"
        filas.append([_d(p["fecha"]), p["numero"], _hora_local(p["creado"]),
                      ", ".join(f"{_cant(i['cantidad'])} {i['nombre']}" for i in its),
                      sum(i["cantidad"] for i in its), p["subtotal"], p["descuento"], 0 if anulada else p["total"],
                      0 if anulada else p["costo"],
                      "Anulada" if anulada else ("Cobrada" if p["pagado"] else "Sin cobrar"), p["motivo_cancelacion"] or ""])
    _hoja(wb, "Ventas",
          [("Fecha", 12, FECHA), ("# Venta", 9, "0"), ("Hora", 8, None), ("Productos", 50, None), ("Unidades", 10, "0"),
           ("Subtotal", 13, PESOS), ("Descuento", 12, PESOS), ("Total cobrado", 14, PESOS),
           ("Costo", 13, PESOS), ("Estado", 11, None), ("Motivo anulación", 22, None)],
          filas, totales={1: "TOTAL", 5: "SUM", 6: "SUM", 7: "SUM", 8: "SUM", 9: "SUM"})

    # ---------- 3. Detalle ----------
    filas = []
    for p in validas:
        for i in items_por.get(p["id"], []):
            filas.append([_d(p["fecha"]), p["numero"], _hora_local(p["creado"]), i["nombre"], i["categoria"], i["cantidad"],
                          i["precio_unit"], "=F{r}*G{r}", i["costo_unit"], "=F{r}*I{r}", "=H{r}-J{r}"])
    _hoja(wb, "Detalle",
          [("Fecha", 12, FECHA), ("# Venta", 9, "0"), ("Hora", 8, None), ("Producto", 26, None), ("Categoría", 18, None),
           ("Cantidad", 10, "0"), ("Precio unit.", 13, PESOS), ("Venta", 13, PESOS), ("Costo unit.", 13, PESOS),
           ("Costo", 13, PESOS), ("Margen", 13, PESOS)],
          filas, totales={1: "TOTAL", 6: "SUM", 8: "SUM", 10: "SUM", 11: "SUM"})

    # ---------- 4. Por producto ----------
    agg: dict[str, dict] = {}
    for p in validas:
        for i in items_por.get(p["id"], []):
            x = agg.setdefault(i["nombre"], {"cat": i["categoria"], "u": 0.0, "v": 0.0, "c": 0.0})
            x["u"] += i["cantidad"]; x["v"] += i["cantidad"] * i["precio_unit"]; x["c"] += i["cantidad"] * i["costo_unit"]
    filas = [[n, x["cat"], x["u"], x["v"], x["c"], "=D{r}-E{r}", "=IF(D{r}=0,0,E{r}/D{r})", "=IF(C{r}=0,0,F{r}/C{r})"]
             for n, x in sorted(agg.items(), key=lambda kv: -kv[1]["v"])]
    _hoja(wb, "Por producto",
          [("Producto", 26, None), ("Categoría", 18, None), ("Unidades", 10, "0"), ("Ventas", 14, PESOS), ("Costo", 14, PESOS),
           ("Margen", 14, PESOS), ("Food cost", 11, PCT), ("Margen por unidad", 14, PESOS)],
          filas, totales={1: "TOTAL", 3: "SUM", 4: "SUM", 5: "SUM", 6: "SUM", 7: "=IF(D{r}=0,0,E{r}/D{r})"})

    # ---------- 5. Por categoría ----------
    cats: dict[str, dict] = {}
    for p in validas:
        for i in items_por.get(p["id"], []):
            x = cats.setdefault(i["categoria"] or "Otros", {"u": 0.0, "v": 0.0, "c": 0.0})
            x["u"] += i["cantidad"]; x["v"] += i["cantidad"] * i["precio_unit"]; x["c"] += i["cantidad"] * i["costo_unit"]
    filas = [[n, x["u"], x["v"], x["c"], "=C{r}-D{r}", "=IF(C{r}=0,0,D{r}/C{r})"]
             for n, x in sorted(cats.items(), key=lambda kv: -kv[1]["v"])]
    _hoja(wb, "Por categoría",
          [("Categoría", 22, None), ("Unidades", 10, "0"), ("Ventas", 14, PESOS), ("Costo", 14, PESOS),
           ("Margen", 14, PESOS), ("Food cost", 11, PCT)],
          filas, totales={1: "TOTAL", 2: "SUM", 3: "SUM", 4: "SUM", 5: "SUM", 6: "=IF(C{r}=0,0,D{r}/C{r})"})

    # ---------- 6. Gastos ----------
    filas = [[_d(g["fecha"]), g["concepto"], g["categoria"], g["valor"], g["notas"] or ""] for g in gastos]
    _hoja(wb, "Gastos",
          [("Fecha", 12, FECHA), ("Concepto", 30, None), ("Categoría", 16, None), ("Valor", 14, PESOS),
           ("Notas", 30, None)],
          filas, totales={1: "TOTAL", 4: "SUM"})

    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()
