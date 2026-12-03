import { test } from 'node:test';
import assert from 'node:assert/strict';
import { estimate } from '../src/solver.js';
import { generateTopology } from '../src/generator.js';

const simple = () => ({
  nodes: [{ id: 1, type: 'gateway', capacity: 5000, uplink: 1000 }, { id: 2, type: 'edge', capacity: 600 }],
  links: [{ id: 1, from: 1, to: 2, capacity: 800 }],
  subscribers: [{ id: 1, node: 2, guaranteed: 100, requested: 1000, weight: 1 }, { id: 2, node: 2, guaranteed: 50, requested: 1000, weight: 3 }],
});

test('оптимистическая и реалистическая на ручном примере', () => {
  const r = estimate(simple());
  assert.equal(r.status, 'ok');
  assert.ok(Math.abs(r.optimisticPerSub[1] - 550) < 1e-3);
  assert.ok(Math.abs(r.optimisticPerSub[2] - 500) < 1e-3);
  assert.ok(Math.abs(r.optimistic - 500) < 1e-3);
  assert.ok(Math.abs(r.realistic - 300) < 1e-3);
  assert.ok(Math.abs(r.totalFlow - 600) < 1e-3);
});

test('взвешенная реалистическая: x1 >= v, x2 >= 3v, x1 + x2 <= 600 -> v = 150', () => {
  const r = estimate(simple(), { mode: 'weighted' });
  assert.ok(Math.abs(r.realistic - 150) < 1e-3);
});

test('невыполнимые договоры', () => {
  const n = simple(); n.subscribers[0].guaranteed = 700;
  assert.equal(estimate(n).status, 'infeasible');
});

test('генератор: средняя степень около 3, типы узлов', () => {
  for (let seed = 1; seed <= 5; seed++) {
    const t = generateTopology({ nodes: 16, gateways: 3, seed });
    assert.ok(t.meta.avgDegree >= 2.6 && t.meta.avgDegree <= 3.4, String(t.meta.avgDegree));
    assert.equal(t.nodes.filter(n => n.type === 'gateway').length, 3);
    assert.ok(t.nodes.filter(n => n.type === 'edge').length >= 3);
  }
});
