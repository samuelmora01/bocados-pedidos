# Bocados · pedidos y cuentas para un negocio de sánduches y helados

🇪🇸 [Español](#español) · 🇬🇧 [English](#english)

> **Datos de ejemplo, no reales / Sample data, not real.** Esta es la versión pública del proyecto: la carta, los precios, costos, proveedores y nombres son inventados.
> This is the public portfolio version: menu, prices, costs, suppliers and names are all made up.

![Ventas del día](docs/capturas/01-ventas-escritorio.png)

---

## Español

### El problema
Un local pequeño de sánduches y helados llevaba las ventas, el cuadre de caja y los costos en hojas a mano y en Excel. Bocados lo reemplaza con:

- una **app Android** (Flutter) para registrar ventas en segundos, hecha para personas mayores y celulares de gama baja (modo sin conexión, cocina en tablet, escáner de recibos, pago de turnos);
- un **servidor FastAPI + SQLite** que corre en un PC viejo del local, sin servicios en la nube;
- una **web de administración** con ventas, cuentas, costos por receta (food cost), cierre de caja, gastos y descarga en Excel.

### Arquitectura

```
 Celulares (app Flutter) ──wifi──▶  PC del local: FastAPI + SQLite  ◀── navegador (administración)
            ▲                                │
            └──────── eventos en vivo (SSE) ─┘
```

| Pieza | Carpeta | Detalle |
|---|---|---|
| Servidor | [backend/](backend/) | FastAPI, `sqlite3` sin ORM (modo WAL), SSE para tiempo real, exportación a Excel con openpyxl, 28 pruebas con pytest |
| App de ventas | [app_pedidos/](app_pedidos/) | Flutter/Dart, cola de ventas sin conexión, descubrimiento automático del servidor en la red |
| Web de administración | [public/](public/) | HTML + JS + CSS sin frameworks ni paso de build |
| Datos de ejemplo | [data/](data/) y [scripts/generar_semilla.py](scripts/generar_semilla.py) | Carta, insumos y recetas ficticios |
| Demo en línea | [api/](api/), [vercel.json](vercel.json), [backend/app/demo.py](backend/app/demo.py) | API como función Python de Vercel |

**Stack:** Python 3.10+, FastAPI, SQLite, openpyxl · Flutter · JavaScript vanilla · pytest · Playwright (capturas).

### Capturas

| Cuentas | Carta y costos |
|---|---|
| ![Cuentas](docs/capturas/02-cuentas-escritorio.png) | ![Carta y costos](docs/capturas/03-carta-y-costos-escritorio.png) |

| Pendientes | Móvil |
|---|---|
| ![Pendientes](docs/capturas/04-pendientes-escritorio.png) | <img src="docs/capturas/05-ventas-movil.png" width="240"> <img src="docs/capturas/06-cuentas-movil.png" width="240"> |

### Cómo correrlo

```bash
cd backend
python -m venv .venv && source .venv/bin/activate     # Windows: .venv\Scripts\activate
pip install -r requirements.txt
python -m uvicorn app.main:app --port 8000            # abre http://localhost:8000
```

La primera vez crea `data/bocados.db` con la carta de ejemplo (`data/seed.json`). Para regenerar la carta: `python3 scripts/generar_semilla.py`. Pruebas: `cd backend && pip install -r requirements-dev.txt && python -m pytest -q`.
La app Flutter está en [app_pedidos/README.md](app_pedidos/README.md).

**Modo demo local** (datos de 2 semanas inventados, sin PIN, se reinicia cada 30 min):
`BOCADOS_DEMO=1 BOCADOS_DB=/tmp/demo.db python -m uvicorn app.main:app --app-dir backend --port 8000`

### Desplegar la demo gratis en Vercel
1. Publica este repositorio en GitHub (público).
2. En [vercel.com/new](https://vercel.com/new) importa el repositorio, plan **Hobby** (gratis). Framework: *Other*; no cambies comandos de build.
3. Pulsa **Deploy**. `vercel.json` sirve `public/` como sitio estático y redirige `/api/*` a la función `api/index.py` (FastAPI en modo demo).
4. Cómo funciona: en cada arranque en frío la función crea una SQLite en `/tmp`, la siembra con la carta y ~2 semanas de ventas ficticias relativas a la fecha de hoy, y se reinicia sola cada 30 min (`DEMO_TTL_MIN`) o con el botón "Restablecer ahora". Como el disco es efímero, los cambios de cada visitante no son permanentes y, si Vercel levanta varias instancias, cada una tiene su propia copia de los datos.

---

## English

### The problem
A small sandwich-and-ice-cream shop tracked sales, cash reconciliation and costs on paper and Excel. Bocados replaces that with an **Android app** (Flutter) for ringing up sales in seconds — offline queue, kitchen-display mode, receipt scanner, shift pay — a **FastAPI + SQLite server** running on an old PC at the shop (no cloud bills), and a **web admin** with sales, accounts, recipe-based food costing, daily cash closing, expenses and Excel export.

### Architecture

```
 Phones (Flutter app) ──wifi──▶  Shop PC: FastAPI + SQLite  ◀── browser (admin)
            ▲                              │
            └──────── live events (SSE) ───┘
```

**Stack:** Python 3.10+, FastAPI, plain `sqlite3` (WAL, no ORM), Server-Sent Events, openpyxl · Flutter/Dart · vanilla JS (no build step) · pytest (28 tests) · Playwright for screenshots.

### Run it

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python -m uvicorn app.main:app --port 8000     # http://localhost:8000
```

The first start creates `data/bocados.db` from the fictional menu in `data/seed.json` (regenerate it with `python3 scripts/generar_semilla.py`). Tests: `cd backend && pip install -r requirements-dev.txt && python -m pytest -q`.

### Free online demo (Vercel Hobby)
Import the public repo at [vercel.com/new](https://vercel.com/new) (framework *Other*, no build command) and deploy. `vercel.json` serves `public/` statically and rewrites `/api/*` to `api/index.py`, the FastAPI app in **demo mode**: SQLite in `/tmp`, seeded on cold start with the fictional menu and two weeks of generated sales, no login, auto-reset every 30 minutes (or via the "Restablecer ahora" button). Storage is ephemeral, so visitors' edits are temporary, and separate serverless instances keep separate copies.

> Sample data only. No real business data, credentials or addresses are included in this repository.
