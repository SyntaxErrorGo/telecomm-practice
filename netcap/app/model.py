"""
Модель оценки пропускной способности сети передачи данных (СПД).

Переменные: потоки x_ij по линиям (от шлюзов к абонентам) и потоки доступа
x_(k,ab) от узла доступа k к абоненту ab.

Ограничения (по конспекту занятий):
  * линия:         0 <= x_ij <= c_ij
  * узел k:        баланс  sum_i x_ik = sum_j x_kj   (транзит + абонентские отводы)
                   мощность sum_i x_ik <= S_k        (для шлюза: исходящий поток <= S_k и <= uplink)
  * абонент ab:    x_(k,ab) >= contract_ab  (договор), x_(k,ab) <= demand_ab (опционально)

Оценки:
  * оптимистическая: для каждого абонента решается своя задача  max x_ab,
    оценка сети = min по абонентам  (столько задач ЛП, сколько абонентов);
  * реалистическая: одна задача  max v  при  x_ab >= v для всех абонентов,
    затем при зафиксированном v максимизируется суммарный поток (для отображения загрузки).
"""
from __future__ import annotations

from dataclasses import dataclass, field
import time

import numpy as np
from scipy.optimize import linprog
from scipy.sparse import lil_matrix


@dataclass
class Node:
    node_id: int
    kind: str           # gateway | core | edge
    capacity: float     # S_k
    uplink: float | None = None


@dataclass
class Link:
    link_id: int
    src: int
    dst: int
    capacity: float


@dataclass
class Subscriber:
    sub_id: int
    node_id: int
    contract_min: float
    demand_max: float


@dataclass
class Network:
    nodes: dict[int, Node]
    links: list[Link]
    subscribers: list[Subscriber]
    use_demand_cap: bool = True


@dataclass
class LPSystem:
    """Общая часть задачи ЛП: матрицы ограничений и границы переменных."""
    n_links: int
    n_subs: int
    A_ub: object
    b_ub: np.ndarray
    A_eq: object
    b_eq: np.ndarray
    bounds: list[tuple[float, float | None]]
    sub_index: dict[int, int]      # sub_id -> номер переменной
    link_index: dict[int, int]     # link_id -> номер переменной
    row_labels: list[str] = field(default_factory=list)

    @property
    def n_vars(self) -> int:
        return self.n_links + self.n_subs


def build_system(net: Network) -> LPSystem:
    nl, ns = len(net.links), len(net.subscribers)
    nv = nl + ns
    link_index = {l.link_id: i for i, l in enumerate(net.links)}
    sub_index = {s.sub_id: nl + j for j, s in enumerate(net.subscribers)}

    # границы переменных
    bounds: list[tuple[float, float | None]] = [(0.0, float(l.capacity)) for l in net.links]
    for s in net.subscribers:
        hi = float(s.demand_max) if net.use_demand_cap else None
        bounds.append((float(s.contract_min), hi))

    in_vars: dict[int, list[int]] = {k: [] for k in net.nodes}
    out_vars: dict[int, list[int]] = {k: [] for k in net.nodes}
    for l in net.links:
        out_vars[l.src].append(link_index[l.link_id])
        in_vars[l.dst].append(link_index[l.link_id])
    for s in net.subscribers:
        out_vars[s.node_id].append(sub_index[s.sub_id])

    ub_rows, ub_b, labels = [], [], []
    eq_rows, eq_b = [], []
    for k, node in net.nodes.items():
        if node.kind == "gateway":
            # исходящий поток шлюза ограничен его мощностью и внешним каналом
            cap = float(node.capacity)
            if node.uplink is not None:
                cap = min(cap, float(node.uplink))
            ub_rows.append(out_vars[k]); ub_b.append(cap); labels.append(f"node {k} cap")
        else:
            # баланс: sum_in - sum_out = 0
            eq_rows.append((in_vars[k], out_vars[k])); eq_b.append(0.0)
            ub_rows.append(in_vars[k]); ub_b.append(float(node.capacity)); labels.append(f"node {k} cap")

    A_ub = lil_matrix((len(ub_rows), nv))
    for r, cols in enumerate(ub_rows):
        for c in cols:
            A_ub[r, c] = 1.0
    A_eq = lil_matrix((len(eq_rows), nv))
    for r, (ins, outs) in enumerate(eq_rows):
        for c in ins:
            A_eq[r, c] += 1.0
        for c in outs:
            A_eq[r, c] -= 1.0

    return LPSystem(nl, ns, A_ub.tocsr(), np.array(ub_b), A_eq.tocsr(), np.array(eq_b),
                    bounds, sub_index, link_index, labels)


def _solve(c, sysm: LPSystem, extra_ub=None, extra_b=None, bounds=None):
    A_ub, b_ub = sysm.A_ub, sysm.b_ub
    if extra_ub is not None:
        from scipy.sparse import vstack
        A_ub = vstack([A_ub, extra_ub]).tocsr()
        b_ub = np.concatenate([b_ub, extra_b])
    res = linprog(c, A_ub=A_ub, b_ub=b_ub,
                  A_eq=sysm.A_eq if sysm.A_eq.shape[0] else None,
                  b_eq=sysm.b_eq if sysm.A_eq.shape[0] else None,
                  bounds=bounds or sysm.bounds, method="highs")
    return res


def _flows(x, net: Network, sysm: LPSystem):
    link_flows = {l.link_id: float(x[sysm.link_index[l.link_id]]) for l in net.links}
    sub_flows = {s.sub_id: float(x[sysm.sub_index[s.sub_id]]) for s in net.subscribers}
    node_load = {}
    for k, node in net.nodes.items():
        if node.kind == "gateway":
            load = sum(link_flows[l.link_id] for l in net.links if l.src == k)
        else:
            load = sum(link_flows[l.link_id] for l in net.links if l.dst == k)
        node_load[k] = load
    return link_flows, sub_flows, node_load


def estimate(net: Network) -> dict:
    t0 = time.perf_counter()
    sysm = build_system(net)
    nv = sysm.n_vars
    result: dict = {"status": "ok", "n_vars": nv, "n_subscribers": sysm.n_subs, "n_links": sysm.n_links}

    if sysm.n_subs == 0:
        result.update(status="no_subscribers", optimistic=None, realistic=None)
        return result

    # --- проверка допустимости договоров ---
    feas = _solve(np.zeros(nv), sysm)
    if feas.status != 0:
        result.update(status="infeasible", message="Договорные минимумы абонентов невыполнимы при заданных мощностях",
                      optimistic=None, realistic=None, duration_ms=int((time.perf_counter() - t0) * 1000))
        return result

    # --- оптимистическая оценка: по задаче ЛП на каждого абонента ---
    opt_per_sub = {}
    for s in net.subscribers:
        c = np.zeros(nv); c[sysm.sub_index[s.sub_id]] = -1.0
        r = _solve(c, sysm)
        opt_per_sub[s.sub_id] = float(-r.fun) if r.status == 0 else None
    vals = [v for v in opt_per_sub.values() if v is not None]
    optimistic = min(vals) if vals else None
    opt_bottleneck = min(opt_per_sub, key=lambda k: opt_per_sub[k] if opt_per_sub[k] is not None else 1e18)

    # --- реалистическая оценка: max v, x_ab >= v  ---
    # добавляем переменную v (индекс nv): ограничения v - x_ab <= 0
    from scipy.sparse import hstack, csr_matrix
    A_ub2 = hstack([sysm.A_ub, csr_matrix((sysm.A_ub.shape[0], 1))]).tocsr()
    A_eq2 = hstack([sysm.A_eq, csr_matrix((sysm.A_eq.shape[0], 1))]).tocsr() if sysm.A_eq.shape[0] else sysm.A_eq
    rows = lil_matrix((sysm.n_subs, nv + 1))
    for j, s in enumerate(net.subscribers):
        rows[j, sysm.sub_index[s.sub_id]] = -1.0
        rows[j, nv] = 1.0
    from scipy.sparse import vstack
    A_ub2 = vstack([A_ub2, rows.tocsr()]).tocsr()
    b_ub2 = np.concatenate([sysm.b_ub, np.zeros(sysm.n_subs)])
    c2 = np.zeros(nv + 1); c2[nv] = -1.0
    bounds2 = sysm.bounds + [(0.0, None)]
    r2 = linprog(c2, A_ub=A_ub2, b_ub=b_ub2,
                 A_eq=A_eq2 if sysm.A_eq.shape[0] else None,
                 b_eq=sysm.b_eq if sysm.A_eq.shape[0] else None,
                 bounds=bounds2, method="highs")
    realistic = float(-r2.fun) if r2.status == 0 else None

    # второй этап: при x_ab >= v максимизируем суммарный поток абонентам (для картины загрузки)
    link_flows = sub_flows = node_load = None
    total_flow = None
    if realistic is not None:
        bounds3 = list(sysm.bounds)
        for s in net.subscribers:
            lo, hi = bounds3[sysm.sub_index[s.sub_id]]
            bounds3[sysm.sub_index[s.sub_id]] = (max(lo, realistic - 1e-9), hi)
        c3 = np.zeros(nv)
        for s in net.subscribers:
            c3[sysm.sub_index[s.sub_id]] = -1.0
        r3 = _solve(c3, sysm, bounds=bounds3)
        x = r3.x if r3.status == 0 else r2.x[:nv]
        link_flows, sub_flows, node_load = _flows(x, net, sysm)
        total_flow = float(sum(sub_flows.values()))

    result.update(
        optimistic=optimistic,
        optimistic_bottleneck_sub=opt_bottleneck,
        optimistic_per_sub=opt_per_sub,
        realistic=realistic,
        total_flow=total_flow,
        link_flows=link_flows,
        sub_flows=sub_flows,
        node_load=node_load,
        duration_ms=int((time.perf_counter() - t0) * 1000),
    )
    return result
