"""Генератор случайной топологии СПД: слоистый граф, большинство узлов степени ~3."""
from __future__ import annotations
import random

LINK_CAPS = [300, 500, 1000, 2000]
NODE_CAPS = [1000, 2000, 4000]


def generate(n_nodes: int, n_gateways: int = 3, seed: int | None = None, target_degree: float = 3.0) -> dict:
    rnd = random.Random(seed)
    n_nodes = max(n_nodes, n_gateways + 2)
    # разбиение на слои: шлюзы, затем слои ширины 3-4, последний слой — узлы доступа
    layers: list[list[int]] = [list(range(1, n_gateways + 1))]
    nid = n_gateways + 1
    remaining = n_nodes - n_gateways
    while remaining > 0:
        opts = [w for w in (3, 4) if remaining - w == 0 or remaining - w >= 3]
        w = rnd.choice(opts) if opts else remaining
        layers.append(list(range(nid, nid + w)))
        nid += w
        remaining -= w

    nodes, links = [], []
    for li, layer in enumerate(layers):
        w = len(layer)
        for pi, k in enumerate(layer):
            kind = "gateway" if li == 0 else ("edge" if li == len(layers) - 1 else "core")
            nodes.append(dict(node_id=k, kind=kind, layer=li,
                              capacity=rnd.choice(NODE_CAPS) if kind != "gateway" else 4000,
                              uplink=3000 if kind == "gateway" else None,
                              pos_x=li * 220, pos_y=(pi - (w - 1) / 2) * 140))

    edges: set[tuple[int, int]] = set()

    def pos(layer: list[int], k: int) -> float:
        w = len(layer)
        return 0.5 if w == 1 else layer.index(k) / (w - 1)

    def nearest(layer: list[int], p: float, exclude: set[int]) -> int | None:
        cands = [k for k in layer if k not in exclude]
        return min(cands, key=lambda k: abs(pos(layer, k) - p)) if cands else None

    # 1) каждый узел следующего слоя получает входящую линию от ближайшего узла предыдущего слоя
    for li in range(1, len(layers)):
        prev, cur = layers[li - 1], layers[li]
        for k in cur:
            s = nearest(prev, pos(cur, k), set())
            edges.add((s, k))
        # 2) каждый узел предыдущего слоя имеет хотя бы одну исходящую
        for s in prev:
            if not any(e[0] == s for e in edges):
                edges.add((s, nearest(cur, pos(prev, s), set())))

    # 3) добираем линии до средней степени target_degree (m = deg*n/2)
    target_m = int(round(target_degree * n_nodes / 2))
    tries = 0
    while len(edges) < target_m and tries < 1000:
        tries += 1
        li = rnd.randrange(1, len(layers))
        prev, cur = layers[li - 1], layers[li]
        k = rnd.choice(cur)
        already = {e[0] for e in edges if e[1] == k}
        s = nearest(prev, pos(cur, k) + rnd.uniform(-0.4, 0.4), already)
        if s is not None:
            edges.add((s, k))

    for i, (s, d) in enumerate(sorted(edges), start=1):
        links.append(dict(link_id=i, src=s, dst=d, capacity=rnd.choice(LINK_CAPS)))

    return {"nodes": nodes, "links": links, "layers": layers}


def degree_stats(topo: dict) -> dict:
    deg: dict[int, int] = {n["node_id"]: 0 for n in topo["nodes"]}
    for l in topo["links"]:
        deg[l["src"]] += 1; deg[l["dst"]] += 1
    hist: dict[int, int] = {}
    for d in deg.values():
        hist[d] = hist.get(d, 0) + 1
    return {"avg": sum(deg.values()) / len(deg), "hist": dict(sorted(hist.items()))}
