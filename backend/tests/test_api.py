"""Pruebas funcionales de la API. Ejecutar desde backend/:  python -m pytest -q"""
import io
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient


@pytest.fixture()
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("BOCADOS_DB", str(tmp_path / "test.db"))
    from app.main import app
    with TestClient(app) as c:
        yield c


def producto(client, nombre):
    return next(p for p in client.get("/api/menu").json()["productos"] if p["nombre"] == nombre)


def vender(client, *items, metodo="Efectivo", **extra):
    """vender(client, ("Miel y mostaza", 2), ("Tinto", 1))"""
    body = {"metodo_pago": metodo, "items": [{"producto_id": producto(client, n)["id"], "cantidad": c} for n, c in items], **extra}
    r = client.post("/api/ventas", json=body)
    assert r.status_code == 200, r.text
    return r.json()


COSTOS = {"costo", "costo_unit"}


def sin_costos(obj):
    """Verifica recursivamente que una respuesta pública no tenga campos de costo."""
    if isinstance(obj, dict):
        assert not COSTOS & obj.keys(), f"respuesta pública con costos: {obj}"
        for v in obj.values():
            sin_costos(v)
    elif isinstance(obj, list):
        for v in obj:
            sin_costos(v)


# ---------------------------------------------------------------- Menú
def test_menu_tiene_la_carta_actual_sin_costos(client):
    m = client.get("/api/menu").json()
    assert m["categorias"][0] == "Sánduches"
    assert len(m["productos"]) == 50  # 44 de la carta + 6 desayunos
    assert producto(client, "Miel y mostaza")["precio"] == 17500
    assert m["mas_vendidos"] == []
    sin_costos(m)


def test_mas_vendidos_de_las_ultimas_semanas(client):
    vender(client, ("Tinto", 5))
    vender(client, ("Miel y mostaza", 2), ("Tinto", 1))
    mv = client.get("/api/menu").json()["mas_vendidos"]
    assert mv[:2] == [producto(client, "Tinto")["id"], producto(client, "Miel y mostaza")["id"]]


# ---------------------------------------------------------------- Registrar ventas
def test_registrar_venta_precio_del_servidor_y_sin_costos(client):
    miel = producto(client, "Miel y mostaza")
    v = client.post("/api/ventas", json={"metodo_pago": "Nequi", "items": [{"producto_id": miel["id"], "cantidad": 2, "precio_unit": 1}]}).json()
    assert v["numero"] == 1 and v["pagado"] is True and v["estado"] == "entregado"
    assert v["total"] == 35000  # ignora el precio que mande el celular
    sin_costos(v)
    assert vender(client, ("Miel y mostaza", 1))["numero"] == 2


def test_venta_idempotente_por_uid(client):
    body = {"metodo_pago": "Efectivo", "uid": "cel1-abc-0001", "items": [{"producto_id": producto(client, "Miel y mostaza")["id"]}]}
    a = client.post("/api/ventas", json=body).json()
    b = client.post("/api/ventas", json=body).json()  # reintento por mala señal
    assert a["id"] == b["id"]
    assert len(client.get("/api/ventas").json()["ventas"]) == 1


def test_reintentos_simultaneos_no_duplican_y_numeros_unicos(client):
    miel = producto(client, "Miel y mostaza")["id"]
    body = {"metodo_pago": "Efectivo", "uid": "mismo-uid-123", "items": [{"producto_id": miel}]}
    with ThreadPoolExecutor(8) as ex:
        ids = {r.json()["id"] for r in ex.map(lambda _: client.post("/api/ventas", json=body), range(8))}
        assert len(ids) == 1
        nums = [r.json()["numero"] for r in ex.map(lambda _: client.post("/api/ventas", json={"metodo_pago": "Nequi", "items": [{"producto_id": miel}]}), range(20))]
    assert sorted(nums) == list(range(2, 22))  # consecutivos, sin repetidos


def test_venta_hecha_sin_conexion_conserva_su_hora_y_dia(client):
    hace_dos_dias = datetime.now(timezone.utc) - timedelta(days=2)
    v = vender(client, ("Miel y mostaza", 1), uid="offline-0001", creado=hace_dos_dias.isoformat())
    assert v["fecha"] == (hace_dos_dias - timedelta(hours=5)).date().isoformat()
    assert client.get("/api/ventas").json()["ventas"] == []  # no aparece como de hoy
    futuro = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    assert vender(client, ("Miel y mostaza", 1), creado=futuro)["fecha"] == client.get("/api/config").json()["hoy"]  # reloj adelantado
    viejo = (datetime.now(timezone.utc) - timedelta(days=45)).isoformat()
    r = client.post("/api/ventas", json={"metodo_pago": "Efectivo", "creado": viejo, "items": [{"producto_id": 1}]})
    assert r.status_code == 400 and "30 días" in r.json()["error"]


def test_producto_borrado_mientras_estaba_sin_conexion(client):
    v = client.post("/api/ventas", json={"metodo_pago": "Efectivo", "items": [{"producto_id": 99999, "nombre": "Combo viejo", "precio_unit": 9000}]}).json()
    assert v["items"][0]["nombre"] == "Combo viejo" and v["total"] == 9000
    r = client.post("/api/ventas", json={"metodo_pago": "Efectivo", "items": [{"producto_id": 99999}]})
    assert r.status_code == 400 and "no existe" in r.json()["error"]


def test_validaciones_en_espanol(client):
    def err(body):
        r = client.post("/api/ventas", json=body)
        assert r.status_code == 400
        return r.json()["error"]

    assert err({"metodo_pago": "Efectivo", "items": []}) == "La venta no tiene productos"
    assert "mayor que 0" in err({"metodo_pago": "Efectivo", "items": [{"producto_id": 1, "cantidad": 0}]})
    assert "como máximo 999" in err({"metodo_pago": "Efectivo", "items": [{"producto_id": 1, "cantidad": 5000}]})
    assert "demasiados elementos" in err({"metodo_pago": "Efectivo", "items": [{"producto_id": 1}] * 101})
    assert "formato inválido" in err({"metodo_pago": "Efectivo", "uid": "x", "items": [{"producto_id": 1}]})
    assert err({"metodo_pago": "", "items": [{"producto_id": 1}]}) == "Elige el método de pago"
    assert err({"metodo_pago": "Efectivo", "recibido": 10, "items": [{"producto_id": 1}]}) == "El efectivo recibido es menor que el total"
    assert client.get("/api/ventas").json()["ventas"] == []  # nada a medias
    assert client.get("/api/ventas?fecha=2026-13-45").json()["error"] == "Fecha inválida"
    assert client.get("/api/no-existe").json()["error"] == "Ruta no encontrada"


# ---------------------------------------------------------------- Consultar y anular
def test_ventas_del_dia_mas_recientes_primero_y_sin_costos(client):
    a = vender(client, ("Miel y mostaza", 1))
    b = vender(client, ("Veggie", 1))
    d = client.get("/api/ventas").json()
    assert d["fecha"] == d["hoy"] and [v["id"] for v in d["ventas"]] == [b["id"], a["id"]]
    sin_costos(d)
    sin_costos(client.get(f"/api/ventas/{a['id']}").json())
    assert client.get("/api/ventas?fecha=2000-01-01").json()["ventas"] == []


def test_anular_hoy_si_y_dias_anteriores_solo_admin(client):
    from app import db
    v = vender(client, ("Miel y mostaza", 1))
    a = client.post(f"/api/ventas/{v['id']}/anular", json={"motivo": "se marcó doble"}).json()
    assert a["estado"] == "cancelado" and a["pagado"] is False
    assert client.post(f"/api/ventas/{v['id']}/anular", json={}).json()["error"] == "La venta ya estaba anulada"
    w = vender(client, ("Miel y mostaza", 1))
    db.run("UPDATE pedidos SET fecha = '2026-01-01' WHERE id = ?", w["id"])
    client.put("/api/config", json={"pin_admin": "1234"})
    assert client.post(f"/api/ventas/{w['id']}/anular", json={}).status_code == 401
    assert client.post(f"/api/ventas/{w['id']}/anular", json={}, headers={"X-Pin": "1234"}).status_code == 200
    assert client.post("/api/ventas/9999/anular", json={}).status_code == 404


# ---------------------------------------------------------------- Resumen del día (apuntes)
def test_resumen_del_dia_por_producto_metodo_y_hora(client):
    vender(client, ("Miel y mostaza", 2), ("Tinto", 1), metodo="Efectivo")
    vender(client, ("Miel y mostaza", 2), metodo="Nequi")
    x = vender(client, ("Veggie", 1))
    client.post(f"/api/ventas/{x['id']}/anular", json={})
    r = client.get("/api/resumen").json()
    sin_costos(r)
    assert r["ventas"] == 2 and r["total"] == 4 * 17500 + 2800 and r["unidades"] == 5
    miel = next(p for p in r["por_producto"] if p["nombre"] == "Miel y mostaza")
    assert miel["unidades"] == 4 and miel["total"] == 70000 and miel["precio_min"] == miel["precio_max"] == 17500
    assert {m["nombre"]: (m["ventas"], m["total"]) for m in r["por_metodo"]} == {"Efectivo": (1, 37800), "Nequi": (1, 35000)}
    assert r["anuladas"] == {"ventas": 1, "total": 15500}
    assert sum(h["total"] for h in r["por_hora"]) == r["total"] and 0 <= r["por_hora"][0]["hora"] <= 23
    assert r["comparacion"] == {"dia_anterior": 0, "semana_anterior": 0}
    assert r["por_categoria"][0]["nombre"] == "Sánduches"


# ---------------------------------------------------------------- Cuentas (administrador)
def test_reporte_caja_gastos_hora_y_comparacion(client):
    v = vender(client, ("Miel y mostaza", 2))
    client.post("/api/gastos", json={"concepto": "Fresas", "valor": 12000, "metodo_pago": "Efectivo"})
    hoy = client.get("/api/config").json()["hoy"]
    client.put(f"/api/caja/{hoy}", json={"base": 100000, "contado": 100000 + v["total"] - 12000})
    r = client.get("/api/reportes").json()
    assert r["resumen"]["ingresos"] == v["total"] and r["resumen"]["gastos"] == 12000 and r["resumen"]["unidades"] == 2
    assert r["caja"]["diferencia"] == 0
    assert r["por_hora"][0]["total"] == v["total"]
    assert r["anterior"]["ingresos"] == 0 and r["anterior"]["hasta"] < hoy
    assert r["productos"][0]["costo"] > 0  # el administrador sí ve costos


def test_reporte_avisa_ventas_de_productos_sin_receta(client):
    vender(client, ("Agua embotellada", 2), ("Miel y mostaza", 1))  # el agua no tiene receta
    r = client.get("/api/reportes").json()["resumen"]
    assert r["ventas_sin_costo"] == 7000


def test_excel_de_ventas(client):
    from openpyxl import load_workbook
    vender(client, ("Miel y mostaza", 2), ("Tinto", 1))
    vender(client, ("Miel y mostaza", 1), metodo="Nequi")
    x = vender(client, ("Veggie", 1), metodo="Nequi")
    client.post(f"/api/ventas/{x['id']}/anular", json={"motivo": "error"})
    client.post("/api/gastos", json={"concepto": "Pan", "valor": 20000})
    r = client.get("/api/exportar/ventas.xlsx")
    assert r.status_code == 200 and "spreadsheetml" in r.headers["content-type"]
    wb = load_workbook(io.BytesIO(r.content))
    assert wb.sheetnames == ["Resumen por día", "Ventas", "Detalle", "Por producto", "Por categoría", "Gastos"]
    fila = [c.value for c in wb["Resumen por día"][5]]
    assert fila[1] == 2 and fila[2] == 3 * 17500 + 2800 and fila[6] == 20000
    assert [wb["Ventas"].cell(row=r, column=10).value for r in range(2, 5)] == ["Cobrada", "Cobrada", "Anulada"]
    assert wb["Por producto"].cell(row=2, column=1).value == "Miel y mostaza" and wb["Por producto"].cell(row=2, column=3).value == 3
    assert wb["Por categoría"].cell(row=2, column=1).value == "Sánduches"
    assert client.get("/api/exportar/ventas.xlsx?desde=2024-01-01&hasta=2026-01-01").json()["error"].startswith("El periodo es muy largo")


def test_precio_insumo_recalcula_costo(client):
    cat = client.get("/api/catalogo").json()
    miel = next(p for p in cat["productos"] if p["nombre"] == "Miel y mostaza")
    linea = next(l for l in miel["lineas"] if l["insumo_id"])
    ins = next(i for i in cat["insumos"] if i["id"] == linea["insumo_id"])
    client.put(f"/api/insumos/{ins['id']}", json={**ins, "precio_presentacion": ins["precio_presentacion"] * 2})
    miel2 = next(p for p in client.get("/api/catalogo").json()["productos"] if p["nombre"] == "Miel y mostaza")
    assert miel2["costo"] == pytest.approx(miel["costo"] + linea["costo"])


def test_pin_protege_administracion_pero_no_las_ventas(client):
    client.put("/api/config", json={"pin_admin": "1234"})
    for ruta in ("/api/reportes", "/api/catalogo", "/api/exportar/ventas.xlsx", "/api/respaldos", "/api/config/admin"):
        assert client.get(ruta).status_code == 401, ruta
    assert client.get("/api/reportes", headers={"X-Pin": "1234"}).status_code == 200
    assert client.post("/api/login", json={"pin": "0000"}).status_code == 401
    assert client.get("/api/menu").status_code == 200 and client.get("/api/resumen").status_code == 200
    vender(client, ("Miel y mostaza", 1))
    assert "pin_admin" not in [c["clave"] for c in client.get("/api/respaldo", headers={"X-Pin": "1234"}).json()["config"]]


# ---------------------------------------------------------------- Sistema
def test_respaldos_automaticos(client, tmp_path):
    from app import respaldos
    vender(client, ("Miel y mostaza", 1))
    d = client.post("/api/respaldos").json()
    assert d["archivos"][0]["nombre"].startswith("bocados_") and d["archivos"][0]["kb"] > 0
    r = client.get(f"/api/respaldos/{d['archivos'][0]['nombre']}")
    assert r.status_code == 200 and r.content[:15] == b"SQLite format 3"
    assert client.get("/api/respaldos/..%2Ftest.db").status_code == 404
    for i in range(40):  # solo se guardan los últimos 30 días
        (respaldos.carpeta() / f"bocados_2025-01-{i:02d}.db").write_bytes(b"x")
    respaldos.crear_respaldo()
    assert len(list(respaldos.carpeta().glob("bocados_*.db"))) == 30
    extra = tmp_path / "drive"
    client.put("/api/config", json={"carpeta_respaldo_extra": str(extra)})
    client.post("/api/respaldos")
    assert list(extra.glob("bocados_*.db"))


def test_eventos_cola_con_tope_pide_resync():
    import asyncio
    from app.comun import Eventos
    e = Eventos()
    q = asyncio.Queue(maxsize=3)
    for i in range(5):
        e._poner(q, f"event: pedidos\ndata: {i}\n\n")
    msgs = [q.get_nowait() for _ in range(q.qsize())]
    assert msgs[0].startswith("event: resync")


def test_salud_config_y_web(client):
    s = client.get("/api/salud").json()
    assert s["ok"] and s["version"] and s["base_datos_kb"] > 0
    c = client.get("/api/config").json()
    assert c["version"] == s["version"] and isinstance(c["direcciones"], list)
    r = client.get("/")
    assert "<title>" in r.text and r.headers["cache-control"] == "no-cache"
    assert client.get("/app.js").status_code == 200
    assert client.get("/app.js", headers={"if-none-match": r.headers.get("etag", "x")}).status_code in (200, 304)
    assert client.get("/..%2F..%2Fbackend%2Fapp%2Fdb.py").status_code == 404


# ---------------------------------------------------------------- Cierre del día (cuadre de caja)
def test_cierre_del_dia_calcula_como_el_excel(client):
    v = vender(client, ("Miel y mostaza", 2))  # 35.000
    hoy = client.get("/api/config").json()["hoy"]
    c = client.get("/api/cierre").json()
    assert c["venta_dia"] == v["total"] and c["base"] == 150000 and c["confirmado"] is False
    body = {"base": 150000, "anchetas": 50000, "billetes": 70000, "monedas": 5000, "ahorro": 20000,
            "egresos": [{"grupo": "Costos", "concepto": "Mayorista Central", "valor": 12000},
                        {"grupo": "Gastos", "concepto": "Nomina Ana", "valor": 10000}], "confirmar": True}
    c = client.put(f"/api/cierre/{hoy}", json=body).json()
    # subtotal = 150.000 + 0 + 35.000 + 50.000 − 12.000 − 10.000 − 150.000 = 63.000 ; contado 75.000
    assert c["subtotal"] == 63000 and c["total_contados"] == 75000 and c["diferencia"] == 12000 and c["confirmado"]
    assert {e["concepto"] for e in c["egresos"]} == {"Mayorista Central", "Nomina Ana"}
    assert client.get("/api/reportes").json()["resumen"]["gastos"] == 22000  # los pagos entran a las cuentas
    vender(client, ("Miel y mostaza", 1))  # una venta después de confirmar no cambia el cierre
    assert client.get("/api/cierre").json()["venta_dia"] == v["total"]
    assert client.post(f"/api/cierre/{hoy}/reabrir").json()["venta_dia"] == v["total"] + 17500
    assert client.put("/api/cierre/2000-01-01", json={}).status_code in (200, 401)  # días viejos: con PIN si hay


def test_exportar_cuadre_con_formato_del_negocio(client):
    from openpyxl import load_workbook
    vender(client, ("Miel y mostaza", 2))
    r = client.get("/api/exportar/cuadre.xlsx")
    assert r.status_code == 200
    wb = load_workbook(io.BytesIO(r.content))
    assert len(wb.sheetnames) == 24 and wb.sheetnames[0] == "ENERO" and "VENTA PRODUCTOS" in wb.sheetnames[1]
    hoy = client.get("/api/config").json()["hoy"]
    mes = wb[wb.sheetnames[(int(hoy[5:7]) - 1) * 2]]
    etiquetas = [mes.cell(r, 1).value for r in range(1, mes.max_row + 1)]
    for e in ("BASE DIARIA", "Saldo Anterior", "Venta del Dia", "Anchetas", "TOTAL INGRESOS ", "TOTAL COSTOS", "TOTAL GASTOS", "SUBTOTAL", "DIFERENCIA", "AHORRO"):
        assert e in etiquetas
    fila_venta = etiquetas.index("Venta del Dia") + 1
    assert mes.cell(fila_venta, 2 + int(hoy[8:])).value == 35000


def test_sabores_del_dia_y_opciones_en_el_menu(client):
    m = client.get("/api/menu").json()
    zafiro, banana = producto(client, "Cono sencillo"), producto(client, "Banana split")
    o = {int(k): v for k, v in m["opciones"].items()}
    assert o[zafiro["id"]] == {"bolas": 1, "salsas": 2}
    assert o[banana["id"]]["bolas"] == 3 and o[banana["id"]]["toppings"] == 2
    assert o[producto(client, "Copa Tropical")["id"]]["frutas"]["max"] == 3
    assert m["sabores_hoy"] is None
    assert client.put("/api/sabores", json={"sabores": ["Vainilla", "Fresa"]}).json()["sabores"] == ["Fresa", "Vainilla"]
    assert client.get("/api/menu").json()["sabores_hoy"] == ["Fresa", "Vainilla"]
    assert client.put("/api/sabores", json={"sabores": ["Pistacho"]}).status_code == 400
    v = client.post("/api/ventas", json={"metodo_pago": "Efectivo", "items": [{"producto_id": zafiro["id"], "nota": "Sabores: Fresa · Salsas: Mora"}]}).json()
    assert v["items"][0]["nota"] == "Sabores: Fresa · Salsas: Mora"


def test_recibos_escaneados_no_se_duplican_y_entran_al_cierre(client):
    body = {"codigo": "https://factura.dian/abc?cufe=123", "formato": "QR_CODE", "proveedor": "Mayorista Central", "valor": 85000}
    r = client.post("/api/recibos", json=body).json()
    assert r["proveedor"] == "Mayorista Central"
    dup = client.post("/api/recibos", json=body)
    assert dup.status_code == 409 and "ya se registró" in dup.json()["error"]
    assert client.get("/api/recibos/verificar", params={"codigo": body["codigo"]}).json()["existe"] is True
    c = client.get("/api/cierre").json()
    assert any(e["concepto"] == "Mayorista Central" and e["valor"] == 85000 for e in c["egresos"])
    client.delete(f"/api/recibos/{r['id']}")
    assert client.get("/api/cierre").json()["egresos"] == []
    m = client.get("/api/menu").json()
    assert m["adiciones"][str(producto(client, "Bola de helado")["id"])] == {"tipo": "sabor"}


def test_editar_venta_agrega_productos_y_recalcula(client):
    v = vender(client, ("Miel y mostaza", 1))
    miel, tinto = producto(client, "Miel y mostaza"), producto(client, "Tinto")
    r = client.put(f"/api/ventas/{v['id']}", json={"notas": "Para llevar", "items": [{"producto_id": miel["id"], "cantidad": 2}, {"producto_id": tinto["id"], "cantidad": 1}]})
    assert r.status_code == 200, r.text
    e = r.json()
    assert e["notas"] == "Para llevar" and e["numero"] == v["numero"] and e["total"] == 2 * miel["precio"] + tinto["precio"] and len(e["items"]) == 2
    sin_costos(e)
    client.post(f"/api/ventas/{v['id']}/anular", json={})
    assert client.put(f"/api/ventas/{v['id']}", json={"items": [{"producto_id": miel["id"], "cantidad": 1}]}).status_code == 400


def test_pagos_y_turnos_entran_al_cierre_y_se_bloquean_al_cerrar(client):
    assert client.post("/api/pagos", json={"grupo": "Costos", "concepto": "Lácteos Monteverde", "valor": 30000}).status_code == 200
    t = client.post("/api/turnos", json={"nombre": "Ana", "entrada": "08:00", "salida": "14:30", "valor_hora": 8000}).json()
    assert t["horas"] == 6.5 and t["valor"] == 52000
    tn = client.get("/api/turnos").json()
    assert tn["valor_hora"]["Ana"] == 8000 and tn["nombres"][-1] == "Fabián" and tn["total"] == 52000
    e = client.put(f"/api/turnos/{t['id']}", json={"nombre": "Ana", "entrada": "08:00", "salida": "15:00", "valor_hora": 8000, "notas": "Cubrió almuerzo"}).json()
    assert e["valor"] == 56000 and e["notas"] == "Cubrió almuerzo"
    p = client.get("/api/pagos").json()
    assert p["total"] == 86000 and any(x["concepto"] == "Nomina Ana" and x["turno_id"] for x in p["pagos"])
    # Guardar el cierre sin "egresos" no borra los pagos
    f = p["fecha"]
    c = client.put(f"/api/cierre/{f}", json={"anchetas": 0, "confirmar": True}).json()
    assert c["total_costos"] == 30000 and c["total_gastos"] == 56000
    assert client.post("/api/pagos", json={"grupo": "Gastos", "concepto": "Varios", "valor": 1}).status_code == 400
    client.post(f"/api/cierre/{f}/reabrir")
    assert client.delete(f"/api/turnos/{t['id']}").status_code == 200
    assert client.get("/api/pagos").json()["total"] == 30000


def test_pendientes_y_desayunos(client):
    p = client.post("/api/pendientes", json={"texto": "Comprar leche", "notas": "2 bolsas"}).json()
    assert client.get("/api/pendientes").json()["pendientes"][0]["texto"] == "Comprar leche"
    client.patch(f"/api/pendientes/{p['id']}", json={"hecho": True})
    l = client.get("/api/pendientes").json()
    assert l["pendientes"] == [] and l["hechos"][0]["id"] == p["id"]
    m = client.get("/api/menu").json()
    assert m["categorias"][-1] == "Desayunos"
    d1 = producto(client, "Desayuno sorpresa #1")
    assert d1["precio"] == 52000 and m["opciones"][str(d1["id"])] == {"nota": True}


def test_clave_solo_desde_internet(client, monkeypatch):
    import base64
    monkeypatch.setenv("BOCADOS_CLAVE", "mango123")
    internet = {"cf-connecting-ip": "181.50.1.2"}
    assert client.get("/api/config").status_code == 200  # wifi del local: sin clave
    assert client.get("/api/config", headers=internet).status_code == 401
    r = client.get("/", headers=internet)
    assert r.status_code == 401 and "Basic" in r.headers["www-authenticate"]
    assert client.get("/api/config", headers={**internet, "X-Clave": "mango123"}).status_code == 200
    basic = "Basic " + base64.b64encode(b"bocados:mango123").decode()
    assert client.get("/", headers={**internet, "Authorization": basic}).status_code == 200
    assert client.get("/api/config", headers={**internet, "X-Clave": "otra"}).status_code == 401


# ---------------------------------------------------------------- Modo demo
def test_modo_demo_siembra_y_se_reinicia(tmp_path, monkeypatch):
    monkeypatch.setenv("BOCADOS_DB", str(tmp_path / "demo.db"))
    monkeypatch.setenv("BOCADOS_DEMO", "1")
    import importlib

    from app import demo, main, sistema
    importlib.reload(demo)
    importlib.reload(main)
    with TestClient(main.app) as c:
        assert c.get("/api/config").json()["demo"] is True
        assert c.get("/api/resumen").json()["ventas"] > 0
        c.post("/api/pendientes", json={"texto": "prueba"})
        assert c.post("/api/demo/reiniciar").json() == {"ok": True}
        assert all(p["texto"] != "prueba" for p in c.get("/api/pendientes").json().get("pendientes", c.get("/api/pendientes").json()) if isinstance(p, dict))
