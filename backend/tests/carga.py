"""Prueba de carga: varios celulares vendiendo a la vez contra un servidor real.

Ejecutar en el PC que será el servidor, con el servidor corriendo sobre una base de PRUEBA
(crea ventas de verdad):
    BOCADOS_DB=/tmp/prueba.db python -m uvicorn app.main:app --port 8000
    python tests/carga.py --url http://localhost:8000 --celulares 6 --ventas 60

Cada "celular" hace lo mismo que la app:
  - abre la carta y deja abierta la conexión de eventos en vivo,
  - por cada venta: un solo POST /api/ventas con su uid (el 5 % de las veces lo reenvía, como
    pasa con mala señal: no debe duplicarse),
  - de vez en cuando abre el "Resumen del día" (GET /api/ventas + /api/resumen).
Al final verifica que no haya ventas duplicadas, que cada celular haya recibido en vivo
todas las ventas de los demás y muestra los tiempos (p50/p95/máx).
"""
from __future__ import annotations

import argparse
import asyncio
import json
import random
import statistics
import time
import uuid

import httpx

META_P95_MS = 300  # en wifi de local, < 300 ms se siente inmediato al tocar


class Celular:
    def __init__(self, n: int):
        self.n = n
        self.recibidas: set[int] = set()
        self.latencias_evento: list[float] = []

    async def escuchar(self, c: httpx.AsyncClient, enviadas: dict[str, float], listo: asyncio.Event, fin: asyncio.Event):
        async with c.stream("GET", "/api/eventos", timeout=None) as r:
            evento = None
            async for linea in r.aiter_lines():
                if linea.startswith("event:"):
                    evento = linea[6:].strip()
                    if evento == "hola":
                        listo.set()
                elif linea.startswith("data:") and evento == "pedidos":
                    d = json.loads(linea[5:])
                    v = d.get("venta") or {}
                    if d.get("nuevo"):
                        self.recibidas.add(d["id"])
                        if v.get("uid") in enviadas:
                            self.latencias_evento.append((time.perf_counter() - enviadas[v["uid"]]) * 1000)
                if fin.is_set():
                    return


async def vender(c: httpx.AsyncClient, n_ventas: int, tiempos: dict[str, list[float]],
                 errores: list[str], enviadas: dict[str, float], ids: list[int]):
    async def medir(nombre, coro):
        t = time.perf_counter()
        r = await coro
        tiempos.setdefault(nombre, []).append((time.perf_counter() - t) * 1000)
        if r.status_code >= 400:
            errores.append(f"{nombre}: {r.status_code} {r.text[:120]}")
        return r

    menu = (await medir("menú", c.get("/api/menu"))).json()["productos"]
    for _ in range(n_ventas):
        uid = uuid.uuid4().hex
        body = {"uid": uid, "metodo_pago": random.choice(["Efectivo", "Nequi", "Daviplata"]),
                "items": [{"producto_id": random.choice(menu)["id"], "cantidad": random.randint(1, 3)} for _ in range(random.randint(1, 4))]}
        enviadas[uid] = time.perf_counter()
        v = (await medir("registrar venta", c.post("/api/ventas", json=body))).json()
        ids.append(v["id"])
        if random.random() < 0.05:  # reintento por mala señal: debe devolver la misma venta
            r = (await medir("reintento (mismo uid)", c.post("/api/ventas", json=body))).json()
            if r["id"] != v["id"]:
                errores.append(f"venta duplicada: {v['id']} y {r['id']}")
        if random.random() < 0.08:  # alguien abre el resumen del día
            await medir("abrir resumen del día", c.get("/api/ventas"))
            await medir("resumen (totales)", c.get("/api/resumen"))
        await asyncio.sleep(random.uniform(0.02, 0.08))


def pct(vals: list[float], q: float) -> float:
    s = sorted(vals)
    return s[min(len(s) - 1, int(round(q * (len(s) - 1))))]


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--celulares", type=int, default=6)
    ap.add_argument("--ventas", type=int, default=60, help="ventas por celular")
    a = ap.parse_args()

    tiempos: dict[str, list[float]] = {}
    errores: list[str] = []
    enviadas: dict[str, float] = {}
    ids: list[int] = []
    celulares = [Celular(i) for i in range(a.celulares)]
    fin = asyncio.Event()
    async with httpx.AsyncClient(base_url=a.url, timeout=30) as c:
        listos = [asyncio.Event() for _ in celulares]
        oyentes = [asyncio.create_task(cel.escuchar(c, enviadas, l, fin)) for cel, l in zip(celulares, listos)]
        await asyncio.wait_for(asyncio.gather(*(l.wait() for l in listos)), 10)
        t0 = time.perf_counter()
        await asyncio.gather(*(vender(c, a.ventas, tiempos, errores, enviadas, ids) for _ in celulares))
        total = time.perf_counter() - t0
        await asyncio.sleep(1.5)  # últimos eventos en camino
        fin.set()
        for o in oyentes:
            o.cancel()
        dia = (await c.get("/api/ventas")).json()["ventas"]

    n = sum(len(v) for v in tiempos.values())
    print(f"\n{a.celulares} celulares × {a.ventas} ventas = {len(set(ids))} ventas, {n} peticiones en {total:.1f}s ({n / total:.0f} peticiones/s)\n")
    print(f"{'operación':<24}{'p50 ms':>9}{'p95 ms':>9}{'máx ms':>9}")
    peor = 0.0
    for k, v in tiempos.items():
        p95 = pct(v, 0.95)
        peor = max(peor, p95)
        print(f"{k:<24}{statistics.median(v):>9.1f}{p95:>9.1f}{max(v):>9.1f}")
    lat = [x for cel in celulares for x in cel.latencias_evento]
    if lat:
        print(f"{'evento en vivo llega':<24}{statistics.median(lat):>9.1f}{pct(lat, 0.95):>9.1f}{max(lat):>9.1f}")
    unicas = set(ids)
    sin_recibir = [cel.n for cel in celulares if not unicas <= cel.recibidas]
    uids = [v["uid"] for v in dia if v["uid"]]
    print(f"\nVentas en el servidor: {len(dia)} (enviadas sin repetir: {len(unicas)}); uid repetidos: {len(uids) - len(set(uids))}")
    print(f"Celulares que no recibieron alguna venta en vivo: {sin_recibir or 'ninguno'}")
    print(f"Errores: {len(errores)}" + "".join(f"\n  - {e}" for e in errores[:5]))
    ok = not errores and peor <= META_P95_MS and not sin_recibir and len(uids) == len(set(uids)) == len(unicas)
    print(f"Resultado: {'APROBADO' if ok else 'REVISAR'} (meta p95 ≤ {META_P95_MS} ms; peor p95 = {peor:.0f} ms)")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    asyncio.run(main())
