/* Клиент варианта 2: состояние сети держится в памяти, параметры редактируются в таблицах,
   граф рисуется на D3/SVG и перерисовывается после расчёта. */
const $ = s => document.querySelector(s);
const api = async (url, opt = {}) => {
  const r = await fetch(url, { headers: { 'Content-Type': 'application/json' }, ...opt });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || r.statusText);
  return j;
};
const fmt = v => v == null ? '—' : new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 1 }).format(v);
const state = { list: [], net: null, orig: null, result: null, dirty: false };

/* ---------- вкладки ---------- */
document.querySelectorAll('.tabs button').forEach(b => b.onclick = () => {
  document.querySelectorAll('.tabs button').forEach(x => x.classList.toggle('active', x === b));
  document.querySelectorAll('.view').forEach(v => v.classList.toggle('active', v.id === 'view-' + b.dataset.tab));
  if (b.dataset.tab === 'scheme') drawGraph();
});

/* ---------- список сетей ---------- */
async function refreshList(selectId) {
  state.list = await api('/api/networks');
  const sel = $('#netSelect');
  sel.innerHTML = state.list.map(n => `<option value="${n.id}">#${n.id} ${n.name} — ${n.nodes} узл., ${n.links} лин., ${n.subscribers} аб.${n.last && n.last.optimistic != null ? ` · опт ${fmt(+n.last.optimistic)} / реал ${fmt(+n.last.realistic)}` : ''}</option>`).join('');
  if (!state.list.length) { state.net = null; drawGraph(); return; }
  const id = selectId ?? state.list[0].id;
  sel.value = id;
  await openNet(id);
}
$('#netSelect').onchange = e => openNet(+e.target.value);
async function openNet(id) {
  state.net = await api('/api/networks/' + id);
  state.orig = JSON.parse(JSON.stringify(state.net));
  state.result = null; setDirty(false);
  const m = state.net.meta || {};
  $('#netInfo').innerHTML = `<b>${state.net.name}</b><br>узлов ${state.net.nodes.length}, линий ${state.net.links.length}, абонентов ${state.net.subscribers.length}<br>средняя степень ${m.avgDegree ?? '—'}${m.degHist ? `, распределение ${JSON.stringify(m.degHist)}` : ''}<br>seed ${m.seed ?? '—'}`;
  drawGraph(); renderTables(); renderResult(); loadHistory();
}

/* ---------- генерация / импорт / экспорт / удаление ---------- */
$('#btnGen').onclick = async () => {
  try {
    const n = await api('/api/networks/generate', { method: 'POST', body: JSON.stringify({ name: $('#gName').value, nodes: $('#gNodes').value, gateways: $('#gGw').value, subscribers: $('#gSubs').value, degree: $('#gDeg').value, seed: $('#gSeed').value, tariff: $('#gTariff').value || undefined }) });
    await refreshList(n.id);
  } catch (e) { alert(e.message); }
};
$('#btnImport').onclick = () => $('#fileIn').click();
$('#fileIn').onchange = async e => {
  const f = e.target.files[0]; if (!f) return;
  try { const n = await api('/api/networks', { method: 'POST', body: await f.text() }); await refreshList(n.id); } catch (err) { alert('Импорт: ' + err.message); }
  e.target.value = '';
};
$('#btnExport').onclick = () => {
  if (!state.net) return;
  const { name, nodes, links, subscribers, meta } = state.net;
  const subs = subscribers.map(({ id, cust_id, node, guaranteed, requested, weight }) => ({ id, cust_id, node, guaranteed, requested, weight }));
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify({ name, nodes, links, subscribers: subs, meta }, null, 2)], { type: 'application/json' }));
  a.download = `network_${state.net.id}.json`; a.click();
};
$('#btnDelete').onclick = async () => { if (state.net && confirm(`Удалить сеть «${state.net.name}»?`)) { await api('/api/networks/' + state.net.id, { method: 'DELETE' }); await refreshList(); } };

/* ---------- граф ---------- */
const tip = $('#tip');
const showTip = (ev, html) => { tip.style.display = 'block'; tip.innerHTML = html; tip.style.left = ev.clientX + 12 + 'px'; tip.style.top = ev.clientY + 12 + 'px'; };
const hideTip = () => tip.style.display = 'none';
function drawGraph() {
  const svg = d3.select('#svg'); svg.selectAll('*').remove();
  if (!state.net) return;
  const { nodes, links, subscribers } = state.net, res = state.result;
  const byId = new Map(nodes.map(n => [n.id, n]));
  const g = svg.append('g');
  svg.call(d3.zoom().scaleExtent([0.3, 3]).on('zoom', e => g.attr('transform', e.transform)));
  // Интернет
  const gws = nodes.filter(n => n.type === 'gateway');
  const inet = g.selectAll('.inet').data(gws).join('g').attr('class', 'inet').attr('transform', d => `translate(${d.x - 150},${d.y})`);
  inet.append('rect').attr('x', -34).attr('y', -16).attr('width', 68).attr('height', 32).attr('rx', 16);
  inet.append('text').attr('text-anchor', 'middle').attr('dy', 4).text('Internet');
  g.selectAll('.uplink').data(gws).join('line').attr('class', 'link').attr('stroke-dasharray', '4 3')
    .attr('x1', d => d.x - 116).attr('y1', d => d.y).attr('x2', d => d.x - 28).attr('y2', d => d.y)
    .on('mousemove', (ev, d) => showTip(ev, `канал в Интернет: ${fmt(d.uplink ?? d.capacity)}`)).on('mouseleave', hideTip);
  // линии
  const color = d3.scaleLinear().domain([0, .6, .9, 1]).range(['#3ddc97', '#f5a524', '#ff5c7a', '#ff5c7a']);
  const L = g.selectAll('.link').data(links, d => d.id).join('path').attr('class', 'link')
    .attr('d', d => { const a = byId.get(d.from), b = byId.get(d.to); const mx = (a.x + b.x) / 2; return `M${a.x},${a.y} C${mx},${a.y} ${mx},${b.y} ${b.x},${b.y}`; })
    .attr('stroke-width', d => { const f = res?.linkFlows?.[d.id]; return f ? 1.5 + 5 * Math.min(1, f.load / d.capacity) : 1.5; })
    .attr('stroke', d => { const f = res?.linkFlows?.[d.id]; return f ? color(f.load / d.capacity) : '#6b7280'; })
    .on('mousemove', (ev, d) => { const f = res?.linkFlows?.[d.id]; showTip(ev, `линия ${d.from}–${d.to}<br>c = ${fmt(d.capacity)}${f ? `<br>${d.from}→${d.to}: ${fmt(f.forward)}<br>${d.to}→${d.from}: ${fmt(f.backward)}<br>загрузка ${Math.round(100 * f.load / d.capacity)}%` : ''}`); }).on('mouseleave', hideTip);
  g.selectAll('.link-label').data(links).join('text').attr('class', 'link-label').attr('text-anchor', 'middle')
    .attr('x', d => (byId.get(d.from).x + byId.get(d.to).x) / 2).attr('y', d => (byId.get(d.from).y + byId.get(d.to).y) / 2 - 4)
    .text(d => { const f = res?.linkFlows?.[d.id]; return f ? `${fmt(f.load)}/${fmt(d.capacity)}` : fmt(d.capacity); });
  // абоненты
  const perNode = {}; subscribers.forEach(s => (perNode[s.node] ??= []).push(s));
  const subPos = new Map();
  for (const [nid, arr] of Object.entries(perNode)) { const n = byId.get(+nid); if (!n) continue; arr.forEach((s, i) => subPos.set(s.id, { x: n.x + 150, y: n.y + (i - (arr.length - 1) / 2) * 26 })); }
  g.selectAll('.sublink').data(subscribers.filter(s => subPos.has(s.id))).join('line').attr('class', 'sublink')
    .attr('x1', d => byId.get(d.node).x + 28).attr('y1', d => byId.get(d.node).y).attr('x2', d => subPos.get(d.id).x - 8).attr('y2', d => subPos.get(d.id).y)
    .attr('stroke-width', d => { const f = res?.subFlows?.[d.id]; return f ? 1 + 3 * Math.min(1, f / (d.requested || 500)) : 1; });
  const S = g.selectAll('.sub').data(subscribers.filter(s => subPos.has(s.id))).join('g').attr('class', 'sub').attr('transform', d => `translate(${subPos.get(d.id).x},${subPos.get(d.id).y})`)
    .on('mousemove', (ev, d) => showTip(ev, `${d.cname || 'cust ' + d.cust_id} · ${d.tariff || ''}<br>договор ≥ ${fmt(d.guaranteed)}, запрос ≤ ${fmt(d.requested)}${res?.subFlows ? `<br>оптимистич. ${fmt(res.optimisticPerSub[d.id])}<br>поток ${fmt(res.subFlows[d.id])}` : ''}`)).on('mouseleave', hideTip);
  S.append('circle').attr('r', 6);
  S.append('text').attr('x', 10).attr('dy', 4).text(d => `${d.cname || d.cust_id}${res?.subFlows ? ' · ' + fmt(res.subFlows[d.id]) : ''}`);
  // узлы
  const N = g.selectAll('.node').data(nodes, d => d.id).join('g').attr('class', d => 'node ' + d.type).attr('transform', d => `translate(${d.x},${d.y})`)
    .on('mousemove', (ev, d) => showTip(ev, `узел ${d.id} (${d.type})<br>S = ${fmt(d.capacity)}${res?.nodeLoad ? `<br>загрузка ${fmt(res.nodeLoad[d.id])} (${Math.round(100 * res.nodeLoad[d.id] / d.capacity)}%)` : ''}`)).on('mouseleave', hideTip)
    .call(d3.drag().on('drag', (ev, d) => { d.x = ev.x; d.y = ev.y; drawGraph(); }).on('end', () => setDirty(true)));
  N.append('rect').attr('x', -28).attr('y', -18).attr('width', 56).attr('height', 36).attr('rx', 8);
  N.append('text').attr('text-anchor', 'middle').attr('dy', -2).text(d => d.id);
  N.append('text').attr('text-anchor', 'middle').attr('dy', 11).style('font-size', '9px').text(d => res?.nodeLoad ? `${fmt(res.nodeLoad[d.id])}/${fmt(d.capacity)}` : `S=${fmt(d.capacity)}`);
  // вписать
  const box = g.node().getBBox(), W = svg.node().clientWidth, H = svg.node().clientHeight;
  const k = Math.min(1.2, 0.9 * Math.min(W / box.width, H / box.height));
  svg.call(d3.zoom().transform, d3.zoomIdentity.translate(W / 2 - k * (box.x + box.width / 2), H / 2 - k * (box.y + box.height / 2)).scale(k));
  g.attr('transform', `translate(${W / 2 - k * (box.x + box.width / 2)},${H / 2 - k * (box.y + box.height / 2)}) scale(${k})`);
}

/* ---------- таблицы параметров ---------- */
function setDirty(v) { state.dirty = v; $('#dirty').textContent = v ? 'есть несохранённые изменения' : ''; }
const num = (v, cb, min = 0) => { const i = document.createElement('input'); i.type = 'number'; i.min = min; i.value = v ?? ''; i.onchange = () => { cb(i.value === '' ? null : +i.value); setDirty(true); }; return i; };
function renderTables() {
  if (!state.net) return;
  const { nodes, links, subscribers } = state.net;
  const deg = {}; links.forEach(l => { deg[l.from] = (deg[l.from] || 0) + 1; deg[l.to] = (deg[l.to] || 0) + 1; });
  const tb = (sel) => { const b = $(sel + ' tbody'); b.innerHTML = ''; return b; };
  const row = (b, cells) => { const tr = document.createElement('tr'); cells.forEach(c => { const td = document.createElement('td'); if (c instanceof Node) td.appendChild(c); else td.innerHTML = c ?? ''; tr.appendChild(td); }); b.appendChild(tr); };
  const del = (fn) => { const bt = document.createElement('button'); bt.className = 'ghost'; bt.textContent = '✕'; bt.onclick = () => { fn(); setDirty(true); renderTables(); }; return bt; };
  const bn = tb('#tNodes');
  for (const n of nodes) {
    const sel = document.createElement('select'); sel.innerHTML = '<option value="gateway">шлюз</option><option value="core">транзит</option><option value="edge">доступ</option>'; sel.value = n.type; sel.onchange = () => { n.type = sel.value; setDirty(true); };
    row(bn, [`<b>${n.id}</b>`, sel, num(n.capacity, v => n.capacity = v), n.type === 'gateway' ? num(n.uplink, v => n.uplink = v) : '<span class="dim">—</span>', deg[n.id] || 0,
      del(() => { state.net.nodes = nodes.filter(x => x !== n); state.net.links = links.filter(l => l.from !== n.id && l.to !== n.id); state.net.subscribers = subscribers.filter(s => s.node !== n.id); })]);
  }
  const bl = tb('#tLinks');
  for (const l of links) row(bl, [l.id, num(l.from, v => l.from = v, 1), num(l.to, v => l.to = v, 1), num(l.capacity, v => l.capacity = v), del(() => state.net.links = links.filter(x => x !== l))]);
  const bs = tb('#tSubs');
  for (const s of subscribers) row(bs, [s.id, `${s.cname || ''} <span class="dim">#${s.cust_id}</span>`, `<span class="badge ${s.tariff || ''}">${s.tariff || '—'}</span>`, num(s.node, v => s.node = v, 1), num(s.guaranteed, v => s.guaranteed = v), num(s.requested, v => s.requested = v), num(s.weight ?? 1, v => s.weight = v, 0.1), del(() => state.net.subscribers = subscribers.filter(x => x !== s))]);
}
$('#btnAddNode').onclick = () => { const n = state.net.nodes; const id = Math.max(0, ...n.map(x => x.id)) + 1; const last = n[n.length - 1] || { x: 100, y: 100 }; n.push({ id, type: 'core', capacity: 2000, x: last.x, y: last.y + 110, layer: last.layer ?? 1 }); setDirty(true); renderTables(); };
$('#btnAddLink').onclick = () => { const l = state.net.links; l.push({ id: Math.max(0, ...l.map(x => x.id)) + 1, from: state.net.nodes[0]?.id || 1, to: state.net.nodes[1]?.id || 2, capacity: 1000 }); setDirty(true); renderTables(); };
let custRows = [];
$('#custQ').oninput = async () => { custRows = await api('/api/cust?q=' + encodeURIComponent($('#custQ').value)); $('#custPick').innerHTML = custRows.map(c => `<option value="${c.cust_id}">${c.cust_id} · ${c.cname} · ${c.tariff} · ${c.origin}</option>`).join(''); };
$('#btnAddSub').onclick = () => { const c = custRows.find(x => x.cust_id == $('#custPick').value); if (!c) return; const s = state.net.subscribers; const edge = state.net.nodes.find(n => n.type === 'edge') || state.net.nodes[0];
  s.push({ id: Math.max(0, ...s.map(x => x.id)) + 1, cust_id: c.cust_id, node: edge.id, guaranteed: +c.guaranteed, requested: +c.requested, weight: +c.weight, cname: c.cname, tariff: c.tariff }); setDirty(true); renderTables(); };
$('#btnSave').onclick = async () => { try { const { nodes, links, subscribers } = state.net; const subs = subscribers.map(({ id, cust_id, node, guaranteed, requested, weight }) => ({ id, cust_id, node, guaranteed, requested, weight }));
  await api('/api/networks/' + state.net.id, { method: 'PUT', body: JSON.stringify({ nodes, links, subscribers: subs }) }); await refreshList(state.net.id); } catch (e) { alert(e.message); } };
$('#btnRevert').onclick = () => { state.net = JSON.parse(JSON.stringify(state.orig)); setDirty(false); renderTables(); drawGraph(); };
api('/api/tariffs').then(t => $('#tTariffs tbody').innerHTML = t.map(r => `<tr><td>${r.tariff}</td><td class="num">${fmt(+r.month_fee)}</td><td class="num">${r.minutes}</td><td class="num">${fmt(+r.guaranteed)}</td><td class="num">${fmt(+r.requested)}</td><td class="num">${fmt(+r.weight)}</td></tr>`).join(''));

/* ---------- расчёт ---------- */
$('#btnCalc').onclick = async () => {
  if (!state.net) return;
  if (state.dirty && !confirm('Есть несохранённые изменения параметров. Считать по сохранённой версии?')) return;
  $('#btnCalc').disabled = true; $('#calcMsg').textContent = 'Решаем…'; $('#calcMsg').className = 'msg';
  try { state.result = await api(`/api/networks/${state.net.id}/estimate`, { method: 'POST', body: JSON.stringify({ mode: $('#mode').value, demandCap: $('#demandCap').checked }) }); }
  catch (e) { $('#calcMsg').textContent = e.message; $('#calcMsg').className = 'msg bad'; }
  $('#btnCalc').disabled = false; renderResult(); loadHistory(); refreshListQuiet();
};
async function refreshListQuiet() { const id = state.net?.id; state.list = await api('/api/networks'); const sel = $('#netSelect'); sel.innerHTML = state.list.map(n => `<option value="${n.id}">#${n.id} ${n.name} — ${n.nodes} узл., ${n.links} лин., ${n.subscribers} аб.${n.last && n.last.optimistic != null ? ` · опт ${fmt(+n.last.optimistic)} / реал ${fmt(+n.last.realistic)}` : ''}</option>`).join(''); sel.value = id; }
function renderResult() {
  const r = state.result, k = $('#kpis'), tb = $('#tRes tbody'), msg = $('#calcMsg');
  if (!r) { k.innerHTML = ''; tb.innerHTML = ''; return; }
  if (r.status !== 'ok') { msg.textContent = r.message || r.status; msg.className = 'msg bad'; k.innerHTML = ''; tb.innerHTML = ''; return; }
  msg.textContent = `Решено ${r.nSubscribers + 3} задач ЛП за ${r.elapsedMs} мс · ${r.mode === 'weighted' ? 'взвешенная' : 'равная'} реалистическая оценка · ${r.demandCap ? 'с ограничением запросом' : 'без ограничения запросом'}`; msg.className = 'msg ok';
  const subs = state.net.subscribers, bn = subs.find(s => s.id === r.bottleneck);
  k.innerHTML = `<div class="kpi"><div class="l">Оптимистическая</div><div class="v">${fmt(r.optimistic)}</div><div class="s">min по абонентам от max x<sub>ab</sub> · узкое место: ${bn?.cname || '—'}</div></div>
    <div class="kpi"><div class="l">Реалистическая v</div><div class="v">${fmt(r.realistic)}</div><div class="s">${r.mode === 'weighted' ? 'каждому ≥ v·вес тарифа' : 'каждому гарантировано ≥ v'}</div></div>
    <div class="kpi"><div class="l">Суммарный поток</div><div class="v">${fmt(r.totalFlow)}</div><div class="s">Мбит/с при реалистическом решении</div></div>
    <div class="kpi"><div class="l">Размер задачи</div><div class="v">${r.nSubscribers}/${r.nLinks}</div><div class="s">абонентов / линий (двунаправленных)</div></div>`;
  tb.innerHTML = subs.map(s => { const o = r.optimisticPerSub[s.id], f = r.subFlows[s.id], share = o ? Math.round(100 * f / o) : 0;
    return `<tr${s.id === r.bottleneck ? ' style="background:#2a1a22"' : ''}><td>${s.id}</td><td>${s.cname || s.cust_id}</td><td><span class="badge ${s.tariff}">${s.tariff}</span></td><td>${s.node}</td><td class="num">${fmt(s.guaranteed)}</td><td class="num">${fmt(o)}</td><td class="num">${fmt(f)}</td><td><div class="bar"><i style="width:${share}%"></i></div></td></tr>`; }).join('');
  drawGraph();
}
async function loadHistory() {
  if (!state.net) return;
  const h = await api(`/api/networks/${state.net.id}/results`);
  $('#tHist tbody').innerHTML = h.map(r => `<tr><td>${new Date(r.computed_at).toLocaleString('ru-RU')}</td><td>${r.mode}${r.demand_cap === 'false' ? ' <span class="badge">без запроса</span>' : ''}</td><td>${r.status}</td><td class="num">${fmt(r.optimistic && +r.optimistic)}</td><td class="num">${fmt(r.realistic && +r.realistic)}</td><td class="num">${fmt(r.total_flow && +r.total_flow)}</td><td class="num">${r.elapsed_ms}</td></tr>`).join('');
}
window.addEventListener('resize', drawGraph);
refreshList();
