/**
 * Решатель оценок пропускной способности (вариант 2).
 * Отличия от варианта 1: линии двунаправленные (на каждую линию две переменные f_ij и f_ji,
 * f_ij + f_ji <= c), поток входит в сеть через шлюзы из «Интернета», выходит к абонентам.
 * Реалистическая оценка бывает равной (x_ab >= v) и взвешенной (x_ab >= v * w_ab).
 * Используется симплекс-метод из javascript-lp-solver.
 */
import solver from 'javascript-lp-solver';

const EPS = 1e-7;

/** Строит общие ограничения и переменные модели. */
export function buildModel(net, { demandCap = true } = {}) {
  const constraints = {};
  const variables = {};
  const nodeById = new Map(net.nodes.map(n => [n.id, n]));

  const addVar = (name, coefs) => { variables[name] = coefs; };
  const inflow = {}, outflow = {};
  const touch = (k) => { inflow[k] ??= []; outflow[k] ??= []; };

  // переменные линий: f_{link}_{a}_{b} в обе стороны
  for (const l of net.links) {
    touch(l.from); touch(l.to);
    constraints[`cap_l${l.id}`] = { max: l.capacity };
    const fwd = `f_${l.id}_${l.from}_${l.to}`, bwd = `f_${l.id}_${l.to}_${l.from}`;
    addVar(fwd, { [`cap_l${l.id}`]: 1 });
    addVar(bwd, { [`cap_l${l.id}`]: 1 });
    outflow[l.from].push(fwd); inflow[l.to].push(fwd);
    outflow[l.to].push(bwd); inflow[l.from].push(bwd);
  }
  // входы из Интернета через шлюзы
  for (const n of net.nodes) {
    touch(n.id);
    if (n.type === 'gateway') {
      const v = `in_${n.id}`;
      constraints[`uplink_${n.id}`] = { max: n.uplink ?? n.capacity };
      addVar(v, { [`uplink_${n.id}`]: 1 });
      inflow[n.id].push(v);
    }
  }
  // отводы абонентам
  for (const s of net.subscribers) {
    const v = `sub_${s.id}`;
    const c = { min: s.guaranteed ?? 0 };
    if (demandCap && s.requested != null) c.max = s.requested;
    constraints[`sub_${s.id}`] = c;
    addVar(v, { [`sub_${s.id}`]: 1 });
    touch(s.node);
    outflow[s.node].push(v);
  }
  // узлы: баланс и мощность (по входящему потоку)
  for (const n of net.nodes) {
    constraints[`bal_${n.id}`] = { equal: 0 };
    constraints[`cap_n${n.id}`] = { max: n.capacity };
    for (const v of inflow[n.id]) { variables[v][`bal_${n.id}`] = 1; variables[v][`cap_n${n.id}`] = 1; }
    for (const v of outflow[n.id]) { variables[v][`bal_${n.id}`] = (variables[v][`bal_${n.id}`] || 0) - 1; }
  }
  return { constraints, variables, nodeById };
}

function solve(model, objective, opType = 'max') {
  const variables = {};
  for (const [name, coefs] of Object.entries(model.variables)) {
    variables[name] = { ...coefs, obj: objective[name] || 0 };
  }
  const res = solver.Solve({ optimize: 'obj', opType, constraints: model.constraints, variables });
  return res;
}

export function estimate(net, { demandCap = true, mode = 'equal' } = {}) {
  const t0 = performance.now();
  const base = buildModel(net, { demandCap });
  const out = { status: 'ok', mode, demandCap, nSubscribers: net.subscribers.length, nLinks: net.links.length };
  if (!net.subscribers.length) return { ...out, status: 'no_subscribers' };

  // допустимость договоров
  const feas = solve(base, {});
  if (!feas.feasible) {
    return { ...out, status: 'infeasible', message: 'Договорные минимумы невыполнимы при заданных мощностях', elapsedMs: Math.round(performance.now() - t0) };
  }

  // оптимистическая: max x_ab для каждого абонента
  const perSub = {};
  for (const s of net.subscribers) {
    const r = solve(base, { [`sub_${s.id}`]: 1 });
    perSub[s.id] = r.feasible ? +(r.result).toFixed(4) : null;
  }
  const vals = Object.entries(perSub).filter(([, v]) => v != null);
  vals.sort((a, b) => a[1] - b[1]);
  out.optimistic = vals.length ? vals[0][1] : null;
  out.bottleneck = vals.length ? +vals[0][0] : null;
  out.optimisticPerSub = perSub;

  // реалистическая: max v, x_ab >= v * w_ab
  const w = Object.fromEntries(net.subscribers.map(s => [s.id, mode === 'weighted' ? (s.weight || 1) : 1]));
  const m2 = { constraints: { ...base.constraints }, variables: {} };
  for (const [k, v] of Object.entries(base.variables)) m2.variables[k] = { ...v };
  m2.variables.v = {};
  for (const s of net.subscribers) {
    m2.constraints[`fair_${s.id}`] = { max: 0 };          // v*w - x_ab <= 0
    m2.variables.v[`fair_${s.id}`] = w[s.id];
    m2.variables[`sub_${s.id}`][`fair_${s.id}`] = -1;
  }
  const r2 = solve(m2, { v: 1 });
  out.realistic = r2.feasible ? +r2.result.toFixed(4) : null;

  // распределение потоков при x_ab >= v*w_ab: максимум суммарного потока
  if (out.realistic != null) {
    const m3 = { constraints: { ...base.constraints }, variables: {} };
    for (const [k, v] of Object.entries(base.variables)) m3.variables[k] = { ...v };
    const obj = {};
    for (const s of net.subscribers) {
      const c = { ...m3.constraints[`sub_${s.id}`] };
      c.min = Math.max(c.min || 0, out.realistic * w[s.id] - EPS);
      m3.constraints[`sub_${s.id}`] = c;
      obj[`sub_${s.id}`] = 1;
    }
    const r3 = solve(m3, obj);
    const sol = r3.feasible ? r3 : r2;
    out.subFlows = Object.fromEntries(net.subscribers.map(s => [s.id, +(sol[`sub_${s.id}`] || 0).toFixed(4)]));
    out.linkFlows = {};
    for (const l of net.links) {
      const f = sol[`f_${l.id}_${l.from}_${l.to}`] || 0, b = sol[`f_${l.id}_${l.to}_${l.from}`] || 0;
      out.linkFlows[l.id] = { forward: +f.toFixed(4), backward: +b.toFixed(4), load: +(f + b).toFixed(4) };
    }
    out.nodeLoad = {};
    for (const n of net.nodes) {
      let load = n.type === 'gateway' ? (sol[`in_${n.id}`] || 0) : 0;
      for (const l of net.links) {
        if (l.to === n.id) load += sol[`f_${l.id}_${l.from}_${l.to}`] || 0;
        if (l.from === n.id) load += sol[`f_${l.id}_${l.to}_${l.from}`] || 0;
      }
      out.nodeLoad[n.id] = +load.toFixed(4);
    }
    out.totalFlow = +Object.values(out.subFlows).reduce((a, b) => a + b, 0).toFixed(4);
  }
  out.elapsedMs = Math.round(performance.now() - t0);
  return out;
}
