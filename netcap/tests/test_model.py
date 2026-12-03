"""Проверки модели: python -m tests.test_model (без внешних зависимостей, кроме scipy)."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from app.model import Network, Node, Link, Subscriber, estimate
from app.topology import generate, degree_stats


def net_simple():
    # Internet -> 1 (шлюз, uplink 1000) -> 2 (узел доступа, S=600) -> абоненты a,b
    nodes = {1: Node(1, "gateway", 5000, 1000), 2: Node(2, "edge", 600)}
    links = [Link(1, 1, 2, 800)]
    subs = [Subscriber(1, 2, 100, 1000), Subscriber(2, 2, 50, 1000)]
    return Network(nodes, links, subs)


def test_simple():
    r = estimate(net_simple())
    assert r["status"] == "ok"
    # узкое место — узел 2 (600): оптимистическая для a: 600-50=550, для b: 600-100=500 -> min 500
    assert abs(r["optimistic_per_sub"][1] - 550) < 1e-6
    assert abs(r["optimistic_per_sub"][2] - 500) < 1e-6
    assert abs(r["optimistic"] - 500) < 1e-6
    # реалистическая: max v при x_a>=v, x_b>=v, x_a+x_b<=600 -> v=300
    assert abs(r["realistic"] - 300) < 1e-6
    assert abs(r["total_flow"] - 600) < 1e-6


def test_infeasible():
    n = net_simple()
    n.subscribers[0].contract_min = 700
    assert estimate(n)["status"] == "infeasible"


def test_generator_degree():
    for seed in range(5):
        t = generate(14, seed=seed)
        st = degree_stats(t)
        assert 2.5 <= st["avg"] <= 3.6, st
        kinds = [n["kind"] for n in t["nodes"]]
        assert kinds.count("gateway") == 3 and kinds.count("edge") >= 3


def test_sketch_example():
    import json
    d = json.load(open(os.path.join(os.path.dirname(__file__), "..", "examples", "sketch.json"), encoding="utf-8"))
    nodes = {n["node_id"]: Node(n["node_id"], n["kind"], n["capacity"], n["uplink"]) for n in d["nodes"]}
    links = [Link(i + 1, l["src"], l["dst"], l["capacity"]) for i, l in enumerate(d["links"])]
    subs = [Subscriber(i + 31, s["node_id"], s["contract_min"], s["demand_max"]) for i, s in enumerate(d["subscribers"])]
    r = estimate(Network(nodes, links, subs, use_demand_cap=False))
    assert r["status"] == "ok" and r["optimistic"] > r["realistic"] > 0
    print("sketch:", {k: r[k] for k in ("optimistic", "realistic", "total_flow")})


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("PASS", name)
