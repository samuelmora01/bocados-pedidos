"""Opciones al vender: sabores de helado del día, bolas por producto, frutas, salsas y toppings.

Las reglas están en data/opciones.json (editable). Los sabores disponibles se marcan cada día en la app.
"""
from __future__ import annotations

import json
import re
import unicodedata

from fastapi import APIRouter
from pydantic import BaseModel, Field

from . import db
from .comun import bad, eventos, rapido
from .db import ahora_iso, fecha_local, row, run

router = APIRouter(prefix="/api", tags=["Opciones (sabores, frutas, salsas)"])
ARCHIVO = db.DATA_DIR / "opciones.json"
_cache: dict = {"mtime": None, "datos": None}


def norm(s: str) -> str:
    s = "".join(c for c in unicodedata.normalize("NFD", str(s).lower()) if unicodedata.category(c) != "Mn")
    return re.sub(r"\s+", " ", s).strip()


def reglas() -> dict:
    if not ARCHIVO.exists():
        return {"catalogos": {}, "bolas": {}, "frutas": {}, "salsas": {}, "toppings": {}}
    m = ARCHIVO.stat().st_mtime
    if _cache["mtime"] != m:
        _cache.update(mtime=m, datos=json.loads(ARCHIVO.read_text(encoding="utf-8")))
    return _cache["datos"]


def opciones_por_producto(productos: list[dict]) -> dict[int, dict]:
    """{producto_id: {"bolas": n, "frutas": {...}, "salsas": max, "toppings": max}} solo para los que tienen opciones."""
    r = reglas()
    cat = r.get("catalogos", {})
    bolas = {norm(n): int(k) for k, nombres in r.get("bolas", {}).items() for n in nombres}
    frutas = {norm(n): v for n, v in r.get("frutas", {}).items()}
    salsas = {norm(n) for n in r.get("salsas", {}).get("productos", [])}
    toppings = {norm(n) for n in r.get("toppings", {}).get("productos", [])}
    con_nota = {norm(c) for c in r.get("solo_nota", {}).get("categorias", [])}
    out = {}
    for p in productos:
        n = norm(p["nombre"])
        o = {}
        if n in bolas:
            o["bolas"] = bolas[n]
        if n in frutas:
            f = frutas[n]
            o["frutas"] = {"opciones": cat.get(f.get("catalogo", "frutas"), []), "min": f.get("min", 1), "max": f.get("max", 1)}
        if n in salsas:
            o["salsas"] = r["salsas"].get("max", 2)
        if n in toppings:
            o["toppings"] = r["toppings"].get("max", 2)
        if norm(p.get("categoria", "")) in con_nota:
            o["nota"] = True
        if o:
            out[p["id"]] = o
    return out


def adiciones_por_producto(productos: list[dict]) -> dict[int, dict]:
    """Adiciones que piden detalle: {id: {"tipo": "sabor"}} o {id: {"tipo": "fruta", "opciones": [...]}}."""
    r = reglas()
    reglas_ad = {norm(n): v for n, v in r.get("adiciones", {}).items()}
    out = {}
    for p in productos:
        v = reglas_ad.get(norm(p["nombre"]))
        if v == "sabores":
            out[p["id"]] = {"tipo": "sabor"}
        elif v:
            out[p["id"]] = {"tipo": "fruta", "opciones": r.get("catalogos", {}).get(v, [])}
    return out


def sabores_de(fecha: str) -> list[str] | None:
    s = row("SELECT sabores FROM sabores_dia WHERE fecha = ?", fecha)
    return json.loads(s["sabores"]) if s else None


def datos_menu(productos: list[dict]) -> dict:
    r = reglas()
    cat = r.get("catalogos", {})
    ultimo = row("SELECT sabores FROM sabores_dia ORDER BY fecha DESC LIMIT 1")
    return {
        "opciones": opciones_por_producto(productos),
        "adiciones": adiciones_por_producto(productos),
        "catalogos": {"sabores": cat.get("sabores", []), "salsas": cat.get("salsas", []), "toppings": cat.get("toppings", [])},
        "sabores_hoy": sabores_de(fecha_local()),
        "sabores_ultimos": json.loads(ultimo["sabores"]) if ultimo else None,  # para proponer los de ayer
    }


class SaboresIn(BaseModel):
    sabores: list[str] = Field(max_length=60)


@router.get("/sabores", summary="Sabores de helado disponibles hoy")
def ver_sabores():
    return rapido({"fecha": fecha_local(), "sabores": sabores_de(fecha_local()), "catalogo": reglas().get("catalogos", {}).get("sabores", [])})


@router.put("/sabores", summary="Marcar los sabores de helado disponibles hoy")
def guardar_sabores(b: SaboresIn):
    catalogo = reglas().get("catalogos", {}).get("sabores", [])
    validos = [s for s in catalogo if s in set(b.sabores)]  # en el orden del catálogo
    if len(validos) != len(set(b.sabores)):
        bad("Hay sabores que no están en el catálogo")
    run("""INSERT INTO sabores_dia(fecha, sabores, actualizado) VALUES (?,?,?)
           ON CONFLICT(fecha) DO UPDATE SET sabores = excluded.sabores, actualizado = excluded.actualizado""",
        fecha_local(), json.dumps(validos, ensure_ascii=False), ahora_iso())
    eventos.emitir("catalogo")  # los celulares recargan el menú con los sabores de hoy
    return rapido({"fecha": fecha_local(), "sabores": validos})

