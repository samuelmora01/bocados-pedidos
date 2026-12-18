"""Respaldos automáticos de la base de datos.

- Una copia por día en data/respaldos/bocados_AAAA-MM-DD.db (se actualiza cada 3 horas
  y al apagar el servidor). Se guardan los últimos 30 días.
- Si en Ajustes se configura una "carpeta extra" (por ejemplo la carpeta de Google Drive
  u OneDrive del PC, o una USB), la copia del día también se deja ahí: así los datos
  quedan fuera del equipo sin instalar nada más.
- Usa la API de respaldo de SQLite: la copia es consistente aunque haya ventas entrando.
"""
from __future__ import annotations

import shutil
import sqlite3
import threading
from datetime import datetime
from pathlib import Path

from . import db

DIAS_A_GUARDAR = 30
INTERVALO_S = 3 * 3600


def carpeta() -> Path:
    return db.db_path().parent / "respaldos"


def crear_respaldo() -> Path:
    destino = carpeta()
    destino.mkdir(parents=True, exist_ok=True)
    final = destino / f"bocados_{db.fecha_local()}.db"
    tmp = final.with_suffix(".db.tmp")
    origen = sqlite3.connect(str(db.db_path()))
    try:
        copia = sqlite3.connect(str(tmp))
        try:
            origen.backup(copia)
        finally:
            copia.close()
    finally:
        origen.close()
    tmp.replace(final)  # reemplazo atómico: nunca queda un respaldo a medias
    _copiar_a_carpeta_extra(final)
    _limpiar(destino)
    return final


def _copiar_a_carpeta_extra(archivo: Path) -> None:
    extra = (db.get_config().get("carpeta_respaldo_extra") or "").strip()
    if not extra:
        return
    try:
        d = Path(extra).expanduser()
        d.mkdir(parents=True, exist_ok=True)
        shutil.copy2(archivo, d / archivo.name)
    except OSError as e:
        print(f"Aviso: no se pudo copiar el respaldo a {extra}: {e}", flush=True)


def _limpiar(d: Path) -> None:
    for viejo in sorted(d.glob("bocados_*.db"))[:-DIAS_A_GUARDAR]:
        viejo.unlink(missing_ok=True)


def listar() -> list[dict]:
    d = carpeta()
    if not d.exists():
        return []
    out = []
    for f in sorted(d.glob("bocados_*.db"), reverse=True):
        st = f.stat()
        out.append({"nombre": f.name, "kb": round(st.st_size / 1024),
                    "modificado": datetime.fromtimestamp(st.st_mtime, db.COL).isoformat(timespec="minutes")})
    return out


def archivo(nombre: str) -> Path | None:
    """Ruta segura de un respaldo por su nombre (no permite salir de la carpeta)."""
    if not nombre.startswith("bocados_") or not nombre.endswith(".db") or "/" in nombre or "\\" in nombre:
        return None
    f = carpeta() / nombre
    return f if f.is_file() else None


class Programador(threading.Thread):
    """Hilo en segundo plano que respalda al iniciar y luego cada INTERVALO_S."""

    def __init__(self):
        super().__init__(name="respaldos", daemon=True)
        self._parar = threading.Event()
        self.ultimo: str | None = None
        self.error: str | None = None

    def respaldar(self) -> None:
        try:
            crear_respaldo()
            self.ultimo = datetime.now(db.COL).isoformat(timespec="minutes")
            self.error = None
        except Exception as e:  # nunca debe tumbar el servidor
            self.error = str(e)
            print(f"Aviso: falló el respaldo automático: {e}", flush=True)

    def run(self) -> None:
        self.respaldar()
        while not self._parar.wait(INTERVALO_S):
            self.respaldar()

    def detener(self) -> None:
        self._parar.set()
        self.respaldar()  # copia final al apagar


programador: Programador | None = None
