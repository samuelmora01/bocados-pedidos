"""Excel "Cuadre caja AAAA" con el mismo formato que usa el negocio: dos hojas por mes.

  MES                    (p. ej. NOVIEMBRE): un día por columna; ingresos, costos por proveedor, gastos,
                         base, subtotal, conteo de caja, diferencia y ahorro. Columna B = total del mes.
  MES VENTA PRODUCTOS    un producto por fila; por cada día "cantidad vendida" y "total venta".

Se usan fórmulas como en el original (=SUM, =E4*D4, saldo anterior encadenado), corrigiendo sus errores:
todas las filas entran en el total del día y todas tienen su cantidad del mes.
"""
from __future__ import annotations

import calendar
import io
from datetime import date

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter as L

from .cierre import INGRESOS, conceptos
from .db import get_config, rows

MESES = ["ENERO", "FEBRERO", "MARZO", "ABRIL", "MAYO", "JUNIO", "JULIO", "AGOSTO", "SEPTIEMBRE", "OCTUBRE", "NOVIEMBRE", "DICIEMBRE"]
DIAS = ["LUNES", "MARTES", "MIÉRCOLES", "JUEVES", "VIERNES", "SÁBADO", "DOMINGO"]
PESOS = '"$" #,##0'
TURQUESA, CLARO, NARANJA = "00A49C", "D9F1EE", "FDE9DC"
BOLD = Font(bold=True)
BLANCO = Font(bold=True, color="FFFFFF")
FONDO = PatternFill("solid", fgColor=TURQUESA)
SUAVE = PatternFill("solid", fgColor=CLARO)
TOTAL = PatternFill("solid", fgColor=NARANJA)
LINEA = Border(top=Side(style="thin", color=TURQUESA))


def _datos_anio(anio: int) -> dict:
    desde, hasta = f"{anio}-01-01", f"{anio}-12-31"
    cierres = {c["fecha"]: c for c in rows("SELECT * FROM cierres WHERE fecha BETWEEN ? AND ?", desde, hasta)}
    ventas = {r["fecha"]: r["total"] for r in rows(
        """SELECT fecha, SUM(total) total FROM pedidos WHERE fecha BETWEEN ? AND ? AND pagado = 1 AND estado != 'cancelado'
           GROUP BY fecha""", desde, hasta)}
    egresos: dict[tuple[str, str, str], float] = {}
    for g in rows("SELECT fecha, categoria, concepto, SUM(valor) v FROM gastos WHERE fecha BETWEEN ? AND ? AND categoria IN ('Costos','Gastos') GROUP BY 1,2,3", desde, hasta):
        egresos[(g["fecha"], g["categoria"], g["concepto"])] = g["v"]
    items = rows("""SELECT p.fecha, i.producto_id, i.nombre, i.categoria, SUM(i.cantidad) q, SUM(i.cantidad * i.precio_unit) t,
                           MIN(i.precio_unit) pmin, MAX(i.precio_unit) pmax
                    FROM pedido_items i JOIN pedidos p ON p.id = i.pedido_id
                    WHERE p.fecha BETWEEN ? AND ? AND p.pagado = 1 AND p.estado != 'cancelado'
                    GROUP BY p.fecha, COALESCE(i.producto_id, -1), CASE WHEN i.producto_id IS NULL THEN i.nombre END""", desde, hasta)
    return {"cierres": cierres, "ventas": ventas, "egresos": egresos, "items": items}


def _hoja_caja(wb: Workbook, anio: int, mes: int, d: dict, base_defecto: float) -> None:
    ws = wb.create_sheet(MESES[mes - 1])
    n = calendar.monthrange(anio, mes)[1]
    c0 = 3  # columna C = día 1
    ultima = L(c0 + n - 1)
    ws.column_dimensions["A"].width = 34
    ws.column_dimensions["B"].width = 16
    for k in range(n):
        ws.column_dimensions[L(c0 + k)].width = 12
    # Encabezados: día de la semana y fecha
    ws.cell(2, 1, "DIA").font = BOLD
    ws.cell(2, 2, "Resumen del Mes").font = BOLD
    for k in range(n):
        f = date(anio, mes, k + 1)
        ws.cell(1, c0 + k, DIAS[f.weekday()]).font = BOLD
        c = ws.cell(2, c0 + k, f)
        c.number_format = "DD/MM/YYYY"
        c.font = BLANCO
        c.fill = FONDO
    filas: dict[str, int] = {}
    r = 3

    def fila(etiqueta: str, clave: str | None = None, valores=None, total_mes=True, estilo=None, formula=None):
        nonlocal r
        ws.cell(r, 1, etiqueta)
        if clave:
            filas[clave] = r
        for k in range(n):
            col = L(c0 + k)
            v = formula(col, k) if formula else (valores(k) if valores else None)
            if v not in (None, 0, 0.0) or formula:
                ws.cell(r, c0 + k, v).number_format = PESOS
        if total_mes:
            ws.cell(r, 2, f"=SUM(C{r}:{ultima}{r})").number_format = PESOS
        if estilo == "total":
            for c in range(1, c0 + n):
                ws.cell(r, c).font = BOLD
                ws.cell(r, c).fill = TOTAL
                ws.cell(r, c).border = LINEA
        elif estilo == "titulo":
            ws.cell(r, 1).font = BLANCO
            ws.cell(r, 1).fill = FONDO
        r += 1

    def dia(k: int) -> str:
        return date(anio, mes, k + 1).isoformat()

    def campo(nombre: str):
        def v(k):
            c = d["cierres"].get(dia(k))
            return c[nombre] if c else None
        return v

    fila("BASE DIARIA", "base", valores=lambda k: (d["cierres"].get(dia(k)) or {}).get("base", base_defecto), total_mes=False)
    fila("INGRESOS", estilo="titulo", total_mes=False)
    primer_saldo = (d["cierres"].get(dia(0)) or {}).get("saldo_anterior")
    fila("Saldo Anterior", "saldo",
         formula=lambda col, k: (primer_saldo or None) if k == 0 else f"=+{L(c0 + k - 1)}{{contados}}-{L(c0 + k - 1)}{{ahorro}}")
    fila("Venta del Dia", "venta", valores=lambda k: (d["cierres"][dia(k)]["venta_dia"] if dia(k) in d["cierres"] and d["cierres"][dia(k)]["confirmado"]
                                                       else d["ventas"].get(dia(k))))
    for clave, etiqueta in INGRESOS:
        fila(etiqueta, clave, valores=campo(clave))
    fila("TOTAL INGRESOS ", "ingresos", formula=lambda col, k: f"=SUM({col}{filas['base']}:{col}{r - 1})", estilo="total", total_mes=False)
    for grupo, titulo, total in (("Costos", "EGRESOS COSTOS", "TOTAL COSTOS"), ("Gastos", "GASTOS", "TOTAL GASTOS")):
        fila(titulo, estilo="titulo", total_mes=False)
        inicio = r
        for concepto in conceptos(grupo):
            fila(concepto, valores=lambda k, c=concepto, g=grupo: d["egresos"].get((dia(k), g, c)))
        fin = r - 1
        fila(total, grupo, formula=lambda col, k, a=inicio, b=fin: f"=SUM({col}{a}:{col}{b})", estilo="total")
    fila("BASE DIARIA", "base2", formula=lambda col, k: f"=+{col}{filas['base']}", total_mes=False)
    fila("SUBTOTAL", "subtotal", formula=lambda col, k: f"={col}{filas['ingresos']}-{col}{filas['Costos']}-{col}{filas['Gastos']}-{col}{filas['base2']}", estilo="total")
    fila("Dinero a Consignar", "consignar", valores=campo("consignar"))
    fila("Contado Billetes", "billetes", valores=campo("billetes"))
    fila("Contado Monedas", "monedas", valores=campo("monedas"))
    fila("TOTAL CONTADOS", "contados", formula=lambda col, k: f"=SUM({col}{filas['consignar']}:{col}{filas['monedas']})", estilo="total")
    fila("DIFERENCIA", "diferencia", formula=lambda col, k: f"={col}{filas['contados']}-{col}{filas['subtotal']}", estilo="total")
    fila("AHORRO", "ahorro", valores=campo("ahorro"))
    # El saldo anterior apunta a filas que se conocieron al final: se completa ahora
    for k in range(1, n):
        c = ws.cell(filas["saldo"], c0 + k)
        c.value = c.value.replace("{contados}", str(filas["contados"])).replace("{ahorro}", str(filas["ahorro"]))
    ws.freeze_panes = "C3"


def _hoja_productos(wb: Workbook, anio: int, mes: int, d: dict, catalogo: list[dict], orden_cat: dict[str, int]) -> None:
    ws = wb.create_sheet(f"{MESES[mes - 1]} VENTA PRODUCTOS")
    n = calendar.monthrange(anio, mes)[1]
    pref = f"{anio}-{mes:02d}-"
    vendidos: dict[str, dict] = {}
    for it in d["items"]:
        if not it["fecha"].startswith(pref):
            continue
        k = f"p{it['producto_id']}" if it["producto_id"] else f"n{it['nombre']}"
        x = vendidos.setdefault(k, {"nombre": it["nombre"], "categoria": it["categoria"], "dias": {}})
        x["dias"][int(it["fecha"][-2:])] = it
    lineas = [{"k": f"p{p['id']}", "nombre": p["nombre"], "categoria": p["categoria"], "precio": p["precio"]} for p in catalogo]
    conocidas = {x["k"] for x in lineas}
    for k, x in vendidos.items():  # vendido pero ya no está en la carta (o importado con otro nombre)
        if k not in conocidas:
            precio = max(it["pmax"] for it in x["dias"].values())
            lineas.append({"k": k, "nombre": x["nombre"], "categoria": x["categoria"] or "Otros", "precio": precio})
    lineas.sort(key=lambda x: (orden_cat.get(x["categoria"], 999), x["categoria"], x["nombre"]))

    ws.column_dimensions["A"].width = 18
    ws.column_dimensions["B"].width = 26
    ws.column_dimensions["C"].width = 11
    ws.column_dimensions["D"].width = 12
    enc = ["CATEGORÍA", "PRODUCTO", "CANTIDAD MES", "PRECIO DE VENTA"]
    for i, t in enumerate(enc, 1):
        ws.cell(3, i, t)
    ws.cell(2, 4, "FECHA")
    cq = lambda dia: 5 + 2 * (dia - 1)  # columna de cantidad del día
    for dia in range(1, n + 1):
        c = cq(dia)
        ws.cell(1, c, MESES[mes - 1])
        ws.merge_cells(start_row=1, start_column=c, end_row=1, end_column=c + 1)
        ws.cell(2, c, dia)
        ws.merge_cells(start_row=2, start_column=c, end_row=2, end_column=c + 1)
        ws.cell(3, c, "CANTIDAD VENDIDA")
        ws.cell(3, c + 1, "TOTAL VENTA")
        ws.column_dimensions[L(c)].width = 9
        ws.column_dimensions[L(c + 1)].width = 11
    ct = cq(n) + 2  # columna total del mes
    ws.cell(3, ct, "TOTAL VENTA MES")
    ws.column_dimensions[L(ct)].width = 14
    for r in (1, 2, 3):
        for c in range(1, ct + 1):
            cel = ws.cell(r, c)
            cel.font = BLANCO if r == 3 else BOLD
            if r == 3:
                cel.fill = FONDO
                cel.alignment = Alignment(wrap_text=True, vertical="center", horizontal="center")
    ws.row_dimensions[3].height = 32

    r = 4
    grupo_ant = None
    for x in lineas:
        if x["categoria"] != grupo_ant:
            ws.cell(r, 1, x["categoria"]).font = BOLD
            grupo_ant = x["categoria"]
        ws.cell(r, 2, x["nombre"])
        ws.cell(r, 4, x["precio"]).number_format = PESOS
        dias = vendidos.get(x["k"], {}).get("dias", {})
        for dia in range(1, n + 1):
            c = cq(dia)
            it = dias.get(dia)
            if it and it["q"]:
                ws.cell(r, c, it["q"])
                # Fórmula como en el original si se vendió al precio de la lista; si no, el valor real
                misma = it["pmin"] == it["pmax"] == x["precio"]
                ws.cell(r, c + 1, f"=+{L(c)}{r}*D{r}" if misma else it["t"]).number_format = PESOS
        ws.cell(r, 3, "=" + "+".join(f"{L(cq(dia))}{r}" for dia in range(1, n + 1)))
        ws.cell(r, ct, "=" + "+".join(f"N({L(cq(dia) + 1)}{r})" for dia in range(1, n + 1))).number_format = PESOS
        r += 1
    ws.cell(r, 1, "TOTAL")
    for dia in range(1, n + 1):
        c = cq(dia) + 1
        ws.cell(r, c, f"=SUM({L(c)}4:{L(c)}{r - 1})").number_format = PESOS
    ws.cell(r, 3, f"=SUM(C4:C{r - 1})")
    ws.cell(r, ct, f"=SUM({L(ct)}4:{L(ct)}{r - 1})").number_format = PESOS
    for c in range(1, ct + 1):
        ws.cell(r, c).font = BOLD
        ws.cell(r, c).fill = TOTAL
    ws.freeze_panes = "E4"


def generar_cuadre(anio: int, negocio: str = "Bocados") -> bytes:
    d = _datos_anio(anio)
    base = float(get_config().get("base_diaria") or 150000)
    cats = [c["nombre"] for c in rows("SELECT nombre FROM categorias ORDER BY orden, nombre")]
    orden_cat = {c: i for i, c in enumerate(cats)}
    catalogo = rows("SELECT id, nombre, categoria, precio FROM productos WHERE activo = 1")
    wb = Workbook()
    wb.remove(wb.active)
    for mes in range(1, 13):
        _hoja_caja(wb, anio, mes, d, base)
        _hoja_productos(wb, anio, mes, d, catalogo, orden_cat)
    wb.properties.title = f"{negocio} – Cuadre caja {anio}"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()
