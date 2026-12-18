"""Genera la carta de ejemplo (data/seed.json y data/opciones.json).

TODOS los datos son inventados (nombres, precios, costos y proveedores ficticios):
este repositorio es una versión pública de portafolio y no contiene datos reales de ningún negocio.

Uso:  python3 scripts/generar_semilla.py
"""
from __future__ import annotations

import json
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "data"

# (nombre, categoría, proveedor, presentación, unidad, precio de la presentación en COP)
INSUMOS = [
    ("Pan artesanal", "Panadería", "Panadería Aurora", 1, "und", 1400),
    ("Pan brioche", "Panadería", "Panadería Aurora", 1, "und", 1900),
    ("Cono de galleta", "Panadería", "Mayorista Central", 1, "und", 450),
    ("Oblea", "Panadería", "Mayorista Central", 1, "und", 380),
    ("Lechuga crespa", "Verduras", "Frutas y Verduras del Valle", 1000, "gr", 4200),
    ("Tomate chonto", "Verduras", "Frutas y Verduras del Valle", 1000, "gr", 3600),
    ("Cebolla caramelizada", "Verduras", "Frutas y Verduras del Valle", 1000, "gr", 6500),
    ("Maíz tierno", "Verduras", "Mayorista Central", 1000, "gr", 7800),
    ("Aguacate", "Verduras", "Frutas y Verduras del Valle", 1000, "gr", 9000),
    ("Pechuga de pollo", "Carnes", "Carnes La Pradera", 1000, "gr", 15500),
    ("Jamón de cerdo", "Carnes", "Carnes La Pradera", 1000, "gr", 18900),
    ("Tocineta", "Carnes", "Carnes La Pradera", 1000, "gr", 27000),
    ("Carne desmechada", "Carnes", "Carnes La Pradera", 1000, "gr", 32000),
    ("Queso mozzarella", "Lácteos", "Lácteos Monteverde", 1000, "gr", 22000),
    ("Queso doble crema", "Lácteos", "Lácteos Monteverde", 1000, "gr", 19500),
    ("Leche entera", "Lácteos", "Lácteos Monteverde", 1000, "gr", 3300),
    ("Crema de leche", "Lácteos", "Lácteos Monteverde", 1000, "gr", 14000),
    ("Yogur natural", "Lácteos", "Lácteos Monteverde", 1000, "gr", 7000),
    ("Mantequilla", "Lácteos", "Lácteos Monteverde", 500, "gr", 11500),
    ("Huevos", "Lácteos", "Granja Los Sauces", 30, "und", 15000),
    ("Helado de vainilla", "Helados", "Helados Nube", 4000, "gr", 28000),
    ("Helado de chocolate", "Helados", "Helados Nube", 4000, "gr", 29000),
    ("Helado de fresa", "Helados", "Helados Nube", 4000, "gr", 28000),
    ("Helado de arequipe", "Helados", "Helados Nube", 4000, "gr", 30000),
    ("Helado de maracuyá", "Helados", "Helados Nube", 4000, "gr", 28500),
    ("Fresa", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 8500),
    ("Banano", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 3200),
    ("Durazno en almíbar", "Frutas", "Mayorista Central", 820, "gr", 9800),
    ("Mora", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 7200),
    ("Maracuyá", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 6800),
    ("Limón", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 4500),
    ("Mango", "Frutas", "Frutas y Verduras del Valle", 1000, "gr", 5200),
    ("Harina de trigo", "Abarrotes", "Mayorista Central", 1000, "gr", 3100),
    ("Azúcar", "Abarrotes", "Mayorista Central", 1000, "gr", 3800),
    ("Sal", "Abarrotes", "Mayorista Central", 1000, "gr", 1200),
    ("Polvo de hornear", "Abarrotes", "Mayorista Central", 500, "gr", 9000),
    ("Esencia de vainilla", "Abarrotes", "Mayorista Central", 500, "gr", 12500),
    ("Salsa de chocolate", "Abarrotes", "Mayorista Central", 1000, "gr", 11000),
    ("Arequipe", "Abarrotes", "Mayorista Central", 1000, "gr", 10500),
    ("Lluvia de colores", "Abarrotes", "Mayorista Central", 500, "gr", 7500),
    ("Chips de chocolate", "Abarrotes", "Mayorista Central", 500, "gr", 21000),
    ("Café molido", "Bebidas", "Tostadora El Cerro", 500, "gr", 16000),
    ("Chocolate en polvo", "Bebidas", "Mayorista Central", 500, "gr", 12000),
    ("Salsa de la casa", "Abarrotes", "Mayorista Central", 1000, "gr", 8900),
    ("Papas chips", "Abarrotes", "Mayorista Central", 1, "und", 900),
    ("Hielo", "Otros", "Hielos del Norte", 1000, "gr", 600),
    ("Vaso y tapa", "Desechables", "Empaques Express", 1, "und", 520),
    ("Empaque sándwich", "Desechables", "Empaques Express", 1, "und", 430),
]

# (nombre, rendimiento, unidad, [(insumo, cantidad, unidad)])
PREPARACIONES = [
    ("Pollo desmechado", 800, "gr", [("Pechuga de pollo", 1000, "gr"), ("Cebolla caramelizada", 150, "gr"), ("Sal", 10, "gr")]),
    ("Masa de waffle", 12, "und", [("Leche entera", 500, "gr"), ("Huevos", 3, "und"), ("Esencia de vainilla", 30, "gr"),
                                    ("Mantequilla", 90, "gr"), ("Azúcar", 200, "gr"), ("Polvo de hornear", 5, "gr"), ("Harina de trigo", 600, "gr")]),
    ("Salsa de maíz dulce", 900, "gr", [("Maíz tierno", 500, "gr"), ("Crema de leche", 300, "gr"), ("Azúcar", 40, "gr")]),
    ("Masa de crepe", 10, "und", [("Leche entera", 500, "gr"), ("Huevos", 2, "und"), ("Harina de trigo", 250, "gr"), ("Mantequilla", 40, "gr")]),
]

MANO = ("Mano de obra", "min")
# categoría → [(nombre, precio, descripción, [(insumo|prep:..., cantidad, unidad)], mano de obra, empaque)]
def P(n, pr, d, lineas, mo=700, emp=430):
    return (n, pr, d, lineas, mo, emp)

CARTA = {
    "Sánduches": [
        P("Clásico de pollo", 16500, "Pan artesanal, lechuga, tomate, pollo desmechado y salsa de maíz.",
          [("Pan artesanal", 1, "und"), ("Lechuga crespa", 10, "gr"), ("Tomate chonto", 40, "gr"), ("prep:Pollo desmechado", 55, "gr"), ("prep:Salsa de maíz dulce", 40, "gr"), ("Queso mozzarella", 35, "gr")]),
        P("Jamón y queso", 14500, "Pan artesanal, jamón de cerdo y queso mozzarella gratinado.",
          [("Pan artesanal", 1, "und"), ("Jamón de cerdo", 50, "gr"), ("Queso mozzarella", 50, "gr"), ("Salsa de la casa", 15, "gr")]),
        P("Cubano", 19000, "Brioche, carne desmechada, tocineta, queso y cebolla caramelizada.",
          [("Pan brioche", 1, "und"), ("Carne desmechada", 60, "gr"), ("Tocineta", 20, "gr"), ("Queso doble crema", 40, "gr"), ("Cebolla caramelizada", 25, "gr")]),
        P("Veggie", 15500, "Pan artesanal, aguacate, tomate, lechuga y queso doble crema.",
          [("Pan artesanal", 1, "und"), ("Aguacate", 50, "gr"), ("Tomate chonto", 40, "gr"), ("Lechuga crespa", 15, "gr"), ("Queso doble crema", 40, "gr")]),
        P("Miel y mostaza", 17500, "Brioche, pollo, tocineta y salsa agridulce de la casa.",
          [("Pan brioche", 1, "und"), ("prep:Pollo desmechado", 55, "gr"), ("Tocineta", 15, "gr"), ("Salsa de la casa", 25, "gr")]),
    ],
    "Crepes": [
        P("Crepe de pollo", 21500, "Crepe salado con pollo desmechado, maíz y queso.",
          [("prep:Masa de crepe", 1, "und"), ("prep:Pollo desmechado", 70, "gr"), ("Queso mozzarella", 40, "gr"), ("prep:Salsa de maíz dulce", 40, "gr")]),
        P("Crepe de fresa", 15500, "Crepe dulce con fresas, arequipe y helado de vainilla.",
          [("prep:Masa de crepe", 1, "und"), ("Fresa", 60, "gr"), ("Arequipe", 25, "gr"), ("Helado de vainilla", 50, "gr")]),
        P("Crepe de durazno", 14500, "Crepe dulce con durazno, crema y salsa de chocolate.",
          [("prep:Masa de crepe", 1, "und"), ("Durazno en almíbar", 70, "gr"), ("Crema de leche", 30, "gr"), ("Salsa de chocolate", 20, "gr")]),
    ],
    "Copas de helado": [
        P("Copa Brisa", 13500, "Dos bolas de vainilla y fresa, fresas frescas y lluvia de colores.",
          [("Helado de vainilla", 70, "gr"), ("Helado de fresa", 70, "gr"), ("Fresa", 40, "gr"), ("Lluvia de colores", 8, "gr")]),
        P("Copa Volcán", 16000, "Helado de chocolate y arequipe, salsa de chocolate y chips.",
          [("Helado de chocolate", 80, "gr"), ("Helado de arequipe", 70, "gr"), ("Salsa de chocolate", 25, "gr"), ("Chips de chocolate", 10, "gr")], mo=900),
        P("Copa Tropical", 15500, "Helado de maracuyá, mango, banano y crema.",
          [("Helado de maracuyá", 90, "gr"), ("Mango", 50, "gr"), ("Banano", 50, "gr"), ("Crema de leche", 20, "gr")]),
        P("Banana split", 17500, "Banano, tres bolas de helado, salsa de chocolate y chips.",
          [("Banano", 120, "gr"), ("Helado de vainilla", 60, "gr"), ("Helado de chocolate", 60, "gr"), ("Helado de fresa", 60, "gr"), ("Salsa de chocolate", 25, "gr"), ("Chips de chocolate", 8, "gr")], mo=1000),
    ],
    "Helados infantiles": [
        P("Conito feliz", 7500, "Una bola de helado en cono con lluvia de colores.",
          [("Cono de galleta", 1, "und"), ("Helado de vainilla", 70, "gr"), ("Lluvia de colores", 5, "gr")], mo=300, emp=0),
        P("Osito de fresa", 9500, "Dos bolas de fresa y vainilla con galleta.",
          [("Helado de fresa", 70, "gr"), ("Helado de vainilla", 60, "gr"), ("Oblea", 2, "und")]),
    ],
    "Waffles": [
        P("Waffle clásico", 15500, "Waffle con helado de vainilla y salsa de chocolate.",
          [("prep:Masa de waffle", 1, "und"), ("Helado de vainilla", 70, "gr"), ("Salsa de chocolate", 25, "gr")]),
        P("Waffle de frutas", 16500, "Waffle con fresas, banano, crema y arequipe.",
          [("prep:Masa de waffle", 1, "und"), ("Fresa", 50, "gr"), ("Banano", 50, "gr"), ("Crema de leche", 20, "gr"), ("Arequipe", 20, "gr")]),
    ],
    "Malteadas": [
        P("Malteada de vainilla", 12500, "Helado de vainilla, leche y crema.",
          [("Helado de vainilla", 150, "gr"), ("Leche entera", 200, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Malteada de chocolate", 13000, "Helado de chocolate, leche y salsa de chocolate.",
          [("Helado de chocolate", 150, "gr"), ("Leche entera", 200, "gr"), ("Salsa de chocolate", 20, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Malteada de fresa", 13000, "Helado de fresa, fresas frescas y leche.",
          [("Helado de fresa", 150, "gr"), ("Fresa", 40, "gr"), ("Leche entera", 200, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
    ],
    "Bebidas": [
        P("Tinto", 2800, "Café de la casa.", [("Café molido", 12, "gr"), ("Vaso y tapa", 1, "und")], mo=200, emp=0),
        P("Capuchino", 7500, "Café con leche espumada.", [("Café molido", 14, "gr"), ("Leche entera", 150, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Chocolate caliente", 7000, "Chocolate con leche.", [("Chocolate en polvo", 25, "gr"), ("Leche entera", 200, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Agua embotellada", 3500, "Botella de 500 ml (se revende, sin receta).", [], mo=0, emp=0),
        P("Soda saborizada", 8500, "Soda con jarabe de frutas.", [("Hielo", 150, "gr"), ("Vaso y tapa", 1, "und"), ("Azúcar", 20, "gr")], emp=0),
    ],
    "Jugos": [
        P("Jugo de maracuyá", 6500, "En agua o en leche.", [("Maracuyá", 120, "gr"), ("Azúcar", 15, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Jugo de mora", 6500, "En agua o en leche.", [("Mora", 120, "gr"), ("Azúcar", 15, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Jugo de mango", 6500, "En agua o en leche.", [("Mango", 150, "gr"), ("Azúcar", 10, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Jugo de fresa", 6500, "En agua o en leche.", [("Fresa", 120, "gr"), ("Azúcar", 15, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
    ],
    "Limonadas": [
        P("Limonada natural", 7000, "Limón fresco y hielo.", [("Limón", 100, "gr"), ("Azúcar", 30, "gr"), ("Hielo", 150, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
        P("Limonada de mango", 8500, "Limón y mango maduro.", [("Limón", 80, "gr"), ("Mango", 80, "gr"), ("Azúcar", 20, "gr"), ("Vaso y tapa", 1, "und")], emp=0),
    ],
    "Antojos": [
        P("Cono sencillo", 4000, "Una bola de helado a elegir.", [("Cono de galleta", 1, "und"), ("Helado de vainilla", 70, "gr")], mo=250, emp=0),
        P("Cono doble", 6000, "Dos bolas de helado a elegir.", [("Cono de galleta", 1, "und"), ("Helado de vainilla", 140, "gr")], mo=350, emp=0),
        P("Brownie con helado", 12500, "Brownie tibio, helado y salsa de chocolate.", [("Helado de vainilla", 70, "gr"), ("Salsa de chocolate", 25, "gr"), ("Harina de trigo", 40, "gr")]),
        P("Oblea con arequipe", 6500, "Dos obleas con arequipe y queso.", [("Oblea", 2, "und"), ("Arequipe", 40, "gr"), ("Queso doble crema", 15, "gr")], emp=0),
    ],
    "Snacks": [
        P("Papas chips", 2800, "Bolsa individual.", [("Papas chips", 1, "und")], mo=0, emp=0),
        P("Galleta de avena", 2200, "Hecha en casa.", [("Harina de trigo", 30, "gr"), ("Mantequilla", 15, "gr"), ("Azúcar", 15, "gr")], mo=100, emp=0),
        P("Palito de queso", 1800, "Horneado, por unidad.", [("Queso doble crema", 25, "gr"), ("Harina de trigo", 20, "gr")], mo=100, emp=0),
    ],
    "Adiciones": [
        P("Bola de helado", 4200, "Una bola extra. Se elige el sabor.", [("Helado de vainilla", 70, "gr")], mo=100, emp=0),
        P("Fruta o verdura", 3800, "Porción de fruta o verdura fresca.", [("Fresa", 40, "gr")], mo=100, emp=0),
        P("Queso mozzarella extra", 2800, "Porción adicional.", [("Queso mozzarella", 30, "gr")], mo=0, emp=0),
        P("Tocineta extra", 5500, "Porción adicional.", [("Tocineta", 20, "gr")], mo=0, emp=0),
        P("Chantilly", 3500, "Crema batida.", [("Crema de leche", 40, "gr")], mo=100, emp=0),
        P("Topping", 2300, "Lluvia de colores, chips u otro.", [("Chips de chocolate", 8, "gr")], mo=0, emp=0),
        P("Salsa", 2300, "Chocolate o arequipe.", [("Salsa de chocolate", 20, "gr")], mo=0, emp=0),
    ],
}

OPCIONES = {
    "nota": "Opciones que se eligen al vender (sabores de helado, frutas, salsas y toppings). Datos de ejemplo.",
    "catalogos": {
        "sabores": ["Chocolate", "Fresa", "Vainilla", "Arequipe", "Maracuyá", "Mora", "Café", "Brownie", "Frutos rojos"],
        "frutas": ["Fresas", "Durazno", "Banano"],
        "frutas_copa": ["Fresa", "Banano", "Piña", "Papaya", "Kiwi", "Manzana", "Mango"],
        "salsas": ["Arequipe", "Mora", "Chocolate", "Leche condensada"],
        "toppings": ["Chips de chocolate", "Lluvia de colores", "Maní", "Coco", "Galleta triturada"],
    },
    "bolas": {"1": ["Conito feliz", "Cono sencillo", "Brownie con helado"], "2": ["Copa Brisa", "Osito de fresa", "Cono doble"], "3": ["Banana split"]},
    "frutas": {"Banana split": {"catalogo": "frutas", "min": 1, "max": 1}, "Copa Tropical": {"catalogo": "frutas_copa", "min": 1, "max": 3}},
    "salsas": {"max": 2, "productos": ["Banana split", "Copa Volcán", "Brownie con helado", "Cono sencillo", "Cono doble", "Waffle clásico"]},
    "toppings": {"max": 2, "productos": ["Banana split", "Brownie con helado", "Waffle clásico"]},
    "adiciones": {"Bola de helado": "sabores", "Fruta o verdura": "frutas_copa"},
    "solo_nota": {"_ayuda": "Productos de estas categorías piden solo una nota al venderlos (dedicatoria, hora de entrega…)", "categorias": ["Desayunos"]},
}


def main() -> None:
    ins_id = {n: i for i, (n, *_r) in enumerate(INSUMOS, 1)}
    insumos = [dict(id=i, nombre=n, tipo="ALIMENTO" if c not in ("Desechables", "Otros") else "OTRO", categoria=c, proveedor=pv,
                    presentacion=pr, unidad=u, precio_presentacion=precio) for i, (n, c, pv, pr, u, precio) in enumerate(INSUMOS, 1)]
    prep_id = {n: i for i, (n, *_r) in enumerate(PREPARACIONES, 1)}

    def lineas(lst):
        out = []
        for nombre, cant, unidad in lst:
            if nombre.startswith("prep:"):
                n = nombre[5:]
                out.append(dict(nombre=n, cantidad=float(cant), unidad=unidad, preparacion_id=prep_id[n]))
            else:
                out.append(dict(nombre=nombre, cantidad=float(cant), unidad=unidad or "gr", insumo_id=ins_id[nombre]))
        return out

    preps = [dict(id=i, nombre=n, rendimiento=float(r), unidad=u, lineas=lineas(ls)) for i, (n, r, u, ls) in enumerate(PREPARACIONES, 1)]
    productos, pid = [], 1
    for cat, items in CARTA.items():
        for n, precio, desc, ls, mo, emp in items:
            lin = lineas([x for x in ls if x[2] != ""])
            if mo:
                lin.append(dict(nombre="Mano de obra", cantidad=1.0, unidad="", costo_fijo=float(mo)))
            if emp:
                lin.append(dict(nombre="Empaque", cantidad=1.0, unidad="", costo_fijo=float(emp)))
            productos.append(dict(id=pid, nombre=n, categoria=cat, precio=precio, descripcion=desc, activo=True, lineas=lin))
            pid += 1
    seed = dict(origen="Datos de ejemplo inventados (no son datos reales).", insumos=insumos, preparaciones=preps,
                categorias=list(CARTA), productos=productos)
    DATA.mkdir(exist_ok=True)
    (DATA / "seed.json").write_text(json.dumps(seed, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    (DATA / "opciones.json").write_text(json.dumps(OPCIONES, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{len(insumos)} insumos, {len(preps)} preparaciones, {len(productos)} productos")


if __name__ == "__main__":
    main()
