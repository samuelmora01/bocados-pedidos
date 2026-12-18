#!/bin/sh
# Inicia el servidor de Bocados (Linux / Mac). Uso: ./iniciar.sh
cd "$(dirname "$0")"
[ -d .venv ] || { python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt; }
export PORT="${PORT:-8000}"
exec .venv/bin/python -m uvicorn app.main:app --host 0.0.0.0 --port "$PORT" --workers 1 --log-level warning
