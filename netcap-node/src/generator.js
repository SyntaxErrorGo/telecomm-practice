/**
 * Генератор топологии (вариант 2): растущий случайный граф.
 * Начинаем со шлюзов, каждый новый узел присоединяется к 1–3 существующим узлам,
 * предпочитая узлы с малой степенью, пока средняя степень не станет ≈ 3.
 * Узлы доступа — самые удалённые (по BFS) от шлюзов.
 */
export function mulberry32(seed) {
  let a = seed >>> 0;
  return () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

export function generateTopology({ nodes: N = 14, gateways: G = 3, seed = Date.now() % 1e9, degree = 3 } = {}) {
  const rnd = mulberry32(seed);
  const pick = arr => arr[Math.floor(rnd() * arr.length)];
  const deg = new Map();
  const links = [];
  const nodes = [];
  for (let i = 1; i <= N; i++) { nodes.push({ id: i }); deg.set(i, 0); }
  const addLink = (a, b) => {
    if (a === b || links.some(l => (l.from === a && l.to === b) || (l.from === b && l.to === a))) return false;
    links.push({ id: links.length + 1, from: a, to: b, capacity: pick([500, 1000, 2000]) });
    deg.set(a, deg.get(a) + 1); deg.set(b, deg.get(b) + 1);
    return true;
  };
  // рост: узел i присоединяется к k существующим узлам с наименьшей степенью (с шумом)
  for (let i = G + 1; i <= N; i++) {
    const existing = nodes.filter(n => n.id < i).map(n => n.id);
    const k = Math.min(existing.length, 1 + (rnd() < 0.6 ? 1 : 0));
    const sorted = existing.slice().sort((a, b) => (deg.get(a) + rnd()) - (deg.get(b) + rnd()));
    for (let j = 0; j < k; j++) addLink(sorted[j], i);
  }
  // добираем до средней степени
  const targetLinks = Math.round(degree * N / 2);
  let guard = 0;
  while (links.length < targetLinks && guard++ < 5000) {
    const low = nodes.map(n => n.id).sort((a, b) => (deg.get(a) + rnd()) - (deg.get(b) + rnd()));
    addLink(low[0], low[1 + Math.floor(rnd() * Math.min(3, low.length - 1))]);
  }
  // BFS от шлюзов → слой; последние слои — узлы доступа
  const adj = new Map(nodes.map(n => [n.id, []]));
  for (const l of links) { adj.get(l.from).push(l.to); adj.get(l.to).push(l.from); }
  const depth = new Map();
  const queue = [];
  for (let g = 1; g <= G; g++) { depth.set(g, 0); queue.push(g); }
  while (queue.length) { const u = queue.shift(); for (const v of adj.get(u)) if (!depth.has(v)) { depth.set(v, depth.get(u) + 1); queue.push(v); } }
  const maxDepth = Math.max(...depth.values());
  const edgeCount = Math.max(3, Math.round(N / 4));
  const byDepth = nodes.map(n => n.id).filter(id => id > G).sort((a, b) => depth.get(b) - depth.get(a));
  const edgeSet = new Set(byDepth.slice(0, edgeCount));
  // типы узлов
  for (const n of nodes) {
    n.layer = depth.get(n.id) ?? maxDepth;
    n.type = n.id <= G ? 'gateway' : edgeSet.has(n.id) ? 'edge' : 'core';
    n.capacity = n.type === 'gateway' ? 4000 : pick([1000, 2000, 3000]);
    if (n.type === 'gateway') n.uplink = 2500;
  }
  layout(nodes);
  const degHist = {};
  for (const d of deg.values()) degHist[d] = (degHist[d] || 0) + 1;
  return { nodes, links, meta: { seed, avgDegree: +(2 * links.length / N).toFixed(2), degHist } };
}

/** Раскладка: шлюзы — первый столбец, транзитные узлы — столбцы по глубине BFS не выше 5 узлов,
 *  узлы доступа — последний столбец с запасом места под абонентов. */
export function layout(nodes, { colW = 200, rowH = 100, maxRows = 5, edgeRowH = 230 } = {}) {
  const gws = nodes.filter(n => n.type === 'gateway');
  const edges = nodes.filter(n => n.type === 'edge');
  const cores = nodes.filter(n => n.type === 'core').sort((a, b) => (a.layer - b.layer) || (a.id - b.id));
  const columns = [gws];
  let cur = [], curDepth = null;
  for (const n of cores) {
    if (cur.length >= maxRows || (curDepth !== null && n.layer !== curDepth && cur.length >= 3)) { columns.push(cur); cur = []; }
    cur.push(n); curDepth = n.layer;
  }
  if (cur.length) columns.push(cur);
  columns.push(edges);
  const H = Math.max(...columns.map((c, i) => c.length * (i === columns.length - 1 ? edgeRowH : rowH)));
  columns.forEach((col, ci) => {
    const rh = ci === columns.length - 1 ? edgeRowH : rowH;
    const top = (H - col.length * rh) / 2;
    col.forEach((n, ri) => { n.x = 120 + ci * colW; n.y = top + rh * (ri + 0.5); });
  });
}
