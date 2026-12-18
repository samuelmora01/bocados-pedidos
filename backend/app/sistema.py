"""Sistema: configuración, PIN, eventos en vivo, salud del servidor y respaldos."""
from __future__ import annotations

import asyncio
import os
import socket
import time
from typing import Optional

from fastapi import APIRouter, Header, Request
from fastapi.responses import FileResponse, StreamingResponse

from . import db, respaldos
from .comun import ErrorApp, catalogo_cambio, es_admin, eventos, leer_json, no_encontrado, rapido, requiere_admin
from .db import fecha_local, get_config

router = APIRouter(prefix="/api", tags=["Sistema"])

VERSION = "3.0.0"
_INICIO = time.time()


def direcciones_lan() -> list[str]:
    """IP del equipo en la red local (la que se escribe en la app de los celulares)."""
    ips: set[str] = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))  # no envía nada; solo elige la interfaz de la red local
        ips.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    return sorted(ip for ip in ips if not ip.startswith("127."))


def _lista(s: str) -> list[str]:
    return [x.strip() for x in s.split(",") if x.strip()]


@router.get("/config", summary="Configuración pública")
def config_publica():
    c = get_config()
    puerto = os.environ.get("PORT", "8000")
    return {"negocio": c["negocio"], "metodos_pago": _lista(c["metodos_pago"]), "categorias_gasto": _lista(c["categorias_gasto"]),
            "whatsapp": c["whatsapp"], "pin_requerido": bool(c["pin_admin"]), "demo": bool(os.environ.get("BOCADOS_DEMO")), "hoy": fecha_local(), "version": VERSION,
            "direcciones": [f"{ip}:{puerto}" for ip in direcciones_lan()]}


@router.post("/login", summary="Verificar PIN de administrador")
async def login(request: Request):
    body = await leer_json(request)
    if not es_admin(body.get("pin")):
        raise ErrorApp(401, "PIN incorrecto")
    return {"ok": True}


@router.get("/config/admin", summary="Configuración completa (administrador)")
def config_admin(x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    c = get_config()
    return {**c, "pin_admin": "****" if c["pin_admin"] else ""}


@router.put("/config", summary="Guardar configuración (administrador)")
async def config_guardar(request: Request, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    body = await leer_json(request)
    if body.get("pin_admin") == "****":
        body.pop("pin_admin")
    db.set_config(body)
    catalogo_cambio()
    return {"ok": True}


@router.get("/eventos", summary="Eventos en vivo (Server-Sent Events)")
async def sse(request: Request):
    """Eventos: `hola` (al conectar, con la fecha del servidor), `pedidos` (venta nueva o anulada, con la venta incluida),
    `catalogo` (cambió la carta), `cuentas`, `resync` (el cliente se atrasó: debe recargar todo). Envía un comentario
    `: ping` cada 25 s para que el celular detecte si se cayó la conexión."""
    if os.environ.get("BOCADOS_DEMO"):
        # Demo en funciones serverless (sin conexiones largas): saluda y cierra; el navegador reintenta en 10 min
        return StreamingResponse(iter([f'retry: 600000\nevent: hola\ndata: {{"hoy":"{fecha_local()}","version":"{VERSION}"}}\n\n']),
                                 media_type="text/event-stream", headers={"Cache-Control": "no-cache, no-transform"})
    q = eventos.suscribir()

    async def stream():
        try:
            # Relleno inicial: algunos túneles/proxies (p. ej. Cloudflare) guardan los primeros KB antes de enviar
            yield ":" + " " * 2048 + "\n" + "retry: 3000\n\n"
            yield f'event: hola\ndata: {{"hoy":"{fecha_local()}","version":"{VERSION}"}}\n\n'
            while True:
                try:
                    yield await asyncio.wait_for(q.get(), timeout=25)
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
                if await request.is_disconnected():
                    break
        finally:
            eventos.cancelar(q)

    return StreamingResponse(stream(), media_type="text/event-stream", headers={"Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no"})


@router.get("/salud", summary="Estado del servidor")
def salud():
    p = respaldos.programador
    tam = db.db_path().stat().st_size if db.db_path().exists() else 0
    return {"ok": True, "version": VERSION, "hoy": fecha_local(), "minutos_activo": int((time.time() - _INICIO) / 60),
            "base_datos_kb": round(tam / 1024), "clientes_en_vivo": len(eventos.colas),
            "ultimo_respaldo": p.ultimo if p else None, "error_respaldo": p.error if p else None}


@router.get("/respaldos", summary="Respaldos automáticos guardados (administrador)")
def respaldos_listar(x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    p = respaldos.programador
    return rapido({"carpeta": str(respaldos.carpeta()), "carpeta_extra": get_config().get("carpeta_respaldo_extra", ""),
                   "ultimo": p.ultimo if p else None, "error": p.error if p else None, "archivos": respaldos.listar()})


@router.post("/respaldos", summary="Crear un respaldo ahora (administrador)")
def respaldos_crear(x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    if respaldos.programador:
        respaldos.programador.respaldar()
        if respaldos.programador.error:
            raise ErrorApp(500, f"No se pudo crear el respaldo: {respaldos.programador.error}")
    else:
        respaldos.crear_respaldo()
    return respaldos_listar(x_pin)


@router.get("/respaldos/{nombre}", summary="Descargar un respaldo (archivo .db de SQLite)")
def respaldos_descargar(nombre: str, x_pin: Optional[str] = Header(None)):
    requiere_admin(x_pin)
    f = respaldos.archivo(nombre) or no_encontrado("Respaldo no encontrado")
    return FileResponse(f, media_type="application/octet-stream", filename=nombre)
