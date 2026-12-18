"""Recibos de pagos a distribuidores leídos con el escáner (QR o código de barras).

- Cada código se puede registrar UNA sola vez: si se vuelve a escanear, se avisa cuándo y por cuánto se registró.
- Al guardar, el pago queda también en los pagos del día ("Costos" con el nombre del proveedor),
  así entra en el cierre del día, en las cuentas y en el Excel del cuadre.
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Header
from pydantic import BaseModel, Field

from .cierre import dia_abierto
from .comun import ErrorApp, eventos, no_encontrado, rapido, txt, validar_fecha
from .db import ahora_iso, row, rows, run, tx

router = APIRouter(prefix="/api", tags=["Recibos escaneados"])


class ReciboIn(BaseModel):
    codigo: str = Field(min_length=1, max_length=2000)
    formato: str = Field("", max_length=40)
    proveedor: str = Field(min_length=1, max_length=80)
    valor: float = Field(gt=0, le=100_000_000)
    fecha: Optional[str] = None
    notas: str = Field("", max_length=300)


def _nota(codigo: str) -> str:
    return f"Recibo escaneado: {codigo[:80]}"


@router.get("/recibos/verificar", summary="¿Este código ya se registró?")
def verificar(codigo: str):
    r = row("SELECT * FROM recibos WHERE codigo = ?", codigo.strip())
    return rapido({"existe": bool(r), "recibo": r})


@router.get("/recibos", summary="Recibos escaneados (últimos primero)")
def listar(desde: Optional[str] = None, hasta: Optional[str] = None):
    d = validar_fecha(desde, "2000-01-01") if desde else "2000-01-01"
    h = validar_fecha(hasta) if hasta else "2100-12-31"
    return rapido(rows("SELECT * FROM recibos WHERE fecha BETWEEN ? AND ? ORDER BY creado DESC LIMIT 200", d, h))


@router.post("/recibos", summary="Registrar el pago de un recibo escaneado")
def registrar(b: ReciboIn, x_pin: Optional[str] = Header(None)):
    codigo = b.codigo.strip()
    fecha = validar_fecha(b.fecha)
    dia_abierto(fecha, x_pin)
    with tx():
        previo = row("SELECT * FROM recibos WHERE codigo = ?", codigo)
        if previo:
            raise ErrorApp(409, f"Este recibo ya se registró el {previo['fecha']} ({previo['proveedor']}, ${previo['valor']:,.0f}).".replace(",", "."))
        gid = run("""INSERT INTO gastos(fecha, creado, concepto, categoria, valor, metodo_pago, notas, origen)
                     VALUES (?,?,?,'Costos',?,'Efectivo',?,'escaner')""", fecha, ahora_iso(), txt(b.proveedor, 80), b.valor, _nota(codigo)).lastrowid
        rid = run("INSERT INTO recibos(fecha, creado, codigo, formato, proveedor, valor, notas, gasto_id) VALUES (?,?,?,?,?,?,?,?)",
                  fecha, ahora_iso(), codigo, txt(b.formato, 40), txt(b.proveedor, 80), b.valor, txt(b.notas, 300), gid).lastrowid
    eventos.emitir("cuentas")
    return rapido(row("SELECT * FROM recibos WHERE id = ?", rid))


@router.delete("/recibos/{rid}", summary="Borrar un recibo registrado por error (y su pago)")
def borrar(rid: int, x_pin: Optional[str] = Header(None)):
    r = row("SELECT * FROM recibos WHERE id = ?", rid) or no_encontrado("Recibo no encontrado")
    dia_abierto(r["fecha"], x_pin)
    with tx():
        run("DELETE FROM recibos WHERE id = ?", rid)
        if r.get("gasto_id"):
            run("DELETE FROM gastos WHERE id = ?", r["gasto_id"])
        else:  # recibos guardados antes de enlazar el pago
            run("DELETE FROM gastos WHERE id = (SELECT MIN(id) FROM gastos WHERE fecha = ? AND notas = ? AND valor = ?)",
                r["fecha"], _nota(r["codigo"]), r["valor"])
    eventos.emitir("cuentas")
    return {"ok": True}
