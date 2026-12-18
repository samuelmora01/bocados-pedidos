"""Cierre del día (cuadre de caja) con la misma estructura del Excel de cuadre de caja.

Cálculo (igual que en el Excel):
  total ingresos = base + saldo anterior + venta del día + anchetas + ventas aliadas + préstamos + anticipos + otros
  subtotal       = total ingresos − costos (proveedores) − gastos − base
  total contados = dinero a consignar + billetes + monedas
  diferencia     = total contados − subtotal
  saldo anterior del día siguiente = total contados − ahorro
"""
from __future__ import annotations

from datetime import date, timedelta
from typing import Optional

from fastapi import APIRouter, Header
from pydantic import BaseModel, Field

from .comun import bad, eventos, rapido, requiere_admin, txt, validar_fecha
from .db import ahora_iso, fecha_local, get_config, row, rows, run, tx

router = APIRouter(prefix="/api", tags=["Cierre del día"])

# Filas del Excel original, en el mismo orden
COSTOS = ["Varios", "Panadería Aurora", "Lácteos Monteverde", "Carnes La Pradera", "Frutas y Verduras del Valle", "Helados Nube",
          "Mayorista Central", "Empaques Express", "Granja Los Sauces", "Tostadora El Cerro", "Hielos del Norte", "Pago préstamos"]
GASTOS = ["Bonificaciones empleados", "Mantenimiento", "Utensilios", "Propinas", "Nomina Ana", "Nomina Bruno",
          "Nomina Carla", "Nomina Diego", "Papelería", "Desechables", "Productos de aseo", "Seguridad", "Servicios públicos",
          "Varios", "Depreciaciones", "Arriendo"]
INGRESOS = [("anchetas", "Anchetas"), ("ventas_aliadas", "Ventas aliadas"), ("prestamos", "Prestamos"),
            ("anticipos", "Anticipos"), ("otros_ingresos", "Otros")]
CAMPOS = ["base", "anchetas", "ventas_aliadas", "prestamos", "anticipos", "otros_ingresos", "consignar", "billetes", "monedas", "ahorro"]
DIAS_SIN_PIN = 2  # hoy y ayer los puede cerrar/corregir quien esté en el local; antes, solo el administrador


def conceptos(grupo: str) -> list[str]:
    """Lista del Excel + los que se hayan usado (p. ej. una nómina nueva)."""
    base = COSTOS if grupo == "Costos" else GASTOS
    usados = [r["concepto"] for r in rows("SELECT DISTINCT concepto FROM gastos WHERE categoria = ? ORDER BY concepto", grupo)]
    return base + [c for c in usados if c not in base]


def venta_del_dia(f: str) -> dict:
    r = row("""SELECT COALESCE(SUM(total),0) total, COUNT(*) n FROM pedidos
               WHERE fecha = ? AND pagado = 1 AND estado != 'cancelado'""", f)
    metodos = rows("""SELECT metodo_pago nombre, SUM(total) total FROM pedidos
                      WHERE fecha = ? AND pagado = 1 AND estado != 'cancelado' GROUP BY metodo_pago ORDER BY total DESC""", f)
    return {"total": r["total"], "ventas": r["n"], "por_metodo": metodos}


def contados_menos_ahorro(f: str) -> Optional[float]:
    c = row("SELECT consignar + billetes + monedas - ahorro v FROM cierres WHERE fecha = ?", f)
    return c["v"] if c else None


def calcular(c: dict, egresos: list[dict]) -> dict:
    costos = sum(e["valor"] for e in egresos if e["grupo"] == "Costos")
    gastos = sum(e["valor"] for e in egresos if e["grupo"] == "Gastos")
    ingresos = c["base"] + c["saldo_anterior"] + c["venta_dia"] + sum(c[k] for k, _ in INGRESOS)
    subtotal = ingresos - costos - gastos - c["base"]
    contados = c["consignar"] + c["billetes"] + c["monedas"]
    return {"total_ingresos": ingresos, "total_costos": costos, "total_gastos": gastos, "subtotal": subtotal,
            "total_contados": contados, "diferencia": contados - subtotal}


def cierre_de(f: str) -> dict:
    guardado = row("SELECT * FROM cierres WHERE fecha = ?", f)
    venta = venta_del_dia(f)
    anterior = contados_menos_ahorro((date.fromisoformat(f) - timedelta(days=1)).isoformat())
    if guardado:
        c = dict(guardado)
        if not c["confirmado"]:
            c["venta_dia"] = venta["total"]  # mientras no se confirme, sigue las ventas en vivo
            if anterior is not None:
                c["saldo_anterior"] = anterior
    else:
        c = {"fecha": f, "base": float(get_config().get("base_diaria") or 150000), "saldo_anterior": anterior or 0,
             "venta_dia": venta["total"], "confirmado": 0, "notas": "", "origen": "app",
             **{k: 0.0 for k in CAMPOS if k != "base"}}
    egresos = [{"id": g["id"], "grupo": g["categoria"], "concepto": g["concepto"], "valor": g["valor"], "notas": g["notas"], "origen": g["origen"]}
               for g in rows("SELECT * FROM gastos WHERE fecha = ? AND categoria IN ('Costos','Gastos') ORDER BY id", f)]
    c["confirmado"] = bool(c["confirmado"])
    return {**c, "egresos": egresos, "ventas": venta, **calcular(c, egresos),
            "conceptos": {"Costos": conceptos("Costos"), "Gastos": conceptos("Gastos")}}


class EgresoIn(BaseModel):
    grupo: str = Field(pattern="^(Costos|Gastos)$")
    concepto: str = Field(min_length=1, max_length=80)
    valor: float = Field(gt=0, le=100_000_000)
    notas: str = Field("", max_length=200)


class CierreIn(BaseModel):
    base: float = Field(150000, ge=0, le=100_000_000)
    anchetas: float = Field(0, ge=0, le=100_000_000)
    ventas_aliadas: float = Field(0, ge=0, le=100_000_000)
    prestamos: float = Field(0, ge=0, le=100_000_000)
    anticipos: float = Field(0, ge=0, le=100_000_000)
    otros_ingresos: float = Field(0, ge=0, le=100_000_000)
    consignar: float = Field(0, ge=0, le=100_000_000)
    billetes: float = Field(0, ge=0, le=100_000_000)
    monedas: float = Field(0, ge=0, le=100_000_000)
    ahorro: float = Field(0, ge=0, le=100_000_000)
    notas: str = Field("", max_length=500)
    # None = no tocar los pagos (la app los maneja en "Pagos del día"); una lista = reemplazarlos todos
    egresos: Optional[list[EgresoIn]] = Field(None, max_length=200)
    confirmar: bool = False


def _puede_editar(f: str, x_pin: Optional[str]) -> None:
    if (date.fromisoformat(fecha_local()) - date.fromisoformat(f)).days >= DIAS_SIN_PIN:
        requiere_admin(x_pin)


def dia_abierto(f: str, x_pin: Optional[str]) -> None:
    """Pagos, recibos y turnos de un día se pueden cambiar mientras su cierre no esté confirmado."""
    _puede_editar(f, x_pin)
    c = row("SELECT confirmado FROM cierres WHERE fecha = ?", f)
    if c and c["confirmado"]:
        bad("El cierre de ese día ya está confirmado. Para cambiar sus pagos, toca «Corregir» en el cierre.")


@router.get("/cierre", summary="Cierre del día: ventas, ingresos, pagos y conteo de caja")
def ver_cierre(fecha: Optional[str] = None):
    return rapido(cierre_de(validar_fecha(fecha)))


@router.put("/cierre/{fecha}", summary="Guardar o confirmar el cierre del día")
def guardar_cierre(fecha: str, b: CierreIn, x_pin: Optional[str] = Header(None)):
    f = validar_fecha(fecha)
    if f > fecha_local():
        bad("No se puede cerrar un día que no ha llegado")
    _puede_editar(f, x_pin)
    actual = cierre_de(f)
    with tx():
        run("""INSERT INTO cierres(fecha, base, saldo_anterior, venta_dia, anchetas, ventas_aliadas, prestamos, anticipos, otros_ingresos,
                                   consignar, billetes, monedas, ahorro, notas, confirmado, actualizado, origen)
               VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,'app')
               ON CONFLICT(fecha) DO UPDATE SET base=excluded.base, saldo_anterior=excluded.saldo_anterior, venta_dia=excluded.venta_dia,
                 anchetas=excluded.anchetas, ventas_aliadas=excluded.ventas_aliadas, prestamos=excluded.prestamos, anticipos=excluded.anticipos,
                 otros_ingresos=excluded.otros_ingresos, consignar=excluded.consignar, billetes=excluded.billetes, monedas=excluded.monedas,
                 ahorro=excluded.ahorro, notas=excluded.notas, confirmado=excluded.confirmado, actualizado=excluded.actualizado""",
            f, b.base, actual["saldo_anterior"], actual["ventas"]["total"], b.anchetas, b.ventas_aliadas, b.prestamos, b.anticipos,
            b.otros_ingresos, b.consignar, b.billetes, b.monedas, b.ahorro, txt(b.notas, 500), 1 if b.confirmar else 0, ahora_iso())
        # Si se envían, los pagos del día se reemplazan completos (lo que se ve en pantalla es lo que queda)
        if b.egresos is not None:
            run("DELETE FROM gastos WHERE fecha = ? AND categoria IN ('Costos','Gastos')", f)
        for e in b.egresos or []:
            run("""INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen)
                   VALUES (?,?,?,?,?,'Efectivo',?,'cierre')""", f, ahora_iso(), txt(e.concepto, 80), e.grupo, e.valor, txt(e.notas, 200))
    eventos.emitir("cuentas")
    return rapido(cierre_de(f))


@router.post("/cierre/{fecha}/reabrir", summary="Reabrir un cierre confirmado para corregirlo")
def reabrir_cierre(fecha: str, x_pin: Optional[str] = Header(None)):
    f = validar_fecha(fecha)
    _puede_editar(f, x_pin)
    run("UPDATE cierres SET confirmado = 0, actualizado = ? WHERE fecha = ?", ahora_iso(), f)
    return rapido(cierre_de(f))


@router.get("/exportar/cuadre.xlsx", summary="Excel con el formato del cuadre de caja (dos hojas por mes)")
def exportar_cuadre(anio: Optional[int] = None, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    from fastapi.responses import Response

    from .excel_cuadre import generar_cuadre
    a = anio or int(fecha_local()[:4])
    if not 2000 <= a <= 2100:
        bad("Año inválido")
    return Response(generar_cuadre(a, get_config()["negocio"]),
                    media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    headers={"Content-Disposition": f'attachment; filename="Cuadre caja {a}.xlsx"'})
