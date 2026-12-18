"""Servidor de Bocados (FastAPI).

Ejecutar (desde backend/):  python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
Documentación interactiva de la API:  http://localhost:8000/docs

Módulos:
  ventas.py    lo que usan los celulares: registrar/anular ventas, ventas del día, resumen (sin costos)
  catalogo.py  menú para vender y catálogo con costos (productos, insumos, preparaciones)
  cuentas.py   reportes con costos, Excel/CSV, gastos y caja (administrador)
  cierre.py    cierre del día (cuadre de caja) y Excel con el formato del cuadre
  sistema.py   configuración, PIN, eventos en vivo, salud y respaldos
"""
from __future__ import annotations

import asyncio
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import catalogo, cierre, cuentas, db, demo, opciones, pagos, pendientes, recibos, respaldos, sistema, ventas
from .comun import ErrorApp, eventos

WEB_DIR = db.RAIZ / "public"


@asynccontextmanager
async def lifespan(_app: FastAPI):
    eventos.loop = asyncio.get_running_loop()
    if demo.ACTIVO:
        demo.iniciar()
        print("Modo demo: base de ejemplo sembrada (se reinicia cada %d min)" % (demo.TTL // 60), flush=True)
    elif db.init_db():
        print("Base de datos creada con los datos de data/seed.json", flush=True)
    if not os.environ.get("BOCADOS_SIN_RESPALDOS"):
        respaldos.programador = respaldos.Programador()
        respaldos.programador.start()
    _mostrar_direcciones()
    yield
    if respaldos.programador:
        respaldos.programador.detener()
        respaldos.programador = None


def _mostrar_direcciones() -> None:
    puerto = os.environ.get("PORT", "8000")
    print(f"\n  Bocados {sistema.VERSION} está corriendo")
    print(f"  - Administración (este equipo):  http://localhost:{puerto}")
    for ip in sistema.direcciones_lan():
        print(f"  - En la app de los celulares:     {ip}:{puerto}")
    print(f"  - Respaldos automáticos en:       {respaldos.carpeta()}", flush=True)
    print(flush=True)


app = FastAPI(
    title="Bocados API",
    version=sistema.VERSION,
    lifespan=lifespan,
    description="API de ventas y cuentas de Bocados – Sanduches & Helados. "
                "Las rutas de **Ventas** y **Carta → menú** son públicas (no devuelven costos); "
                "las de **Cuentas** y la edición de la carta piden el PIN de administrador en el encabezado `X-Pin`.",
)


class _GZipSalvoEventos:
    """Comprime las respuestas (menos datos por wifi) excepto los eventos en vivo.

    Algunas versiones de Starlette comprimen también text/event-stream y entonces los eventos
    se quedan en el búfer del compresor y no llegan a tiempo: aquí se excluyen por ruta,
    sin depender de la versión instalada en el PC del local.
    """

    def __init__(self, app_asgi):
        self.app = app_asgi
        self.gzip = GZipMiddleware(app_asgi, minimum_size=1000, compresslevel=5)

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http" and scope.get("path") == "/api/eventos":
            return await self.app(scope, receive, send)
        return await self.gzip(scope, receive, send)


class _ClaveInternet:
    """Clave de acceso para entrar desde internet (túnel de Cloudflare u otro proxy).

    Si la variable BOCADOS_CLAVE tiene valor, quien llega por internet debe mandar la clave:
    - la web la pide el navegador una sola vez (usuario: cualquiera, contraseña: la clave);
    - la app la manda en el encabezado X-Clave (se escribe en Ajustes de la app).
    En el wifi del local (sin pasar por el túnel) no se pide nada.
    """

    PROXY = (b"cf-connecting-ip", b"x-forwarded-for", b"cf-ray")

    def __init__(self, app_asgi):
        self.app = app_asgi

    @staticmethod
    def _desde_internet(scope) -> bool:
        import ipaddress
        if any(k in (n for n, _ in scope.get("headers", [])) for k in _ClaveInternet.PROXY):
            return True
        host = (scope.get("client") or ("127.0.0.1", 0))[0]
        try:
            ip = ipaddress.ip_address(host)
            return not (ip.is_private or ip.is_loopback or ip.is_link_local)
        except ValueError:
            return False

    @staticmethod
    def _clave_ok(scope, clave: str) -> bool:
        import base64
        import hmac
        h = dict(scope.get("headers", []))
        dada = h.get(b"x-clave", b"").decode("utf-8", "ignore")
        auth = h.get(b"authorization", b"").decode("utf-8", "ignore")
        if not dada and auth.lower().startswith("basic "):
            try:
                dada = base64.b64decode(auth[6:]).decode("utf-8", "ignore").split(":", 1)[-1]
            except ValueError:
                dada = ""
        return bool(dada) and hmac.compare_digest(dada.encode(), clave.encode())

    async def __call__(self, scope, receive, send):
        clave = os.environ.get("BOCADOS_CLAVE", "").strip()
        if scope["type"] != "http" or not clave or not self._desde_internet(scope) or self._clave_ok(scope, clave):
            return await self.app(scope, receive, send)
        es_api = scope.get("path", "").startswith("/api/")
        cuerpo = ('{"error":"Clave de acceso incorrecta. Escríbela en Ajustes de la app."}' if es_api
                  else "Bocados: se necesita la clave de acceso.").encode()
        headers = [(b"content-type", b"application/json" if es_api else b"text/plain; charset=utf-8")]
        if not es_api:
            headers.append((b"www-authenticate", b'Basic realm="Bocados", charset="UTF-8"'))
        await send({"type": "http.response.start", "status": 401, "headers": headers})
        await send({"type": "http.response.body", "body": cuerpo})


app.add_middleware(_GZipSalvoEventos)
if demo.ACTIVO:
    app.add_middleware(demo.Middleware)
app.add_middleware(_ClaveInternet)
if os.environ.get("BOCADOS_CORS"):
    # Solo para desarrollo (app Flutter compilada para web en otro puerto). Android no lo necesita.
    from fastapi.middleware.cors import CORSMiddleware
    app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])


# ============================ Errores (siempre {"error": "..."} en español) ============================
_MENSAJES = {
    "missing": "falta este dato",
    "greater_than": "debe ser mayor que {gt}",
    "greater_than_equal": "debe ser mayor o igual a {ge}",
    "less_than": "debe ser menor que {lt}",
    "less_than_equal": "debe ser como máximo {le}",
    "string_too_long": "es demasiado largo (máximo {max_length} caracteres)",
    "too_long": "tiene demasiados elementos (máximo {max_length})",
    "string_pattern_mismatch": "tiene un formato inválido",
    "int_parsing": "debe ser un número entero",
    "float_parsing": "debe ser un número",
    "int_type": "debe ser un número entero",
    "float_type": "debe ser un número",
    "string_type": "debe ser texto",
    "list_type": "debe ser una lista",
    "literal_error": "no es un valor permitido",
    "json_invalid": "JSON inválido",
}


@app.exception_handler(ErrorApp)
async def _err_app(_r, e: ErrorApp):
    return JSONResponse({"error": e.msg}, status_code=e.status)


@app.exception_handler(StarletteHTTPException)
async def _err_http(_r, e: StarletteHTTPException):
    msg = "Ruta no encontrada" if e.status_code == 404 else str(e.detail)
    return JSONResponse({"error": msg}, status_code=e.status_code)


@app.exception_handler(RequestValidationError)
async def _err_val(_r, e: RequestValidationError):
    err = e.errors()[0] if e.errors() else {}
    campo = ".".join(str(x) for x in err.get("loc", [])[1:])
    plantilla = _MENSAJES.get(err.get("type", ""))
    detalle = plantilla.format(**(err.get("ctx") or {})) if plantilla else err.get("msg", "")
    return JSONResponse({"error": f"Dato inválido{(' en ' + campo) if campo else ''}: {detalle}"}, status_code=400)


# ============================ Rutas ============================
app.include_router(ventas.router)
app.include_router(catalogo.router)
app.include_router(cuentas.router)
app.include_router(cierre.router)
app.include_router(opciones.router)
app.include_router(recibos.router)
app.include_router(pagos.router)
app.include_router(pendientes.router)
app.include_router(sistema.router)


if demo.ACTIVO:
    @app.post("/api/demo/reiniciar", include_in_schema=False)
    def demo_reiniciar():
        demo.reiniciar()
        return {"ok": True}


@app.api_route("/api/{resto:path}", methods=["GET", "POST", "PUT", "DELETE"], include_in_schema=False)
def api_404(resto: str):
    raise ErrorApp(404, "Ruta no encontrada")


class _Web(StaticFiles):
    """Web de administración. StaticFiles responde 304 si el navegador ya tiene el archivo y bloquea
    rutas fuera de public/; "no-cache" hace que siempre revalide (así ve los cambios al actualizar)."""

    async def get_response(self, path, scope):
        r = await super().get_response(path, scope)
        r.headers["Cache-Control"] = "no-cache"
        return r


app.mount("/", _Web(directory=WEB_DIR, html=True), name="web")
