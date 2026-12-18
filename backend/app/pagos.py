"""Pagos del día (proveedores, gastos) y pago de trabajadoras por horas.

Todo queda en la tabla `gastos` (categorías "Costos" y "Gastos", como en el Excel del cuadre),
así entra solo en el cierre del día, en Cuentas y en el Excel.
- Pagos escaneados: ver recibos.py.
- Turnos: entrada, salida, horas × valor hora = pago. Se guarda como gasto "Nomina <nombre>".
"""
from __future__ import annotations

import re
from typing import Optional

from fastapi import APIRouter, Header
from pydantic import BaseModel, Field

from .cierre import conceptos, dia_abierto
from .comun import bad, eventos, no_encontrado, rapido, txt, validar_fecha
from .db import ahora_iso, get_config, row, rows, run, tx

router = APIRouter(prefix="/api", tags=["Pagos del día y trabajadoras"])

# Trabajadoras actuales (se puede cambiar con la clave "trabajadoras" en la configuración, separadas por coma)
TRABAJADORAS = ["Ana", "Bruno", "Carla", "Diego", "Elena", "Fabián"]
HORA_RE = re.compile(r"^([01]?\d|2[0-3]):([0-5]\d)$")


def _pagos(f: str) -> list[dict]:
    return rows("""SELECT g.id, g.categoria grupo, g.concepto, g.valor, g.notas, g.origen, g.creado,
                          r.id recibo_id, t.id turno_id
                   FROM gastos g
                   LEFT JOIN recibos r ON r.gasto_id = g.id
                   LEFT JOIN turnos t ON t.gasto_id = g.id
                   WHERE g.fecha = ? AND g.categoria IN ('Costos','Gastos') ORDER BY g.id""", f)


# ============================ Pagos del día ============================
class PagoIn(BaseModel):
    fecha: Optional[str] = None
    grupo: str = Field(pattern="^(Costos|Gastos)$")
    concepto: str = Field(min_length=1, max_length=80)
    valor: float = Field(gt=0, le=100_000_000)
    notas: str = Field("", max_length=200)


@router.get("/pagos", summary="Pagos del día: proveedores, gastos, nómina y recibos escaneados")
def ver_pagos(fecha: Optional[str] = None):
    f = validar_fecha(fecha)
    p = _pagos(f)
    cerrado = row("SELECT confirmado FROM cierres WHERE fecha = ?", f)
    return rapido({"fecha": f, "pagos": p, "total": sum(x["valor"] for x in p), "cerrado": bool(cerrado and cerrado["confirmado"]),
                   "conceptos": {"Costos": conceptos("Costos"), "Gastos": conceptos("Gastos")}})


@router.post("/pagos", summary="Anotar un pago del día (sin recibo)")
def crear_pago(b: PagoIn, x_pin: Optional[str] = Header(None)):
    f = validar_fecha(b.fecha)
    dia_abierto(f, x_pin)
    gid = run("""INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen)
                 VALUES (?,?,?,?,?,'Efectivo',?,'app')""", f, ahora_iso(), txt(b.concepto, 80), b.grupo, b.valor, txt(b.notas, 200)).lastrowid
    eventos.emitir("cuentas")
    return rapido(row("SELECT id FROM gastos WHERE id = ?", gid))


@router.delete("/pagos/{gid}", summary="Quitar un pago del día (y su recibo o turno, si tiene)")
def borrar_pago(gid: int, x_pin: Optional[str] = Header(None)):
    g = row("SELECT * FROM gastos WHERE id = ?", gid) or no_encontrado("Pago no encontrado")
    dia_abierto(g["fecha"], x_pin)
    with tx():
        run("DELETE FROM gastos WHERE id = ?", gid)
        run("DELETE FROM recibos WHERE gasto_id = ?", gid)  # el recibo se podrá volver a escanear
        run("DELETE FROM turnos WHERE gasto_id = ?", gid)
    eventos.emitir("cuentas")
    return {"ok": True}


# ============================ Trabajadoras ============================
def horas_entre(entrada: str, salida: str) -> float:
    def minutos(h: str) -> int:
        m = HORA_RE.match(h) or bad(f"Hora inválida: {h} (use HH:MM)")
        return int(m[1]) * 60 + int(m[2])
    d = minutos(salida) - minutos(entrada)
    if d <= 0:
        d += 24 * 60  # turno que pasa la medianoche
    return round(d / 60, 2)


class TurnoIn(BaseModel):
    fecha: Optional[str] = None
    nombre: str = Field(min_length=1, max_length=40)
    entrada: str = Field(max_length=5)
    salida: str = Field(max_length=5)
    valor_hora: float = Field(0, ge=0, le=1_000_000)
    valor: Optional[float] = Field(None, gt=0, le=100_000_000, description="Pago total; si no se envía, horas × valor hora")
    notas: str = Field("", max_length=200)


def trabajadoras() -> list[str]:
    c = (get_config().get("trabajadoras") or "").strip()
    return [n.strip() for n in c.split(",") if n.strip()] if c else TRABAJADORAS


def _datos_turno(b: TurnoIn) -> tuple[str, float, float, str]:
    nombre = txt(b.nombre, 40).strip()
    horas = horas_entre(b.entrada, b.salida)
    valor = b.valor if b.valor is not None else round(horas * b.valor_hora)
    if valor <= 0:
        bad("Escribe el valor de la hora o el total a pagar")
    notas = f"Turno {b.entrada}–{b.salida} ({horas:g} h" + (f" × ${b.valor_hora:,.0f}".replace(",", ".") if b.valor_hora else "") + ")"
    if b.notas.strip():
        notas += " · " + txt(b.notas, 200)
    return nombre, horas, valor, notas


@router.get("/turnos", summary="Turnos de las trabajadoras de un día, nombres y valor hora conocidos")
def ver_turnos(fecha: Optional[str] = None):
    f = validar_fecha(fecha)
    lista = rows("SELECT * FROM turnos WHERE fecha = ? ORDER BY entrada, id", f)
    # Último valor de la hora de cada una, para no tener que escribirlo cada vez
    ultimos = rows("SELECT nombre, valor_hora FROM turnos t WHERE id = (SELECT MAX(id) FROM turnos WHERE nombre = t.nombre)")
    return rapido({"fecha": f, "turnos": lista, "total": sum(t["valor"] for t in lista), "nombres": trabajadoras(),
                   "valor_hora": {u["nombre"]: u["valor_hora"] for u in ultimos}})


@router.post("/turnos", summary="Registrar el turno y el pago de una trabajadora")
def crear_turno(b: TurnoIn, x_pin: Optional[str] = Header(None)):
    f = validar_fecha(b.fecha)
    dia_abierto(f, x_pin)
    nombre, horas, valor, notas = _datos_turno(b)
    with tx():
        gid = run("""INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen)
                     VALUES (?,?,?,'Gastos',?,'Efectivo',?,'turno')""", f, ahora_iso(), f"Nomina {nombre}", valor, notas).lastrowid
        tid = run("""INSERT INTO turnos(fecha, creado, nombre, entrada, salida, horas, valor_hora, valor, gasto_id, notas)
                     VALUES (?,?,?,?,?,?,?,?,?,?)""", f, ahora_iso(), nombre, b.entrada, b.salida, horas, b.valor_hora, valor, gid,
                  txt(b.notas, 200)).lastrowid
    eventos.emitir("cuentas")
    return rapido(row("SELECT * FROM turnos WHERE id = ?", tid))


@router.put("/turnos/{tid}", summary="Corregir un turno ya guardado (horas, pago, notas)")
def editar_turno(tid: int, b: TurnoIn, x_pin: Optional[str] = Header(None)):
    t = row("SELECT * FROM turnos WHERE id = ?", tid) or no_encontrado("Turno no encontrado")
    dia_abierto(t["fecha"], x_pin)
    nombre, horas, valor, notas = _datos_turno(b)
    with tx():
        run("""UPDATE turnos SET nombre=?, entrada=?, salida=?, horas=?, valor_hora=?, valor=?, notas=? WHERE id=?""",
            nombre, b.entrada, b.salida, horas, b.valor_hora, valor, txt(b.notas, 200), tid)
        if t["gasto_id"] and row("SELECT id FROM gastos WHERE id = ?", t["gasto_id"]):
            run("UPDATE gastos SET concepto=?, valor=?, notas=? WHERE id=?", f"Nomina {nombre}", valor, notas, t["gasto_id"])
        else:
            gid = run("""INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen)
                         VALUES (?,?,?,'Gastos',?,'Efectivo',?,'turno')""", t["fecha"], ahora_iso(), f"Nomina {nombre}", valor, notas).lastrowid
            run("UPDATE turnos SET gasto_id = ? WHERE id = ?", gid, tid)
    eventos.emitir("cuentas")
    return rapido(row("SELECT * FROM turnos WHERE id = ?", tid))


@router.delete("/turnos/{tid}", summary="Borrar un turno (y su pago)")
def borrar_turno(tid: int, x_pin: Optional[str] = Header(None)):
    t = row("SELECT * FROM turnos WHERE id = ?", tid) or no_encontrado("Turno no encontrado")
    dia_abierto(t["fecha"], x_pin)
    with tx():
        run("DELETE FROM turnos WHERE id = ?", tid)
        if t["gasto_id"]:
            run("DELETE FROM gastos WHERE id = ?", t["gasto_id"])
    eventos.emitir("cuentas")
    return {"ok": True}
