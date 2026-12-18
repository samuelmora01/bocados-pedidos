"""Utilidades compartidas por todas las rutas: errores, validación, PIN, JSON rápido y eventos en vivo."""
from __future__ import annotations

import asyncio
import hmac
import json
import re
from datetime import date
from typing import Optional

from fastapi import Request
from fastapi.responses import Response

from . import db

FECHA_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


# ============================ Errores ============================
class ErrorApp(Exception):
    """Error de negocio: se responde como {"error": "mensaje en español"}."""

    def __init__(self, status: int, msg: str):
        super().__init__(msg)
        self.status, self.msg = status, msg


def bad(msg: str):
    raise ErrorApp(400, msg)


def no_encontrado(msg: str = "No encontrado"):
    raise ErrorApp(404, msg)


# ============================ Seguridad ============================
def es_admin(x_pin: Optional[str]) -> bool:
    pin = db.get_config()["pin_admin"]
    # compare_digest: tarda lo mismo acierte o no (no deja adivinar el PIN midiendo tiempos)
    return not pin or hmac.compare_digest(str(x_pin or "").encode(), pin.encode())


def requiere_admin(x_pin: Optional[str]) -> None:
    if not es_admin(x_pin):
        raise ErrorApp(401, "PIN de administrador requerido")


# ============================ Validación ============================
def num(v, default: float = 0.0) -> float:
    try:
        f = float(v)
        return f if f == f and abs(f) != float("inf") else default
    except (TypeError, ValueError):
        return default


def txt(v, maximo: int = 500) -> str:
    return str(v if v is not None else "").strip()[:maximo]


def validar_fecha(f: Optional[str], defecto: Optional[str] = None) -> str:
    f = f or defecto or db.fecha_local()
    if not FECHA_RE.match(f):
        bad("Fecha inválida (use AAAA-MM-DD)")
    try:
        date.fromisoformat(f)
    except ValueError:
        bad("Fecha inválida")
    return f


async def leer_json(request: Request) -> dict:
    raw = await request.body()
    if len(raw) > 2_000_000:
        bad("Petición demasiado grande")
    if not raw:
        return {}
    try:
        data = json.loads(raw)
    except ValueError:
        bad("JSON inválido")
    if not isinstance(data, dict):
        bad("Se esperaba un objeto JSON")
    return data


# ============================ Respuestas ============================
def rapido(obj) -> Response:
    """JSON con la librería estándar: evita jsonable_encoder, que es lento con listas grandes."""
    return Response(json.dumps(obj, ensure_ascii=False, separators=(",", ":")), media_type="application/json")


def json_crudo(texto: str) -> Response:
    """Para JSON que ya armó SQLite."""
    return Response(texto, media_type="application/json")


# ============================ Eventos en vivo (SSE) ============================
class Eventos:
    """Difunde eventos a los clientes conectados. Se puede llamar desde los hilos del pool.

    Cada cliente tiene una cola con tope: si un celular se queda atrás (wifi muy lento),
    se le descartan los eventos viejos y se le envía "resync" para que recargue todo,
    en vez de acumular memoria sin límite en el servidor.
    """

    MAX_COLA = 200

    def __init__(self):
        self.colas: set[asyncio.Queue] = set()
        self.loop: asyncio.AbstractEventLoop | None = None

    def suscribir(self) -> asyncio.Queue:
        q: asyncio.Queue = asyncio.Queue(maxsize=self.MAX_COLA)
        self.colas.add(q)
        return q

    def cancelar(self, q: asyncio.Queue) -> None:
        self.colas.discard(q)

    @staticmethod
    def _poner(q: asyncio.Queue, msg: str) -> None:
        try:
            q.put_nowait(msg)
        except asyncio.QueueFull:
            while not q.empty():
                q.get_nowait()
            q.put_nowait("event: resync\ndata: {}\n\n")

    def emitir(self, evento: str, data: dict | None = None) -> None:
        if not self.loop or not self.colas:
            return
        msg = f"event: {evento}\ndata: {json.dumps(data or {}, ensure_ascii=False, separators=(',', ':'))}\n\n"
        for q in list(self.colas):
            self.loop.call_soon_threadsafe(self._poner, q, msg)


eventos = Eventos()


def catalogo_cambio() -> None:
    """La carta cambió: recalcular costos y avisar a los celulares para que recarguen el menú."""
    db.invalidar_costos()
    eventos.emitir("catalogo")
