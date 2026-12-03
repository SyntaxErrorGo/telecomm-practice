import express from 'express';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { pool, q, initSchema } from './db.js';
import { estimate } from './solver.js';
import { generateTopology } from './generator.js';

const here = dirname(fileURLToPath(import.meta.url));
const app = express();
app.use(express.json({ limit: '5mb' }));
app.use(express.static(join(here, '..', 'public')));

const wrap = fn => (req, res) => fn(req, res).catch(e => res.status(e.status || 500).json({ error: e.message }));
const notFound = () => Object.assign(new Error('Сеть не найдена'), { status: 404 });

async function loadNetwork(id) {
  const [row] = await q('SELECT * FROM netcap2.network WHERE id=$1', [id]);
  if (!row) throw notFound();
  return row;
}
async function saveDoc(id, doc) {
  await q('UPDATE netcap2.network SET doc=$2 WHERE id=$1', [id, doc]);
}
async function enrich(row) {
  const subs = await q('SELECT * FROM netcap2.v_subscribers WHERE network_id=$1 ORDER BY sub_id', [row.id]);
  const info = Object.fromEntries(subs.map(s => [s.sub_id, s]));
  const doc = row.doc;
  doc.subscribers = (doc.subscribers || []).map(s => ({ ...s, ...(info[s.id] ? { cname: info[s.id].cname, tariff: info[s.id].tariff, origin: info[s.id].origin } : {}) }));
  return { id: row.id, name: row.name, created_at: row.created_at, updated_at: row.updated_at, ...doc };
}

app.get('/api/networks', wrap(async (_req, res) => {
  res.json(await q(`SELECT n.id, n.name, n.created_at, n.updated_at,
      jsonb_array_length(n.doc->'nodes') AS nodes, jsonb_array_length(n.doc->'links') AS links,
      jsonb_array_length(n.doc->'subscribers') AS subscribers, n.doc->'meta' AS meta,
      (SELECT jsonb_build_object('optimistic', r.optimistic, 'realistic', r.realistic, 'mode', r.mode, 'status', r.status)
         FROM netcap2.result r WHERE r.network_id = n.id ORDER BY r.id DESC LIMIT 1) AS last
    FROM netcap2.network n ORDER BY n.id DESC`));
}));

app.post('/api/networks/generate', wrap(async (req, res) => {
  const { name = 'Сеть', nodes = 14, gateways = 3, subscribers = 24, seed, degree = 3, tariff } = req.body || {};
  const topo = generateTopology({ nodes: +nodes, gateways: +gateways, seed: seed == null || seed === '' ? undefined : +seed, degree: +degree });
  const edges = topo.nodes.filter(n => n.type === 'edge').map(n => n.id);
  const custs = await q(`SELECT c.cust_id, p.guaranteed, p.requested, p.weight FROM public.cust c
      JOIN netcap2.tariff_profile p USING (tariff) ${tariff ? 'WHERE c.tariff = $2' : ''}
      ORDER BY random() LIMIT $1`, tariff ? [+subscribers, tariff] : [+subscribers]);
  const subs = custs.map((c, i) => ({ id: i + 1, cust_id: c.cust_id, node: edges[i % edges.length],
    guaranteed: +c.guaranteed, requested: +c.requested, weight: +c.weight }));
  const doc = { nodes: topo.nodes, links: topo.links, subscribers: subs, meta: { ...topo.meta, generator: 'growth', params: req.body } };
  const [row] = await q('INSERT INTO netcap2.network(name, doc) VALUES ($1,$2) RETURNING *', [name, doc]);
  res.json(await enrich(row));
}));

app.post('/api/networks', wrap(async (req, res) => {
  const { name = 'Импорт', nodes = [], links = [], subscribers = [], meta = {} } = req.body || {};
  const [row] = await q('INSERT INTO netcap2.network(name, doc) VALUES ($1,$2) RETURNING *',
    [name, { nodes, links, subscribers, meta: { ...meta, source: 'import' } }]);
  res.json(await enrich(row));
}));

app.get('/api/networks/:id', wrap(async (req, res) => res.json(await enrich(await loadNetwork(req.params.id)))));
app.delete('/api/networks/:id', wrap(async (req, res) => { await q('DELETE FROM netcap2.network WHERE id=$1', [req.params.id]); res.json({ ok: true }); }));

// Полная замена документа (параметры редактируются в таблицах на клиенте и сохраняются одной операцией)
app.put('/api/networks/:id', wrap(async (req, res) => {
  const row = await loadNetwork(req.params.id);
  const { name, nodes, links, subscribers, meta } = req.body;
  const doc = { nodes: nodes ?? row.doc.nodes, links: links ?? row.doc.links, subscribers: subscribers ?? row.doc.subscribers, meta: meta ?? row.doc.meta };
  for (const s of doc.subscribers) if (s.requested != null && +s.requested < +s.guaranteed) throw Object.assign(new Error(`Абонент ${s.id}: запрос меньше договора`), { status: 400 });
  await q('UPDATE netcap2.network SET doc=$2, name=COALESCE($3, name) WHERE id=$1', [row.id, doc, name ?? null]);
  res.json(await enrich(await loadNetwork(row.id)));
}));

app.get('/api/cust', wrap(async (req, res) => {
  const s = `%${req.query.q || ''}%`;
  res.json(await q(`SELECT c.cust_id, c.cname, c.tariff, c.origin, p.guaranteed, p.requested, p.weight
      FROM public.cust c JOIN netcap2.tariff_profile p USING (tariff)
     WHERE c.cname ILIKE $1 OR c.cust_id::text = $2 ORDER BY c.cust_id LIMIT 15`, [s, req.query.q || '']));
}));
app.get('/api/tariffs', wrap(async (_req, res) => res.json(await q('SELECT * FROM netcap2.tariff_profile JOIN public.tariffs USING (tariff) ORDER BY guaranteed'))));

app.post('/api/networks/:id/estimate', wrap(async (req, res) => {
  const row = await loadNetwork(req.params.id);
  const { mode = 'equal', demandCap = true } = req.body || {};
  const r = estimate(row.doc, { mode, demandCap });
  await q(`INSERT INTO netcap2.result(network_id, mode, status, optimistic, realistic, total_flow, elapsed_ms, payload)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`, [row.id, mode, r.status, r.optimistic ?? null, r.realistic ?? null, r.totalFlow ?? null, r.elapsedMs ?? 0, r]);
  res.json(r);
}));
app.get('/api/networks/:id/results', wrap(async (req, res) =>
  res.json(await q('SELECT id, computed_at, mode, status, optimistic, realistic, total_flow, elapsed_ms, payload->>\'demandCap\' AS demand_cap FROM netcap2.result WHERE network_id=$1 ORDER BY id DESC LIMIT 30', [req.params.id]))));

const port = process.env.PORT || 8078;
initSchema().then(() => app.listen(port, '127.0.0.1', () => console.log(`netcap-node: http://127.0.0.1:${port}`)))
  .catch(e => { console.error('Не удалось инициализировать БД:', e.message); process.exit(1); });
