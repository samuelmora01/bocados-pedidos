@echo off
REM Inicia el servidor de Bocados (Windows). Doble clic para ejecutar.
cd /d "%~dp0"
if not exist .venv (
  python -m venv .venv
  .venv\Scripts\pip install -q -r requirements.txt
)
if "%PORT%"=="" set PORT=8000
.venv\Scripts\python -m uvicorn app.main:app --host 0.0.0.0 --port %PORT% --workers 1 --log-level warning
pause
