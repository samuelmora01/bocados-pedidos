"""Punto de entrada para Vercel (función Python): la API FastAPI en modo demo.

La base SQLite vive en /tmp (efímera) y se siembra con datos de ejemplo al arrancar.
"""
import os
import sys
from pathlib import Path

os.environ.setdefault("BOCADOS_DEMO", "1")
os.environ.setdefault("BOCADOS_DB", "/tmp/bocados-demo.db")
os.environ.setdefault("BOCADOS_SIN_RESPALDOS", "1")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))

from app.main import app  # noqa: E402,F401  (Vercel busca la variable "app")
