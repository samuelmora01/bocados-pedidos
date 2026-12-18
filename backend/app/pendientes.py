"""Pendientes: lista de cosas que faltan (comprar, hacer, avisar…), como tareas con casilla.

Al marcar una como lista sale de la lista; las listas de los últimos días se pueden ver y desmarcar.
Se avisa en vivo (evento "pendientes") para que todos los celulares y la web vean la misma lista.
"""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter
from pydantic import BaseModel, Field

from .comun import eventos, no_encontrado, rapido, txt
from .db import ahora_iso, row, rows, run

router = APIRouter(prefix="/api", tags=["Pendientes"])


class PendienteIn(BaseModel):
    texto: str = Field(min_length=1, max_length=200)
    notas: str = Field("", max_length=300)


class CambioIn(BaseModel):
    hecho: Optional[bool] = None
    texto: Optional[str] = Field(None, min_length=1, max_length=200)
    notas: Optional[str] = Field(None, max_length=300)


@router.get("/pendientes", summary="Pendientes por hacer y los terminados de los últimos 3 días")
def listar():
    abiertos = rows("SELECT * FROM pendientes WHERE hecho = 0 ORDER BY id DESC")
    hechos = rows("SELECT * FROM pendientes WHERE hecho = 1 AND hecho_en >= datetime('now', '-3 days') ORDER BY hecho_en DESC LIMIT 50")
    return rapido({"pendientes": abiertos, "hechos": hechos})


@router.post("/pendientes", summary="Anotar un pendiente")
def crear(b: PendienteIn):
    pid = run("INSERT INTO pendientes(texto, notas, creado) VALUES (?,?,?)", txt(b.texto, 200), txt(b.notas, 300), ahora_iso()).lastrowid
    eventos.emitir("pendientes")
    return rapido(row("SELECT * FROM pendientes WHERE id = ?", pid))


@router.patch("/pendientes/{pid}", summary="Marcar como listo / desmarcar, o corregir el texto")
def cambiar(pid: int, b: CambioIn):
    row("SELECT id FROM pendientes WHERE id = ?", pid) or no_encontrado("Pendiente no encontrado")
    if b.hecho is not None:
        run("UPDATE pendientes SET hecho = ?, hecho_en = ? WHERE id = ?", 1 if b.hecho else 0, ahora_iso() if b.hecho else None, pid)
    if b.texto is not None:
        run("UPDATE pendientes SET texto = ? WHERE id = ?", txt(b.texto, 200), pid)
    if b.notas is not None:
        run("UPDATE pendientes SET notas = ? WHERE id = ?", txt(b.notas, 300), pid)
    eventos.emitir("pendientes")
    return rapido(row("SELECT * FROM pendientes WHERE id = ?", pid))


@router.delete("/pendientes/{pid}", summary="Borrar un pendiente")
def borrar(pid: int):
    run("DELETE FROM pendientes WHERE id = ?", pid)
    eventos.emitir("pendientes")
    return {"ok": True}
