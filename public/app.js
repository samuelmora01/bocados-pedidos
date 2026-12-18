/* Bocados — aplicación de pedidos y cuentas (vanilla JS, sin compilación) */
'use strict';

// ============ Utilidades ============
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const fmtCOP = new Intl.NumberFormat('es-CO', { style: 'currency', currency: 'COP', maximumFractionDigits: 0 });
const money = (n) => fmtCOP.format(Math.round(n || 0));
const pct = (n) => n == null || !isFinite(n) ? '—' : (n * 100).toFixed(0) + '%';
const numFmt = (n, d = 2) => Number(n || 0).toLocaleString('es-CO', { maximumFractionDigits: d });
const hora = (iso) => new Date(iso).toLocaleTimeString('es-CO', { hour: 'numeric', minute: '2-digit' });

function fechaHoy(offsetDias = 0) {
  const d = new Date(Date.now() - 5 * 3600e3 + offsetDias * 86400e3);
  return d.toISOString().slice(0, 10);
}
function fechaBonita(f) {
  const [y, m, d] = f.split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString('es-CO', { weekday: 'short', day: 'numeric', month: 'short' });
}

function toast(msg, error = false) {
  const t = $('#toast');
  t.textContent = msg; t.className = 'toast show' + (error ? ' error' : '');
  clearTimeout(toast._t); toast._t = setTimeout(() => t.className = 'toast', 2600);
}

const S = {
  cfg: null, menu: null, catalogo: null,
  pin: sessionStorage.getItem('bocados_pin') || '',
  periodo: 'hoy', desde: fechaHoy(), hasta: fechaHoy(),
  cartaTab: 'productos', cartaBusqueda: '', cartaCat: '',
};

async function api(method, url, body) {
  const res = await fetch(url, {
    method, headers: { 'Content-Type': 'application/json', 'X-Pin': S.pin },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401) { const e = new Error(data.error || 'PIN requerido'); e.auth = true; throw e; }
  if (!res.ok) throw new Error(data.error || 'Error ' + res.status);
  return data;
}
const tryApi = async (fn, okMsg) => {
  try { const r = await fn(); if (okMsg) toast(okMsg); return r; }
  catch (e) { if (e.auth) { pedirPin(); } else toast(e.message, true); throw e; }
};

// ============ Pesos con puntos de miles (85.000) en los campos ============
const fmtPesos = (n) => n === '' || n == null || isNaN(Number(n)) ? '' : String(Math.round(Number(n))).replace(/\B(?=(\d{3})+(?!\d))/g, '.');
const pesos = (v) => Number(String(v ?? '').replace(/\./g, '').replace(',', '.')) || 0;
document.addEventListener('input', (e) => {
  const el = e.target;
  if (!el.matches || !el.matches('input[data-pesos]')) return;
  const desdeFin = el.value.length - (el.selectionStart ?? el.value.length);
  const limpio = el.value.replace(/\D/g, '');
  el.value = limpio ? fmtPesos(limpio) : '';
  const pos = Math.max(0, el.value.length - desdeFin);
  try { el.setSelectionRange(pos, pos); } catch { /* algunos campos no permiten cursor */ }
});
/** Datos de un formulario; los campos de pesos se envían como número (sin puntos). */
function datosForm(form) {
  const f = Object.fromEntries(new FormData(form));
  form.querySelectorAll('input[data-pesos][name]').forEach(i => { f[i.name] = pesos(i.value); });
  return f;
}

// ============ Modal ============
function modal(html, { wide = false, onClose } = {}) {
  const root = $('#modal-root');
  root.innerHTML = `<div class="modal-back"><div class="modal ${wide ? 'wide' : ''}" role="dialog" aria-modal="true">${html}</div></div>`;
  const back = root.firstElementChild;
  back.addEventListener('click', (e) => { if (e.target === back) cerrarModal(); });
  modal._onClose = onClose;
  const first = back.querySelector('[autofocus]'); if (first) setTimeout(() => first.focus(), 30);
  return back.firstElementChild;
}
function cerrarModal() { $('#modal-root').innerHTML = ''; const f = modal._onClose; modal._onClose = null; f && f(); }
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && $('#modal-root').innerHTML) cerrarModal(); });

function pedirPin() {
  const m = modal(`
    <div class="modal-head"><h2>PIN de administrador</h2></div>
    <p class="muted">Esta sección muestra costos y dinero. Ingresa el PIN para continuar.</p>
    <form id="f-pin" class="stack"><input type="password" inputmode="numeric" name="pin" autofocus autocomplete="current-password" placeholder="PIN">
    <div class="modal-foot"><button type="button" class="btn" data-close>Cancelar</button><span class="spacer"></span><button class="btn primary">Entrar</button></div></form>`);
  $('[data-close]', m).onclick = () => { cerrarModal(); location.hash = '#/pedidos'; };
  $('#f-pin', m).onsubmit = async (e) => {
    e.preventDefault();
    const pin = e.target.pin.value;
    try { await api('POST', '/api/login', { pin }); S.pin = pin; sessionStorage.setItem('bocados_pin', pin); cerrarModal(); render(); }
    catch (err) { toast(err.message, true); }
  };
}

// ============ Datos ============
async function cargarMenu() { S.menu = await api('GET', '/api/menu'); }
async function cargarCatalogo() { S.catalogo = await tryApi(() => api('GET', '/api/catalogo')); return S.catalogo; }

// ============ Router ============
const vistas = {};
function render() {
  const [ruta, arg] = (location.hash.replace(/^#\/?/, '') || 'ventas').split('/');
  const fn = vistas[ruta] || vistas.ventas;
  $$('[data-tab]').forEach(a => a.classList.toggle('active', a.dataset.tab === (vistas[ruta] ? ruta : 'ventas')));
  Promise.resolve(fn(arg)).catch(e => { if (!e.auth) console.error(e); });
}
window.addEventListener('hashchange', () => { cerrarModal(); render(); });

// ============ Tiempo real ============
function conectarEventos() {
  const es = new EventSource('/api/eventos');
  let enVivo = false;
  es.addEventListener('hola', () => { enVivo = true; $('#conn').classList.add('on'); });
  es.onerror = () => $('#conn').classList.remove('on');
  // Por internet (túnel gratuito) los eventos en vivo no llegan: entonces se actualiza la pantalla cada 30 s
  setTimeout(() => {
    if (enVivo) return;
    $('#conn').classList.add('on');
    setInterval(() => { if (!document.hidden) refrescarSiVisible(['ventas', 'pendientes']); }, 30000);
  }, 10000);
  // Una venta nueva o anulada (por ejemplo desde un celular): se actualiza sin perder lo que se está anotando
  es.addEventListener('pedidos', () => { if (rutaActual() === 'ventas') actualizarDia(); else refrescarSiVisible(['cuentas']); });
  es.addEventListener('catalogo', async () => { await cargarMenu(); S.catalogo = null; refrescarSiVisible(['carta']); });
  es.addEventListener('cuentas', () => refrescarSiVisible(['cuentas']));
  es.addEventListener('pendientes', () => refrescarSiVisible(['pendientes']));
}
const rutaActual = () => (location.hash.replace(/^#\/?/, '') || 'ventas').split('/')[0];
function refrescarSiVisible(rutas) {
  if (rutas.includes(rutaActual()) && !$('#modal-root').innerHTML) render();
}
// =====================================================================
//  VENTAS — lo vendido en el día (las ventas se registran desde la app de los celulares)
// =====================================================================
const V = { fecha: null };
const horaDelDia = (h) => h === 0 ? '12 a. m.' : h < 12 ? `${h} a. m.` : h === 12 ? '12 p. m.' : `${h - 12} p. m.`;

vistas.ventas = async () => {
  if (!S.menu) await cargarMenu();
  $('#app').innerHTML = `
    <div class="page-head"><h1>Ventas</h1><input type="date" id="v-fecha" class="inline" style="width:auto;flex:0 0 auto" value="${V.fecha || fechaHoy()}" max="${fechaHoy()}" aria-label="Día">
      <span class="spacer"></span>
      <div class="kpi-mini"><span class="muted small">Vendido</span><b id="total-hoy">—</b><span class="muted small" id="n-hoy"></span></div></div>
    <p class="muted small">Las ventas se anotan desde la app de los celulares. Aquí se revisan, se editan o se anulan.</p>
    <div class="grid2">
      <div class="card"><h2>Ventas del día</h2><div id="lista-ventas"></div></div>
      <div class="card"><h2>Lo vendido, por producto</h2><div id="por-producto"></div></div>
    </div>`;
  $('#v-fecha').onchange = (e) => { V.fecha = e.target.value === fechaHoy() ? null : e.target.value; actualizarDia(); };
  await actualizarDia();
};

/** Lo vendido en el día: se llama también cuando llega una venta de un celular. */
async function actualizarDia() {
  if (!$('#lista-ventas')) return;
  const q = V.fecha ? '?fecha=' + V.fecha : '';
  const [dia, r] = await Promise.all([api('GET', '/api/ventas' + q), api('GET', '/api/resumen' + q)]);
  $('#total-hoy').textContent = money(r.total);
  $('#n-hoy').textContent = `${r.ventas} ${r.ventas === 1 ? 'venta' : 'ventas'} · ${numFmt(r.unidades)} productos`;
  const porCat = {};
  for (const p of r.por_producto) (porCat[p.categoria || 'Otros'] ||= []).push(p);
  const orden = S.menu.categorias;
  const cats = Object.keys(porCat).sort((a, b) => (orden.indexOf(a) + 1 || 999) - (orden.indexOf(b) + 1 || 999));
  $('#por-producto').innerHTML = r.por_producto.length ? `<div class="table-wrap"><table>
      <thead><tr><th>Producto</th><th class="num">Cantidad × precio</th><th class="num">Total</th></tr></thead><tbody>
      ${cats.map(c => {
        const ps = porCat[c].sort((a, b) => b.unidades - a.unidades);
        const sub = ps.reduce((s, p) => s + p.total, 0), und = ps.reduce((s, p) => s + p.unidades, 0);
        return `<tr class="group"><td>${esc(c)}</td><td class="num">${numFmt(und)} und.</td><td class="num">${money(sub)}</td></tr>` +
          ps.map(p => `<tr><td>${esc(p.nombre)}</td><td class="num muted">${numFmt(p.unidades)} × ${p.precio_min === p.precio_max ? money(p.precio_min) : 'varios precios'}</td><td class="num"><b>${money(p.total)}</b></td></tr>`).join('');
      }).join('')}
      </tbody></table></div>
      ${r.anuladas.ventas ? `<p class="muted small">Anuladas: ${r.anuladas.ventas} (${money(r.anuladas.total)}), no se cuentan.</p>` : ''}`
    : '<p class="muted">No hay ventas este día.</p>';
  const textoItem = (i) => i.nota && i.nota.startsWith('Adición') ? `+ ${esc(i.nombre)}` : `${numFmt(i.cantidad)} ${esc(i.nombre)}${i.nota ? ` <span class="muted small">(${esc(i.nota)})</span>` : ''}`;
  $('#lista-ventas').innerHTML = dia.ventas.length ? `<div class="table-wrap"><table>${dia.ventas.map(v => {
      const anulada = v.estado === 'cancelado';
      return `<tr style="${anulada ? 'opacity:.5;text-decoration:line-through' : ''}">
        <td style="white-space:nowrap"><b>#${v.numero}</b><div class="muted small">${hora(v.creado)}</div></td>
        <td>${v.items.map(textoItem).join(', ')}${v.notas ? `<div class="small nota-venta">Nota: ${esc(v.notas)}</div>` : ''}</td>
        <td class="num"><b>${money(v.total)}</b>${anulada ? '<div class="muted small">Anulada</div>' : ''}</td>
        <td style="white-space:nowrap;width:1%">${anulada ? '' : `<button class="btn ghost sm" data-editar="${v.id}" aria-label="Editar venta #${v.numero}">Editar</button><button class="btn ghost sm" data-anular="${v.id}" title="Anular venta" aria-label="Anular venta #${v.numero}">✕</button>`}</td></tr>`;
    }).join('')}</table></div>` : '<p class="muted">No hay ventas este día.</p>';
  $$('[data-anular]').forEach(b => b.onclick = async () => {
    const v = dia.ventas.find(x => x.id === Number(b.dataset.anular));
    if (!confirm(`¿Anular la venta #${v.numero} (${money(v.total)})? No se contará en las ventas del día.`)) return;
    await tryApi(() => api('POST', `/api/ventas/${v.id}/anular`, { motivo: 'Anulada desde la web' }), `Venta #${v.numero} anulada`);
    actualizarDia();
  });
  $$('[data-editar]').forEach(b => b.onclick = () => editarVenta(dia.ventas.find(x => x.id === Number(b.dataset.editar))));
}

/** Editar una venta ya registrada: cambiar cantidades, quitar o agregar productos. */
function editarVenta(v) {
  const items = v.items.map(i => ({ ...i }));
  const m = modal(`
    <div class="modal-head"><h2>Editar venta #${v.numero}</h2><span class="spacer"></span><button class="btn ghost sm" data-close aria-label="Cerrar">✕</button></div>
    <div id="ed-items"></div>
    <div class="row" style="margin-top:10px">
      <label class="field" style="flex:1 1 240px"><span>Agregar producto</span>
        <input list="ed-prods" id="ed-buscar" placeholder="Escribe el nombre…" autocomplete="off"></label>
      <datalist id="ed-prods">${S.menu.productos.map(p => `<option value="${esc(p.nombre)}">${money(p.precio)}</option>`).join('')}</datalist>
      <button class="btn" id="ed-agregar" style="align-self:end">Agregar</button>
    </div>
    <div class="totals"><span class="grand">Total</span><span class="grand num" id="ed-total"></span></div>
    <div class="modal-foot"><button class="btn" data-close>Cancelar</button><span class="spacer"></span><button class="btn ok" id="ed-guardar">Guardar cambios</button></div>`, { wide: true });
  const pintar = () => {
    $('#ed-items', m).innerHTML = items.length ? items.map((i, n) => `
      <div class="cart-line">
        <div><b>${esc(i.nombre)}</b>${i.nota ? `<div class="muted small">${esc(i.nota)}</div>` : ''}<div class="muted small">${money(i.precio_unit)} c/u</div></div>
        <div class="qty"><button class="btn sm icon-btn" data-menos="${n}" aria-label="Quitar uno">−</button><b>${numFmt(i.cantidad)}</b>
          <button class="btn sm icon-btn" data-mas="${n}" aria-label="Agregar uno">+</button></div>
      </div>`).join('') : '<p class="muted">Sin productos.</p>';
    $('#ed-total', m).textContent = money(items.reduce((s, i) => s + i.cantidad * i.precio_unit, 0));
    $$('[data-mas]', m).forEach(b => b.onclick = () => { items[b.dataset.mas].cantidad++; pintar(); });
    $$('[data-menos]', m).forEach(b => b.onclick = () => { const i = items[b.dataset.menos]; if (--i.cantidad <= 0) items.splice(b.dataset.menos, 1); pintar(); });
  };
  pintar();
  $$('[data-close]', m).forEach(b => b.onclick = cerrarModal);
  $('#ed-agregar', m).onclick = () => {
    const nombre = normal($('#ed-buscar', m).value.trim());
    const p = S.menu.productos.find(x => normal(x.nombre) === nombre) || S.menu.productos.find(x => normal(x.nombre).includes(nombre));
    if (!nombre || !p) { toast('Elige un producto de la lista', true); return; }
    const ex = items.find(i => i.producto_id === p.id && !i.nota);
    if (ex) ex.cantidad++; else items.push({ producto_id: p.id, nombre: p.nombre, categoria: p.categoria, cantidad: 1, precio_unit: p.precio, nota: '' });
    $('#ed-buscar', m).value = ''; pintar();
  };
  $('#ed-guardar', m).onclick = async () => {
    if (!items.length) { toast('La venta quedaría vacía: mejor anúlala', true); return; }
    await tryApi(() => api('PUT', `/api/ventas/${v.id}`, { items: items.map(i => ({ producto_id: i.producto_id, cantidad: i.cantidad, nombre: i.nombre, precio_unit: i.precio_unit, nota: i.nota || '' })) }),
      `Venta #${v.numero} actualizada`);
    cerrarModal(); actualizarDia();
  };
}

// =====================================================================
//  CUENTAS
// =====================================================================
const PERIODOS = {
  hoy: () => [fechaHoy(), fechaHoy()],
  ayer: () => [fechaHoy(-1), fechaHoy(-1)],
  semana: () => [fechaHoy(-6), fechaHoy()],
  mes: () => [fechaHoy().slice(0, 8) + '01', fechaHoy()],
  mes_ant: () => { const [y, m] = fechaHoy().split('-').map(Number); const d = new Date(Date.UTC(y, m - 1, 0)); return [d.toISOString().slice(0, 8) + '01', d.toISOString().slice(0, 10)]; },
};
const PERIODO_TXT = { hoy: 'Hoy', ayer: 'Ayer', semana: 'Últimos 7 días', mes: 'Este mes', mes_ant: 'Mes pasado', custom: 'Rango' };

/** "▲ 12% vs el día anterior ($ X)" en verde / "▼ 8% …" en rojo. */
function comparacion(actual, anterior, unDia) {
  const periodo = unDia ? 'el día anterior' : 'el periodo anterior';
  if (!anterior) return `<span class="muted">Sin ventas ${unDia ? 'el día anterior' : 'en el periodo anterior'}</span>`;
  const v = (actual - anterior) / anterior;
  return `<span class="${v >= 0 ? 'fc-ok' : 'fc-bad'}">${v >= 0 ? '▲' : '▼'} ${Math.abs(v * 100).toFixed(0)}%</span> vs ${periodo} (${money(anterior)})`;
}
function barras(lista, total) {
  const max = Math.max(...lista.map(x => x.valor), 1);
  return `<div class="bars">${lista.map(x => `<div class="bar-row"><span>${esc(x.nombre)}</span><div class="track"><div class="fill" style="width:${(x.valor / max * 100).toFixed(1)}%"></div></div><span class="num">${money(x.valor)} <span class="muted small">${total ? pct(x.valor / total) : ''}</span></span></div>`).join('') || '<p class="muted">Sin datos</p>'}</div>`;
}
const claseFC = (fc, obj) => fc == null ? '' : fc > obj + 0.07 ? 'fc-bad' : fc > obj ? 'fc-warn' : 'fc-ok';
const BADGE_CLASE = { 'Estrella': 'ok', 'Caballo de batalla': 'info', 'Rompecabezas': 'warn', 'Perro': 'bad' };

vistas.cuentas = async () => {
  if (S.periodo !== 'custom') [S.desde, S.hasta] = PERIODOS[S.periodo]();
  const r = await tryApi(() => api('GET', `/api/reportes?desde=${S.desde}&hasta=${S.hasta}`));
  const R = r.resumen;
  const cfgA = await api('GET', '/api/config/admin');
  const obj = Number(cfgA.food_cost_objetivo) || 0.33;
  const unDia = S.desde === S.hasta;
  $('#app').innerHTML = `
    <div class="page-head"><h1>Cuentas</h1><span class="spacer"></span>
      <a class="btn primary" href="/api/exportar/ventas.xlsx?desde=${S.desde}&hasta=${S.hasta}" id="excel" title="Resumen por día, ventas, detalle con costos, por producto y gastos">⬇ Descargar Excel</a>
      <a class="btn" href="/api/exportar/cuadre.xlsx?anio=${S.desde.slice(0, 4)}" id="excel-cuadre" title="Mismo formato del cuadre de caja: dos hojas por mes">⬇ Cuadre de caja ${S.desde.slice(0, 4)} (Excel)</a></div>
    <div class="chips" style="margin-bottom:8px">${Object.entries(PERIODO_TXT).map(([k, v]) => `<button class="chip ${S.periodo === k ? 'active' : ''}" data-p="${k}">${v}</button>`).join('')}</div>
    ${S.periodo === 'custom' ? `<div class="row" style="margin-bottom:10px;max-width:420px"><input type="date" id="desde" value="${S.desde}"><input type="date" id="hasta" value="${S.hasta}"></div>` : ''}
    <p class="muted small" style="margin:0 0 12px">${unDia ? fechaBonita(S.desde) : `${fechaBonita(S.desde)} – ${fechaBonita(S.hasta)}`}</p>
    ${R.pendientes ? `<div class="alert">Hay ${R.pendientes} pedido(s) sin cobrar por ${money(R.pendientes_valor)}. No se cuentan como venta hasta que se cobren.</div>` : ''}
    ${R.ventas_sin_costo ? `<div class="alert">${money(R.ventas_sin_costo)} de las ventas (${pct(R.ventas_sin_costo / (R.ventas_productos || 1))}) son de productos <b>sin receta</b>: su costo cuenta como $0, así que el costo y el food cost reales son mayores. Cárgales la receta en <a href="#/carta">Carta y costos</a>.</div>` : ''}

    <div class="kpis">
      <div class="kpi"><div class="label">Ingresos cobrados</div><div class="value">${money(R.ingresos)}</div><div class="sub">${R.pedidos} ${R.pedidos === 1 ? "venta" : "ventas"} · ticket ${money(R.ticket_promedio)}</div>
        <div class="sub" title="${fechaBonita(r.anterior.desde)}${r.anterior.desde === r.anterior.hasta ? '' : ' – ' + fechaBonita(r.anterior.hasta)}">${comparacion(R.ingresos, r.anterior.ingresos, unDia)}</div></div>
      <div class="kpi"><div class="label">Costo de lo vendido (recetas)</div><div class="value">${money(R.costo)}</div><div class="sub">Food cost <span class="${claseFC(R.food_cost, obj)}">${pct(R.food_cost)}</span> · meta ${pct(obj)}</div></div>
      <div class="kpi ${R.utilidad_bruta >= 0 ? 'good' : 'bad'}"><div class="label">Utilidad bruta</div><div class="value">${money(R.utilidad_bruta)}</div><div class="sub">Ventas netas − costo de recetas</div></div>
      <div class="kpi ${R.flujo_caja >= 0 ? 'good' : 'bad'}"><div class="label">Flujo de caja</div><div class="value">${money(R.flujo_caja)}</div><div class="sub">Ingresos − gastos (${money(R.gastos)})</div></div>
    </div>
    ${R.impuesto ? `<p class="muted small">Incluye impoconsumo por ${money(R.impuesto)} (ventas netas ${money(R.ventas_netas)}).</p>` : ''}
    ${R.domicilios ? `<p class="muted small">Domicilios cobrados: ${money(R.domicilios)} (incluidos en ingresos).</p>` : ''}

    <div class="grid2" style="margin-top:12px">
      ${unDia ? `<div class="card" id="caja"></div>` : ''}
      <div class="card"><h2>Ventas por hora</h2><p class="muted small" style="margin-top:-4px">Para saber a qué horas hay más movimiento${unDia ? '' : ' (suma del periodo)'}.</p>
        ${barras(r.por_hora.map(h => ({ nombre: `${horaDelDia(h.hora)} (${h.ventas})`, valor: h.total })), R.ingresos)}</div>
      <div class="card"><h2>Ventas por categoría</h2>${barras(r.por_categoria, R.ventas_productos + R.descuentos)}</div>
      <div class="card"><h2>Gastos</h2>
        <form id="f-gasto" class="stack">
          <div class="row"><label class="field"><span>Concepto</span><input type="text" name="concepto" required placeholder="Ej: Fresas, gas, domiciliario"></label>
            <label class="field" style="flex:0 1 130px"><span>Valor</span><input type="text" inputmode="numeric" data-pesos name="valor" required></label></div>
          <div class="row"><label class="field"><span>Categoría</span><select name="categoria">${S.cfg.categorias_gasto.map(x => `<option>${esc(x)}</option>`).join('')}</select></label>
            <label class="field"><span>Fecha</span><input type="date" name="fecha" value="${unDia ? S.desde : fechaHoy()}"></label></div>
          <button class="btn primary">Registrar gasto</button>
        </form>
        <div class="table-wrap" style="margin-top:10px"><table>${r.gastos.map(g => `<tr><td><b>${esc(g.concepto)}</b><div class="muted small">${esc(g.categoria)}${unDia ? '' : ' · ' + fechaBonita(g.fecha)}</div></td><td class="num">${money(g.valor)}</td><td style="width:40px"><button class="btn ghost sm" data-del-gasto="${g.id}" aria-label="Eliminar gasto">✕</button></td></tr>`).join('') || '<tr><td class="muted">Sin gastos registrados</td></tr>'}</table></div>
        ${r.gastos_por_categoria.length > 1 ? `<h3 style="margin-top:12px">Por categoría</h3>${barras(r.gastos_por_categoria, R.gastos)}` : ''}
      </div>
    </div>

    <div class="card" style="margin-top:12px"><h2>Productos vendidos</h2>
      <p class="muted small" style="margin-top:-4px">Clasificación de ingeniería de menú: <b>Estrella</b> (se vende mucho y deja buen margen: mantener), <b>Caballo de batalla</b> (se vende mucho, margen bajo: subir precio o bajar costo), <b>Rompecabezas</b> (buen margen, poca venta: promocionar), <b>Perro</b> (poca venta y poco margen: replantear o sacar).</p>
      <div class="table-wrap"><table><thead><tr><th>Producto</th><th class="num">Unid.</th><th class="num">Ventas</th><th class="num">Costo</th><th class="num">Margen</th><th>Clase</th></tr></thead><tbody>
      ${r.productos.map(p => `<tr><td>${esc(p.nombre)}<div class="muted small">${esc(p.categoria)}</div></td><td class="num">${numFmt(p.unidades)}</td><td class="num">${money(p.ventas)}</td><td class="num">${money(p.costo)}</td><td class="num ${p.margen < 0 ? 'fc-bad' : ''}">${money(p.margen)}</td><td><span class="badge ${BADGE_CLASE[p.clase]}">${p.clase}</span></td></tr>`).join('') || '<tr><td colspan="6" class="muted">Sin ventas en el periodo</td></tr>'}
      </tbody></table></div></div>

    ${!unDia && r.por_dia.length ? `<div class="card" style="margin-top:12px"><h2>Día a día</h2><div class="table-wrap"><table><thead><tr><th>Día</th><th class="num">Pedidos</th><th class="num">Ingresos</th><th class="num">Costo recetas</th><th class="num">Gastos</th></tr></thead><tbody>
      ${r.por_dia.map(d => `<tr><td>${fechaBonita(d.fecha)}</td><td class="num">${d.pedidos}</td><td class="num">${money(d.ventas)}</td><td class="num">${money(d.costo)}</td><td class="num">${money(d.gastos || 0)}</td></tr>`).join('')}
      </tbody></table></div></div>` : ''}
    ${R.cancelados ? `<p class="muted small">Pedidos cancelados: ${R.cancelados} (${money(R.cancelados_valor)}).</p>` : ''}`;

  $$('[data-p]').forEach(b => b.onclick = () => { S.periodo = b.dataset.p; render(); });
  const d1 = $('#desde'), d2 = $('#hasta');
  if (d1) d1.onchange = d2.onchange = () => { S.desde = d1.value; S.hasta = d2.value < d1.value ? d1.value : d2.value; render(); };
  $('#excel-cuadre').onclick = async (e) => {
    e.preventDefault();
    const b = e.currentTarget, t = b.textContent; b.textContent = 'Generando…';
    await descargar(b.href, `Cuadre caja ${S.desde.slice(0, 4)}.xlsx`);
    b.textContent = t;
  };
  $('#excel').onclick = async (e) => {
    e.preventDefault();
    const b = e.currentTarget; b.textContent = 'Generando…';
    await descargar(b.href, `ventas_${S.desde}${S.desde === S.hasta ? '' : '_al_' + S.hasta}.xlsx`);
    b.textContent = '⬇ Descargar Excel';
  };
  $('#f-gasto').onsubmit = async (e) => {
    e.preventDefault();
    const f = datosForm(e.target);
    await tryApi(() => api('POST', '/api/gastos', f), 'Gasto registrado'); render();
  };
  $$('[data-del-gasto]').forEach(b => b.onclick = async () => { if (confirm('¿Eliminar este gasto?')) { await tryApi(() => api('DELETE', '/api/gastos/' + b.dataset.delGasto)); render(); } });
  if (unDia) pintarCaja();
};

async function pintarCaja() {
  // El cierre del día (cuadre de caja) se hace en la app de los celulares: Informes → Cierre del día
  const el = $('#caja');
  const c = await api('GET', `/api/cierre?fecha=${S.desde}`);
  const filas = [
    ['Saldo del día anterior', c.saldo_anterior], ['Ventas del día', c.venta_dia], ['Anchetas', c.anchetas],
    ['Otros ingresos', c.ventas_aliadas + c.prestamos + c.anticipos + c.otros_ingresos],
    ['− Pagos a proveedores', c.total_costos], ['− Gastos y nómina', c.total_gastos],
  ].filter(([, v]) => v);
  el.innerHTML = `<h2>Caja del día ${c.confirmado ? '<span class="badge ok">Cerrado</span>' : '<span class="badge warn">Sin cerrar</span>'}</h2>
    <table>
      ${filas.map(([a, v]) => `<tr><td>${a}</td><td class="num">${money(v)}</td></tr>`).join('')}
      <tr><td><b>Queda del día</b></td><td class="num"><b>${money(c.subtotal)}</b></td></tr>
    </table>
    ${c.egresos.length ? `<details style="margin-top:8px"><summary class="small">Pagos del día (${c.egresos.length})</summary><table>${c.egresos.map(e => `<tr><td>${esc(e.concepto)} <span class="muted small">${e.grupo === 'Costos' ? 'proveedor' : 'gasto'}</span></td><td class="num">${money(e.valor)}</td></tr>`).join('')}</table></details>` : ''}
    <p class="muted small">El cierre se hace en la app: <b>Informes → Cierre del día</b>. Base del día: ${money(c.base)}.</p>`;
}

async function descargar(url, nombre) {
  const res = await fetch(url, { headers: { 'X-Pin': S.pin } });
  if (!res.ok) { toast('No se pudo descargar', true); return; }
  const blob = await res.blob();
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = nombre; a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

// =====================================================================
//  CARTA Y COSTOS
// =====================================================================
vistas.carta = async () => {
  const cat = S.catalogo || await cargarCatalogo();
  const cfgA = await api('GET', '/api/config/admin');
  const obj = Number(cfgA.food_cost_objetivo) || 0.33;
  const app = $('#app');
  app.innerHTML = `
    <div class="page-head"><h1>Carta y costos</h1><span class="spacer"></span>
      <div class="seg">${[['productos', 'Productos'], ['insumos', 'Insumos'], ['preparaciones', 'Preparaciones']].map(([k, v]) => `<button data-ct="${k}" class="${S.cartaTab === k ? 'active' : ''}">${v}</button>`).join('')}</div></div>
    <div id="carta-body"></div>`;
  $$('[data-ct]').forEach(b => b.onclick = () => { S.cartaTab = b.dataset.ct; S.cartaBusqueda = ''; render(); });
  ({ productos: cartaProductos, insumos: cartaInsumos, preparaciones: cartaPreps })[S.cartaTab](cat, obj);
};

const normal = (s) => String(s || '').toLowerCase().normalize('NFD').replace(/\p{M}/gu, '');

function cartaProductos(cat, obj) {
  const body = $('#carta-body');
  const activos = cat.productos.filter(p => p.activo);
  const perdida = activos.filter(p => p.margen < 0);
  const altos = activos.filter(p => !p.sin_receta && p.margen >= 0 && p.food_cost > obj + 0.07);
  const sinReceta = activos.filter(p => p.sin_receta);
  body.innerHTML = `
    ${sinReceta.length ? `<div class="alert info">${sinReceta.length} producto(s) de la carta no tienen receta, así que no se conoce su costo: ${sinReceta.map(p => esc(p.nombre)).join(', ')}. Ábrelos y agrega sus ingredientes.</div>` : ''}
    ${perdida.length ? `<div class="alert bad">${perdida.length} producto(s) se venden por debajo de su costo: ${perdida.map(p => esc(p.nombre)).join(', ')}.</div>` : ''}
    ${altos.length ? `<div class="alert">${altos.length} producto(s) con food cost mayor a ${pct(obj + 0.07)} (meta ${pct(obj)}). </div>` : ''}
    <div class="row" style="margin-bottom:10px">
      <input type="search" id="buscar" placeholder="Buscar producto…" value="${esc(S.cartaBusqueda)}">
      <select id="fcat" style="flex:0 1 220px"><option value="">Todas las categorías</option>${cat.categorias.map(c => `<option ${S.cartaCat === c.nombre ? 'selected' : ''}>${esc(c.nombre)}</option>`).join('')}</select>
      <button class="btn primary" id="nuevo-prod" style="flex:0 0 auto">+ Producto</button>
    </div>
    <div class="card"><div class="table-wrap"><table>
      <thead><tr><th>Producto</th><th class="num">Precio venta</th><th class="num">Costo</th><th class="num">Margen</th><th class="num">Food cost</th><th>En carta</th></tr></thead>
      <tbody id="tprod"></tbody></table></div>
      <p class="muted small">Food cost = costo de ingredientes ÷ precio de venta. Meta: ${pct(obj)} (cámbiala en Ajustes). Puedes cambiar el precio directamente en la tabla.</p>
    </div>`;
  const pintar = () => {
    const q = normal(S.cartaBusqueda);
    const lista = cat.productos.filter(p => (!S.cartaCat || p.categoria === S.cartaCat) && (!q || normal(p.nombre).includes(q)));
    let html = '', grupo = null;
    for (const p of lista) {
      if (p.categoria !== grupo) { grupo = p.categoria; html += `<tr class="group"><td colspan="6">${esc(grupo)}</td></tr>`; }
      html += `<tr class="click" data-edit="${p.id}" style="${p.activo ? '' : 'opacity:.55'}">
        <td><b>${esc(p.nombre)}</b></td>
        <td class="num"><input class="inline" type="text" inputmode="numeric" data-pesos data-precio="${p.id}" value="${fmtPesos(p.precio)}"></td>
        ${p.sin_receta ? `<td class="num" colspan="3"><span class="badge info">Sin receta: costo desconocido</span></td>` : `
        <td class="num">${money(p.costo)}</td>
        <td class="num ${p.margen < 0 ? 'fc-bad' : ''}">${money(p.margen)}</td>
        <td class="num ${claseFC(p.food_cost, obj)}">${pct(p.food_cost)}</td>
`}
        <td><input type="checkbox" data-activo="${p.id}" ${p.activo ? 'checked' : ''} aria-label="En carta"></td></tr>`;
    }
    $('#tprod').innerHTML = html || '<tr><td colspan="6" class="muted">Sin productos</td></tr>';
    $$('#tprod [data-edit]').forEach(tr => tr.onclick = (e) => { if (e.target.closest('input')) return; editarProducto(cat.productos.find(p => p.id === Number(tr.dataset.edit)), cat, obj); });
    $$('#tprod [data-precio]').forEach(inp => inp.onchange = async () => {
      const p = cat.productos.find(x => x.id === Number(inp.dataset.precio));
      await tryApi(() => api('PUT', '/api/productos/' + p.id, { ...p, precio: pesos(inp.value), lineas: undefined }), 'Precio actualizado');
      S.catalogo = null; render();
    });
    $$('#tprod [data-activo]').forEach(inp => inp.onchange = async () => {
      const p = cat.productos.find(x => x.id === Number(inp.dataset.activo));
      await tryApi(() => api('PUT', '/api/productos/' + p.id, { ...p, activo: inp.checked, lineas: undefined }), inp.checked ? 'Producto visible en la carta' : 'Producto oculto de la carta');
      S.catalogo = null; render();
    });
  };
  $('#buscar').oninput = (e) => { S.cartaBusqueda = e.target.value; pintar(); };
  $('#fcat').onchange = (e) => { S.cartaCat = e.target.value; pintar(); };
  $('#nuevo-prod').onclick = () => editarProducto({ nombre: '', categoria: S.cartaCat || '', precio: 0, descripcion: '', activo: true, lineas: [] }, cat, obj);
  pintar();
}

// --- Editor de receta (compartido por productos y preparaciones) ---
function costoLineaCliente(l, cat) {
  if (l.insumo_id) { const i = cat.insumos.find(x => x.id === Number(l.insumo_id)); return i ? l.cantidad * i.costo_unidad : 0; }
  if (l.preparacion_id) { const p = cat.preparaciones.find(x => x.id === Number(l.preparacion_id)); return p ? l.cantidad * p.costo_unidad : 0; }
  return Number(l.costo_fijo) || 0;
}
function editorReceta(cont, lineas, cat, onChange, excluirPrep) {
  const tipoDe = (l) => l._tipo || (l.insumo_id ? 'insumo' : l.preparacion_id ? 'prep' : 'fijo');
  const pintar = () => {
    cont.innerHTML = `<div class="table-wrap"><table class="recipe">
      <thead><tr><th class="c-tipo">Tipo</th><th>Ingrediente</th><th class="c-cant">Cantidad</th><th class="c-uni">Unidad</th><th class="num">Costo</th><th></th></tr></thead><tbody>
      ${lineas.map((l, n) => { const t = tipoDe(l); return `<tr data-n="${n}">
        <td><select data-f="tipo"><option value="insumo" ${t === 'insumo' ? 'selected' : ''}>Insumo</option><option value="prep" ${t === 'prep' ? 'selected' : ''}>Preparación</option><option value="fijo" ${t === 'fijo' ? 'selected' : ''}>Costo fijo</option></select></td>
        <td>${t === 'insumo' ? `<input list="dl-insumos" data-f="insumo" value="${esc(cat.insumos.find(i => i.id === Number(l.insumo_id))?.nombre || '')}" placeholder="Buscar insumo">`
          : t === 'prep' ? `<select data-f="prep"><option value="">Elegir…</option>${cat.preparaciones.filter(p => p.id !== excluirPrep).map(p => `<option value="${p.id}" ${p.id === Number(l.preparacion_id) ? 'selected' : ''}>${esc(p.nombre)}</option>`).join('')}</select>`
          : `<input data-f="nombre" value="${esc(l.nombre)}" placeholder="Mano de obra, empaque…">`}
          ${t !== 'fijo' && l.nombre ? `<div class="muted small">${esc(l.nombre)}</div>` : ''}</td>
        <td>${t === 'fijo' ? `<input type="number" step="any" data-f="costo_fijo" value="${l.costo_fijo ?? 0}" title="Costo en pesos">` : `<input type="number" step="any" data-f="cantidad" value="${l.cantidad}">`}</td>
        <td>${t === 'fijo' ? '$' : esc(l.unidad || '')}</td>
        <td class="num">${money(costoLineaCliente(l, cat))}</td>
        <td><button type="button" class="btn ghost sm" data-del aria-label="Quitar línea">✕</button></td></tr>`; }).join('')}
      </tbody></table></div>
      <datalist id="dl-insumos">${cat.insumos.map(i => `<option value="${esc(i.nombre)}">${esc(i.proveedor)} · ${money(i.costo_unidad)}/${esc(i.unidad)}</option>`).join('')}</datalist>
      <button type="button" class="btn sm" data-add style="margin-top:8px">+ Agregar ingrediente</button>`;
    $$('tr[data-n]', cont).forEach(tr => {
      const l = lineas[tr.dataset.n];
      $$('[data-f]', tr).forEach(inp => inp.onchange = () => {
        const f = inp.dataset.f;
        if (f === 'tipo') { l._tipo = inp.value; l.insumo_id = l.preparacion_id = null; l.costo_fijo = inp.value === 'fijo' ? 0 : null; l.unidad = inp.value === 'fijo' ? '' : l.unidad; if (inp.value === 'fijo') l.cantidad = 1; pintar(); }
        else if (f === 'insumo') { const i = cat.insumos.find(x => x.nombre === inp.value); if (i) { l.insumo_id = i.id; l.unidad = i.unidad; l.nombre = l.nombre || i.nombre; pintar(); } else toast('Elige un insumo de la lista', true); }
        else if (f === 'prep') { const p = cat.preparaciones.find(x => x.id === Number(inp.value)); l.preparacion_id = p ? p.id : null; if (p) { l.unidad = p.unidad; l.nombre = l.nombre || p.nombre; } pintar(); }
        else { l[f] = f === 'nombre' ? inp.value : Number(inp.value); pintar(); }
        onChange();
      });
      $('[data-del]', tr).onclick = () => { lineas.splice(tr.dataset.n, 1); pintar(); onChange(); };
    });
    $('[data-add]', cont).onclick = () => { lineas.push({ nombre: '', cantidad: 0, unidad: '', insumo_id: null, preparacion_id: null, costo_fijo: null, _tipo: 'insumo' }); pintar(); };
  };
  pintar();
}

function editarProducto(prod, cat, obj) {
  const p = JSON.parse(JSON.stringify(prod));
  p.lineas = (p.lineas || []).map(l => ({ ...l }));
  const m = modal(`
    <div class="modal-head"><h2>${p.id ? 'Editar producto' : 'Nuevo producto'}</h2><button class="btn ghost icon-btn" data-close aria-label="Cerrar">✕</button></div>
    <div class="row">
      <label class="field" style="flex:2 1 220px"><span>Nombre</span><input type="text" id="p-nombre" value="${esc(p.nombre)}" autofocus></label>
      <label class="field"><span>Categoría</span><input list="dl-cats" id="p-cat" value="${esc(p.categoria)}"></label>
      <label class="field"><span>Precio de venta</span><input type="text" inputmode="numeric" data-pesos id="p-precio" value="${fmtPesos(p.precio)}"></label>
    </div>
    <datalist id="dl-cats">${cat.categorias.map(c => `<option value="${esc(c.nombre)}">`).join('')}</datalist>
    <div class="row" style="margin-top:10px"><label class="field" style="flex:3 1 260px"><span>Descripción (opcional)</span><input type="text" id="p-desc" value="${esc(p.descripcion)}"></label>
      <label class="field" style="flex:0 0 auto;flex-direction:row;align-items:center;gap:8px;margin-bottom:10px"><input type="checkbox" id="p-activo" ${p.activo ? 'checked' : ''}> Visible en la carta</label></div>
    <h3 style="margin:16px 0 6px">Receta (por unidad vendida)</h3>
    <div id="receta"></div>
    <div class="kpis" style="margin-top:12px" id="p-kpis"></div>
    <div class="modal-foot">
      ${p.id ? '<button class="btn danger" data-borrar>Eliminar</button><button class="btn" data-duplicar>Duplicar</button>' : ''}
      <span class="spacer"></span><button class="btn" data-close>Cancelar</button><button class="btn primary" data-guardar>Guardar</button>
    </div>`, { wide: true });
  const kpis = () => {
    const costo = p.lineas.reduce((s, l) => s + costoLineaCliente(l, cat), 0);
    const precio = pesos($('#p-precio', m).value);
    const fc = precio ? costo / precio : null;
    $('#p-kpis', m).innerHTML = `
      <div class="kpi"><div class="label">Costo</div><div class="value">${money(costo)}</div></div>
      <div class="kpi ${precio - costo < 0 ? 'bad' : 'good'}"><div class="label">Margen por unidad</div><div class="value">${money(precio - costo)}</div></div>
      <div class="kpi"><div class="label">Food cost</div><div class="value ${claseFC(fc, obj)}">${pct(fc)}</div><div class="sub">meta ${pct(obj)}</div></div>`;
  };
  editorReceta($('#receta', m), p.lineas, cat, kpis);
  $('#p-precio', m).oninput = kpis; kpis();
  $$('[data-close]', m).forEach(b => b.onclick = cerrarModal);
  const datos = () => ({ nombre: $('#p-nombre', m).value, categoria: $('#p-cat', m).value, precio: pesos($('#p-precio', m).value),
    descripcion: $('#p-desc', m).value, activo: $('#p-activo', m).checked, lineas: p.lineas.filter(l => l.insumo_id || l.preparacion_id || l.costo_fijo != null) });
  $('[data-guardar]', m).onclick = async () => {
    await tryApi(() => p.id ? api('PUT', '/api/productos/' + p.id, datos()) : api('POST', '/api/productos', datos()), 'Producto guardado');
    S.catalogo = null; cerrarModal(); await cargarMenu(); render();
  };
  const b = $('[data-borrar]', m); if (b) b.onclick = async () => {
    if (!confirm(`¿Eliminar "${p.nombre}"? Los pedidos anteriores no se afectan. Si solo quieres sacarlo de la carta, desmarca "Visible en la carta".`)) return;
    await tryApi(() => api('DELETE', '/api/productos/' + p.id), 'Producto eliminado'); S.catalogo = null; cerrarModal(); await cargarMenu(); render();
  };
  const d = $('[data-duplicar]', m); if (d) d.onclick = async () => {
    const r = await tryApi(() => api('POST', '/api/productos', { ...datos(), nombre: datos().nombre + ' (copia)' }), 'Producto duplicado');
    S.catalogo = null; cerrarModal(); const c = await cargarCatalogo(); editarProducto(c.productos.find(x => x.id === r.id), c, obj);
  };
}

function cartaInsumos(cat) {
  const body = $('#carta-body');
  const usosPorInsumo = {};
  for (const u of cat.usos) if (u.insumo_id) usosPorInsumo[u.insumo_id] = (usosPorInsumo[u.insumo_id] || 0) + 1;
  body.innerHTML = `
    <div class="alert info">Cuando compres un insumo a un precio distinto, actualiza aquí el "Precio pagado". El costo de todos los productos que lo usan se recalcula solo.</div>
    <div class="row" style="margin-bottom:10px"><input type="search" id="buscar" placeholder="Buscar insumo o proveedor…" value="${esc(S.cartaBusqueda)}"><button class="btn primary" id="nuevo-ins" style="flex:0 0 auto">+ Insumo</button></div>
    <div class="card"><div class="table-wrap"><table>
      <thead><tr><th>Insumo</th><th>Proveedor</th><th class="num">Presentación</th><th class="num">Precio pagado</th><th class="num">Costo por unidad</th><th class="num">Usado en</th></tr></thead>
      <tbody id="tins"></tbody></table></div></div>`;
  const pintar = () => {
    const q = normal(S.cartaBusqueda);
    const lista = cat.insumos.filter(i => !q || normal(i.nombre + ' ' + i.proveedor + ' ' + i.categoria).includes(q));
    $('#tins').innerHTML = lista.map(i => `<tr class="click" data-edit="${i.id}">
      <td><b>${esc(i.nombre)}</b><div class="muted small">${esc(i.categoria)}</div></td><td class="small">${esc(i.proveedor)}</td>
      <td class="num">${numFmt(i.presentacion)} ${esc(i.unidad)}</td>
      <td class="num"><input class="inline" type="text" inputmode="numeric" data-pesos data-precio="${i.id}" value="${fmtPesos(i.precio_presentacion)}"></td>
      <td class="num">${money(i.costo_unidad)}${i.costo_unidad < 10 ? `<span class="muted small"> (${numFmt(i.costo_unidad, 2)})</span>` : ''}/${esc(i.unidad)}</td>
      <td class="num">${usosPorInsumo[i.id] || 0} receta(s)</td></tr>`).join('') || '<tr><td colspan="6" class="muted">Sin resultados</td></tr>';
    $$('#tins [data-edit]').forEach(tr => tr.onclick = (e) => { if (e.target.closest('input')) return; editarInsumo(cat.insumos.find(i => i.id === Number(tr.dataset.edit))); });
    $$('#tins [data-precio]').forEach(inp => inp.onchange = async () => {
      const i = cat.insumos.find(x => x.id === Number(inp.dataset.precio));
      await tryApi(() => api('PUT', '/api/insumos/' + i.id, { ...i, precio_presentacion: pesos(inp.value) }), 'Precio actualizado: costos recalculados');
      S.catalogo = null; render();
    });
  };
  $('#buscar').oninput = (e) => { S.cartaBusqueda = e.target.value; pintar(); };
  $('#nuevo-ins').onclick = () => editarInsumo({ nombre: '', categoria: 'Abarrotes', proveedor: '', presentacion: 1000, unidad: 'gr', precio_presentacion: 0, tipo: 'ALIMENTO' });
  pintar();
}

function editarInsumo(i) {
  const m = modal(`
    <div class="modal-head"><h2>${i.id ? 'Editar insumo' : 'Nuevo insumo'}</h2><button class="btn ghost icon-btn" data-close aria-label="Cerrar">✕</button></div>
    <form id="f-ins" class="stack">
      <label class="field"><span>Nombre</span><input type="text" name="nombre" value="${esc(i.nombre)}" required autofocus></label>
      <div class="row"><label class="field"><span>Categoría</span><input type="text" name="categoria" value="${esc(i.categoria)}"></label><label class="field"><span>Proveedor</span><input type="text" name="proveedor" value="${esc(i.proveedor)}"></label></div>
      <div class="row"><label class="field"><span>Cantidad de la presentación</span><input type="number" step="any" name="presentacion" value="${i.presentacion}" required></label>
        <label class="field"><span>Unidad</span><select name="unidad">${['gr', 'ml', 'und', 'kg', 'lt'].map(u => `<option ${u === i.unidad ? 'selected' : ''}>${u}</option>`).join('')}${['gr', 'ml', 'und', 'kg', 'lt'].includes(i.unidad) ? '' : `<option selected>${esc(i.unidad)}</option>`}</select></label>
        <label class="field"><span>Precio pagado</span><input type="text" inputmode="numeric" data-pesos name="precio_presentacion" value="${fmtPesos(i.precio_presentacion)}" required></label></div>
      <p class="muted small">Ejemplo: bolsa de 1000 gr a $13.000 → costo $13 por gr. Las recetas usan la misma unidad.</p>
      <div class="modal-foot">${i.id ? '<button type="button" class="btn danger" data-borrar>Eliminar</button>' : ''}<span class="spacer"></span><button type="button" class="btn" data-close>Cancelar</button><button class="btn primary">Guardar</button></div>
    </form>`);
  $$('[data-close]', m).forEach(b => b.onclick = cerrarModal);
  $('#f-ins', m).onsubmit = async (e) => {
    e.preventDefault();
    const f = datosForm(e.target);
    await tryApi(() => i.id ? api('PUT', '/api/insumos/' + i.id, { ...i, ...f }) : api('POST', '/api/insumos', f), 'Insumo guardado');
    S.catalogo = null; cerrarModal(); render();
  };
  const b = $('[data-borrar]', m); if (b) b.onclick = async () => { if (confirm('¿Eliminar este insumo?')) { await tryApi(() => api('DELETE', '/api/insumos/' + i.id), 'Insumo eliminado'); S.catalogo = null; cerrarModal(); render(); } };
}

function cartaPreps(cat) {
  const body = $('#carta-body');
  body.innerHTML = `
    <div class="alert info">Preparaciones son recetas base que se hacen por tandas (salsas, carnes desmechadas, masa de crepes…). El rendimiento indica cuántos gramos o porciones salen de la tanda.</div>
    <div class="row" style="margin-bottom:10px"><span></span><button class="btn primary" id="nueva-prep" style="flex:0 0 auto">+ Preparación</button></div>
    <div class="card"><div class="table-wrap"><table><thead><tr><th>Preparación</th><th class="num">Costo de la tanda</th><th class="num">Rendimiento</th><th class="num">Costo por unidad</th></tr></thead><tbody>
    ${cat.preparaciones.map(p => `<tr class="click" data-edit="${p.id}"><td><b>${esc(p.nombre)}</b></td><td class="num">${money(p.costo_unidad * p.rendimiento)}</td><td class="num">${numFmt(p.rendimiento)} ${esc(p.unidad)}</td><td class="num">${money(p.costo_unidad)} <span class="muted small">(${numFmt(p.costo_unidad, 2)})</span>/${esc(p.unidad)}</td></tr>`).join('')}
    </tbody></table></div></div>`;
  $$('[data-edit]', body).forEach(tr => tr.onclick = () => editarPrep(cat.preparaciones.find(p => p.id === Number(tr.dataset.edit)), cat));
  $('#nueva-prep').onclick = () => editarPrep({ nombre: '', rendimiento: 1000, unidad: 'gr', lineas: [] }, cat);
}

function editarPrep(prep, cat) {
  const p = JSON.parse(JSON.stringify(prep));
  const m = modal(`
    <div class="modal-head"><h2>${p.id ? 'Editar preparación' : 'Nueva preparación'}</h2><button class="btn ghost icon-btn" data-close aria-label="Cerrar">✕</button></div>
    <div class="row"><label class="field" style="flex:2 1 220px"><span>Nombre</span><input type="text" id="r-nombre" value="${esc(p.nombre)}"></label>
      <label class="field"><span>Rendimiento de la tanda</span><input type="number" step="any" id="r-rend" value="${p.rendimiento}"></label>
      <label class="field" style="flex:0 1 110px"><span>Unidad</span><select id="r-uni">${['gr', 'ml', 'und', 'porción'].map(u => `<option ${u === p.unidad ? 'selected' : ''}>${u}</option>`).join('')}</select></label></div>
    <h3 style="margin:16px 0 6px">Ingredientes de la tanda</h3><div id="receta"></div>
    <div class="kpis" style="margin-top:12px" id="r-kpis"></div>
    <div class="modal-foot">${p.id ? '<button class="btn danger" data-borrar>Eliminar</button>' : ''}<span class="spacer"></span><button class="btn" data-close>Cancelar</button><button class="btn primary" data-guardar>Guardar</button></div>`, { wide: true });
  const kpis = () => {
    const total = p.lineas.reduce((s, l) => s + costoLineaCliente(l, cat), 0);
    const rend = Number($('#r-rend', m).value) || 1;
    $('#r-kpis', m).innerHTML = `<div class="kpi"><div class="label">Costo de la tanda</div><div class="value">${money(total)}</div></div>
      <div class="kpi"><div class="label">Costo por ${esc($('#r-uni', m).value)}</div><div class="value">${money(total / rend)}</div><div class="sub">${numFmt(total / rend, 3)}</div></div>`;
  };
  editorReceta($('#receta', m), p.lineas, cat, kpis, p.id);
  $('#r-rend', m).oninput = kpis; $('#r-uni', m).onchange = kpis; kpis();
  $$('[data-close]', m).forEach(b => b.onclick = cerrarModal);
  $('[data-guardar]', m).onclick = async () => {
    const d = { nombre: $('#r-nombre', m).value, rendimiento: Number($('#r-rend', m).value), unidad: $('#r-uni', m).value, lineas: p.lineas.filter(l => l.insumo_id || l.preparacion_id || l.costo_fijo != null) };
    await tryApi(() => p.id ? api('PUT', '/api/preparaciones/' + p.id, d) : api('POST', '/api/preparaciones', d), 'Preparación guardada');
    S.catalogo = null; cerrarModal(); render();
  };
  const b = $('[data-borrar]', m); if (b) b.onclick = async () => { if (confirm('¿Eliminar esta preparación?')) { await tryApi(() => api('DELETE', '/api/preparaciones/' + p.id), 'Eliminada'); S.catalogo = null; cerrarModal(); render(); } };
}

// =====================================================================
//  AJUSTES
// =====================================================================
vistas.ajustes = async () => {
  if (!S.menu) await cargarMenu();
  let tema = 'light';
  try { tema = localStorage.getItem('bocados_tema') || 'light'; } catch { /* sin almacenamiento: claro */ }
  $('#app').innerHTML = `
    <div class="page-head"><h1>Ajustes</h1></div>
    <div class="grid2">
      <div class="card"><h2>Apariencia</h2>
        <div class="seg" id="tema">${[['light', '☀️ Claro'], ['dark', '🌙 Oscuro'], ['auto', 'Automático']].map(([v, t]) => `<button data-tema="${v}" class="${tema === v ? 'active' : ''}">${t}</button>`).join('')}</div>
        <p class="muted small">Automático usa el modo del computador.</p></div>
      <div class="card"><h2>Orden de categorías en la carta</h2>
        <p class="muted small">Así aparecen al vender en la app. Toca el nombre para renombrar.</p>
        <div id="cats-orden"></div></div>
    </div>`;
  $$('[data-tema]').forEach(b => b.onclick = () => {
    const t = b.dataset.tema;
    try { localStorage.setItem('bocados_tema', t); } catch { /* se aplica solo en esta sesión */ }
    if (t === 'auto') delete document.documentElement.dataset.theme; else document.documentElement.dataset.theme = t;
    $$('[data-tema]').forEach(x => x.classList.toggle('active', x === b));
  });
  const orden = [...S.menu.categorias];
  const pintarCats = () => {
    $('#cats-orden').innerHTML = orden.map((n, i) => `<div class="row" style="align-items:center;padding:4px 0;border-bottom:1px solid var(--border)">
      <button class="btn ghost sm" style="justify-content:flex-start;flex:1" data-ren="${i}">${esc(n)}</button>
      <span style="flex:0 0 auto"><button class="btn sm icon-btn" data-up="${i}" ${i ? '' : 'disabled'} aria-label="Subir">↑</button> <button class="btn sm icon-btn" data-down="${i}" ${i < orden.length - 1 ? '' : 'disabled'} aria-label="Bajar">↓</button></span></div>`).join('');
    const mover = async (i, d) => { [orden[i], orden[i + d]] = [orden[i + d], orden[i]]; pintarCats(); await tryApi(() => api('PUT', '/api/categorias', { orden })); S.catalogo = null; await cargarMenu(); };
    $$('[data-up]').forEach(b => b.onclick = () => mover(Number(b.dataset.up), -1));
    $$('[data-down]').forEach(b => b.onclick = () => mover(Number(b.dataset.down), 1));
    $$('[data-ren]').forEach(b => b.onclick = async () => {
      const de = orden[b.dataset.ren]; const a = prompt('Nuevo nombre de la categoría:', de); if (!a || a === de) return;
      await tryApi(() => api('PUT', '/api/categorias/renombrar', { de, a }), 'Categoría renombrada'); S.catalogo = null; await cargarMenu(); render();
    });
  };
  pintarCats();
};

// =====================================================================
//  PENDIENTES — cosas que faltan, como tareas con casilla (la misma lista que en la app)
// =====================================================================
vistas.pendientes = async () => {
  const d = await api('GET', '/api/pendientes');
  const fila = (p, hecho) => `<div class="pend ${hecho ? 'hecho' : ''}">
      <input type="checkbox" data-check="${p.id}" ${hecho ? 'checked' : ''} aria-label="Marcar como listo">
      <div class="txt" data-edit="${p.id}"><b>${esc(p.texto)}</b>${p.notas ? `<div class="muted small">${esc(p.notas)}</div>` : ''}</div>
      <button class="btn ghost sm" data-del="${p.id}" aria-label="Borrar">✕</button></div>`;
  $('#app').innerHTML = `
    <div class="page-head"><h1>Pendientes</h1><span class="spacer"></span><span class="badge warn">${d.pendientes.length} por hacer</span></div>
    <div class="grid2">
      <div class="card">
        <form id="f-pend" class="row" style="margin-bottom:6px">
          <input type="text" id="p-texto" placeholder="¿Qué falta? Ej: comprar leche" maxlength="200" required autocomplete="off">
          <input type="text" id="p-notas" placeholder="Notas (opcional)" maxlength="300" autocomplete="off">
          <button class="btn ok" style="flex:0 0 auto">+ Anotar</button>
        </form>
        ${d.pendientes.map(p => fila(p, false)).join('') || '<p class="muted" style="padding:16px 4px">No hay pendientes 🎉</p>'}
      </div>
      <div class="card"><h2>Listos en los últimos días</h2>
        ${d.hechos.map(p => fila(p, true)).join('') || '<p class="muted">Nada todavía.</p>'}
        <p class="muted small">Al marcar la casilla, el pendiente pasa aquí. Desmárcala si se marcó por error.</p></div>
    </div>`;
  const todos = [...d.pendientes, ...d.hechos];
  $('#p-texto').focus();
  $('#f-pend').onsubmit = async (e) => {
    e.preventDefault();
    await tryApi(() => api('POST', '/api/pendientes', { texto: $('#p-texto').value.trim(), notas: $('#p-notas').value.trim() }), 'Pendiente anotado');
    render();
  };
  $$('[data-check]').forEach(c => c.onchange = async () => { await tryApi(() => api('PATCH', '/api/pendientes/' + c.dataset.check, { hecho: c.checked })); render(); });
  $$('[data-del]').forEach(b => b.onclick = async () => { if (confirm('¿Borrar este pendiente?')) { await tryApi(() => api('DELETE', '/api/pendientes/' + b.dataset.del)); render(); } });
  $$('[data-edit]').forEach(t => t.onclick = async () => {
    const p = todos.find(x => x.id === Number(t.dataset.edit));
    const texto = prompt('Pendiente:', p.texto); if (texto == null || !texto.trim()) return;
    const notas = prompt('Notas (opcional):', p.notas || ''); if (notas == null) return;
    await tryApi(() => api('PATCH', '/api/pendientes/' + p.id, { texto: texto.trim(), notas: notas.trim() }), 'Pendiente actualizado'); render();
  });
};

// =====================================================================
//  PRODUCTOS NUEVOS — incluir productos en la carta (nombre, categoría, precio y notas)
// =====================================================================
vistas.productos = async () => {
  await cargarMenu();
  const recientes = [...S.menu.productos].sort((a, b) => b.id - a.id).slice(0, 15);
  $('#app').innerHTML = `
    <div class="page-head"><h1>Productos nuevos</h1></div>
    <div class="grid2">
      <form class="card stack" id="f-prod">
        <h2>Incluir un producto en la carta</h2>
        <label class="field"><span>Nombre</span><input type="text" name="nombre" required maxlength="120" placeholder="Ej: Malteada de Oreo"></label>
        <div class="row">
          <label class="field"><span>Categoría</span><select name="categoria" id="np-cat">${S.menu.categorias.map(c => `<option>${esc(c)}</option>`).join('')}<option value="__nueva">+ Categoría nueva…</option></select></label>
          <label class="field"><span>Precio</span><input type="text" inputmode="numeric" data-pesos name="precio" required placeholder="0"></label>
        </div>
        <label class="field hidden" id="np-nueva-wrap"><span>Nombre de la categoría nueva</span><input type="text" id="np-nueva" maxlength="60"></label>
        <label class="field"><span>Notas (opcional)</span><textarea name="descripcion" maxlength="500" placeholder="Qué lleva, tamaño, detalles…"></textarea></label>
        <button class="btn ok lg">Agregar a la carta</button>
        <p class="muted small" style="margin:0">Aparece de inmediato en la app para vender. Su receta y costo se pueden completar después en <b>Carta y costos</b>.</p>
      </form>
      <div class="card"><h2>Agregados recientemente</h2>
        <div class="table-wrap"><table>${recientes.map(p => `<tr><td><b>${esc(p.nombre)}</b><div class="muted small">${esc(p.categoria)}</div></td><td class="num"><b>${money(p.precio)}</b></td></tr>`).join('')}</table></div></div>
    </div>`;
  $('#np-cat').onchange = (e) => $('#np-nueva-wrap').classList.toggle('hidden', e.target.value !== '__nueva');
  $('#f-prod').onsubmit = async (e) => {
    e.preventDefault();
    const f = datosForm(e.target);
    if (f.categoria === '__nueva') f.categoria = $('#np-nueva').value.trim();
    if (!f.categoria) { toast('Escribe el nombre de la categoría', true); return; }
    if (!(f.precio > 0)) { toast('Escribe el precio', true); return; }
    await tryApi(() => api('POST', '/api/productos', { ...f, activo: true, lineas: [] }), `${f.nombre} agregado a la carta`);
    S.catalogo = null; render();
  };
};

// ============ Inicio ============
async function iniciarConfig() {
  S.cfg = await api('GET', '/api/config');
  $('#brand-name').textContent = S.cfg.negocio;
  document.title = S.cfg.negocio;
  if (S.cfg.demo) {
    const b = document.createElement('div');
    b.className = 'demo-banner';
    b.innerHTML = 'Demo con datos de ejemplo inventados · sin login · se restablece sola cada 30 min <button type="button">Restablecer ahora</button>';
    b.querySelector('button').onclick = async () => { await api('POST', '/api/demo/reiniciar'); location.reload(); };
    document.body.prepend(b);
  }
}
(async function iniciar() {
  try { await iniciarConfig(); await cargarMenu(); }
  catch (e) { $('#app').innerHTML = `<div class="empty card">No se pudo conectar con el servidor.<br>${esc(e.message)}</div>`; return; }
  conectarEventos();
  render();
})();
