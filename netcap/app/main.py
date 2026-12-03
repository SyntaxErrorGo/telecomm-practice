"""REST API + статика для приложения оценки пропускной способности СПД."""
from __future__ import annotations
import json, os, random
from typing import Optional

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field
from psycopg.types.json import Jsonb
from psycopg.errors import IntegrityError

from . import db
from .model import Network, Node, Link, Subscriber, estimate
from .topology import generate, degree_stats

app = FastAPI(title="Оценка пропускной способности СПД", version="1.0")
STATIC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "static")


@app.exception_handler(IntegrityError)
def _integrity(_, exc: IntegrityError):
    from fastapi.responses import JSONResponse
    return JSONResponse(status_code=400, content={"detail": f"Нарушено ограничение БД: {exc.diag.message_primary}"})


@app.on_event("startup")
def _startup():
    db.init_schema()


# ---------- модели запросов ----------
class GenerateReq(BaseModel):
    name: str = "Сеть"
    n_nodes: int = Field(14, ge=5, le=200)
    n_gateways: int = Field(3, ge=1, le=10)
    n_subscribers: int = Field(30, ge=0, le=2000)
    seed: Optional[int] = None
    target_degree: float = Field(3.0, ge=2.0, le=6.0)
    cust_filter: Optional[str] = None  # фильтр по тарифу / origin, напр. "tariff=Maxi"


class NodeIn(BaseModel):
    node_id: int
    kind: str
    capacity: float
    uplink: Optional[float] = None
    layer: int = 0
    pos_x: float = 0
    pos_y: float = 0


class LinkIn(BaseModel):
    src: int
    dst: int
    capacity: float


class SubIn(BaseModel):
    cust_id: int
    node_id: int
    contract_min: float
    demand_max: float


class ImportReq(BaseModel):
    name: str
    nodes: list[NodeIn]
    links: list[LinkIn]
    subscribers: list[SubIn] = []


class NodePatch(BaseModel):
    capacity: Optional[float] = None
    uplink: Optional[float] = None
    kind: Optional[str] = None
    pos_x: Optional[float] = None
    pos_y: Optional[float] = None


class LinkPatch(BaseModel):
    capacity: float


class SubPatch(BaseModel):
    contract_min: Optional[float] = None
    demand_max: Optional[float] = None
    node_id: Optional[int] = None


class EstimateReq(BaseModel):
    use_demand_cap: bool = True
    save: bool = True


# ---------- вспомогательные ----------
def _load_topology(con, topo_id: int) -> dict:
    t = con.execute("SELECT * FROM net_topology WHERE topo_id=%s", (topo_id,)).fetchone()
    if not t:
        raise HTTPException(404, "topology not found")
    nodes = con.execute("SELECT * FROM net_node WHERE topo_id=%s ORDER BY node_id", (topo_id,)).fetchall()
    links = con.execute("SELECT * FROM net_link WHERE topo_id=%s ORDER BY link_id", (topo_id,)).fetchall()
    subs = con.execute("SELECT * FROM v_net_subscriber WHERE topo_id=%s ORDER BY sub_id", (topo_id,)).fetchall()
    for r in nodes + links + subs:
        for k, v in list(r.items()):
            if hasattr(v, "quantize"):
                r[k] = float(v)
    t["created_at"] = t["created_at"].isoformat()
    return {"topology": t, "nodes": nodes, "links": links, "subscribers": subs}


def _to_network(data: dict, use_demand_cap: bool) -> Network:
    nodes = {n["node_id"]: Node(n["node_id"], n["kind"], n["capacity"], n["uplink"]) for n in data["nodes"]}
    links = [Link(l["link_id"], l["src"], l["dst"], l["capacity"]) for l in data["links"]]
    subs = [Subscriber(s["sub_id"], s["node_id"], s["contract_min"], s["demand_max"]) for s in data["subscribers"]]
    return Network(nodes, links, subs, use_demand_cap)


def _insert_topology(con, name: str, params: dict, nodes: list[dict], links: list[dict], subs: list[dict]) -> int:
    topo_id = con.execute("INSERT INTO net_topology(name, params) VALUES (%s,%s) RETURNING topo_id",
                          (name, Jsonb(params))).fetchone()["topo_id"]
    con.cursor().executemany(
        "INSERT INTO net_node(topo_id,node_id,kind,capacity,uplink,layer,pos_x,pos_y) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
        [(topo_id, n["node_id"], n["kind"], n["capacity"], n.get("uplink"), n.get("layer", 0),
          n.get("pos_x", 0), n.get("pos_y", 0)) for n in nodes])
    con.cursor().executemany(
        "INSERT INTO net_link(topo_id,src,dst,capacity) VALUES (%s,%s,%s,%s)",
        [(topo_id, l["src"], l["dst"], l["capacity"]) for l in links])
    con.cursor().executemany(
        "INSERT INTO net_subscriber(topo_id,cust_id,node_id,contract_min,demand_max) VALUES (%s,%s,%s,%s,%s)",
        [(topo_id, s["cust_id"], s["node_id"], s["contract_min"], s["demand_max"]) for s in subs])
    return topo_id


# ---------- API ----------
@app.get("/")
def index():
    return FileResponse(os.path.join(STATIC, "index.html"))


@app.get("/api/topologies")
def list_topologies():
    with db.connect() as con:
        rows = con.execute("""
            SELECT t.topo_id, t.name, t.created_at, t.params,
                   (SELECT COUNT(*) FROM net_node n WHERE n.topo_id=t.topo_id) AS n_nodes,
                   (SELECT COUNT(*) FROM net_link l WHERE l.topo_id=t.topo_id) AS n_links,
                   (SELECT COUNT(*) FROM net_subscriber s WHERE s.topo_id=t.topo_id) AS n_subscribers,
                   (SELECT row_to_json(e) FROM (SELECT optimistic, realistic, status, computed_at
                        FROM net_estimate e WHERE e.topo_id=t.topo_id ORDER BY est_id DESC LIMIT 1) e) AS last_estimate
              FROM net_topology t ORDER BY topo_id DESC""").fetchall()
        for r in rows:
            r["created_at"] = r["created_at"].isoformat()
        return rows


@app.post("/api/topologies/generate")
def generate_topology(req: GenerateReq):
    topo = generate(req.n_nodes, req.n_gateways, req.seed, req.target_degree)
    rnd = random.Random(req.seed)
    edge_nodes = [n["node_id"] for n in topo["nodes"] if n["kind"] == "edge"]
    with db.connect() as con:
        where, args = "", []
        if req.cust_filter and "=" in req.cust_filter:
            col, val = req.cust_filter.split("=", 1)
            if col.strip() in ("tariff", "origin", "gender"):
                where, args = f"WHERE c.{col.strip()} = %s", [val.strip()]
        custs = con.execute(f"""
            SELECT c.cust_id, b.contract_min, b.demand_max
              FROM cust c JOIN net_tariff_band b USING (tariff) {where}
             ORDER BY random() LIMIT %s""", args + [req.n_subscribers]).fetchall()
        subs = [dict(cust_id=c["cust_id"], node_id=rnd.choice(edge_nodes),
                     contract_min=float(c["contract_min"]), demand_max=float(c["demand_max"])) for c in custs]
        params = req.model_dump() | {"degree": degree_stats(topo)}
        topo_id = _insert_topology(con, req.name, params, topo["nodes"], topo["links"], subs)
        con.commit()
        return _load_topology(con, topo_id)


@app.post("/api/topologies/import")
def import_topology(req: ImportReq):
    with db.connect() as con:
        topo_id = _insert_topology(con, req.name, {"source": "import"},
                                   [n.model_dump() for n in req.nodes],
                                   [l.model_dump() for l in req.links],
                                   [s.model_dump() for s in req.subscribers])
        con.commit()
        return _load_topology(con, topo_id)


@app.get("/api/topologies/{topo_id}")
def get_topology(topo_id: int):
    with db.connect() as con:
        return _load_topology(con, topo_id)


@app.delete("/api/topologies/{topo_id}")
def delete_topology(topo_id: int):
    with db.connect() as con:
        con.execute("DELETE FROM net_topology WHERE topo_id=%s", (topo_id,))
        con.commit()
    return {"ok": True}


@app.patch("/api/topologies/{topo_id}/nodes/{node_id}")
def patch_node(topo_id: int, node_id: int, p: NodePatch):
    sets = {k: v for k, v in p.model_dump().items() if v is not None}
    if not sets:
        return {"ok": True}
    with db.connect() as con:
        con.execute(f"UPDATE net_node SET {', '.join(f'{k}=%s' for k in sets)} WHERE topo_id=%s AND node_id=%s",
                    (*sets.values(), topo_id, node_id))
        con.commit()
    return {"ok": True}


@app.post("/api/topologies/{topo_id}/nodes")
def add_node(topo_id: int, n: NodeIn):
    with db.connect() as con:
        con.execute("INSERT INTO net_node(topo_id,node_id,kind,capacity,uplink,layer,pos_x,pos_y) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)",
                    (topo_id, n.node_id, n.kind, n.capacity, n.uplink, n.layer, n.pos_x, n.pos_y))
        con.commit()
    return {"ok": True}


@app.delete("/api/topologies/{topo_id}/nodes/{node_id}")
def delete_node(topo_id: int, node_id: int):
    with db.connect() as con:
        con.execute("DELETE FROM net_node WHERE topo_id=%s AND node_id=%s", (topo_id, node_id))
        con.commit()
    return {"ok": True}


@app.post("/api/topologies/{topo_id}/links")
def add_link(topo_id: int, l: LinkIn):
    with db.connect() as con:
        r = con.execute("INSERT INTO net_link(topo_id,src,dst,capacity) VALUES (%s,%s,%s,%s) RETURNING link_id",
                        (topo_id, l.src, l.dst, l.capacity)).fetchone()
        con.commit()
    return r


@app.patch("/api/topologies/{topo_id}/links/{link_id}")
def patch_link(topo_id: int, link_id: int, p: LinkPatch):
    with db.connect() as con:
        con.execute("UPDATE net_link SET capacity=%s WHERE topo_id=%s AND link_id=%s", (p.capacity, topo_id, link_id))
        con.commit()
    return {"ok": True}


@app.delete("/api/topologies/{topo_id}/links/{link_id}")
def delete_link(topo_id: int, link_id: int):
    with db.connect() as con:
        con.execute("DELETE FROM net_link WHERE topo_id=%s AND link_id=%s", (topo_id, link_id))
        con.commit()
    return {"ok": True}


@app.post("/api/topologies/{topo_id}/subscribers")
def add_subscriber(topo_id: int, s: SubIn):
    with db.connect() as con:
        r = con.execute("INSERT INTO net_subscriber(topo_id,cust_id,node_id,contract_min,demand_max) VALUES (%s,%s,%s,%s,%s) RETURNING sub_id",
                        (topo_id, s.cust_id, s.node_id, s.contract_min, s.demand_max)).fetchone()
        con.commit()
    return r


@app.patch("/api/topologies/{topo_id}/subscribers/{sub_id}")
def patch_subscriber(topo_id: int, sub_id: int, p: SubPatch):
    sets = {k: v for k, v in p.model_dump().items() if v is not None}
    if not sets:
        return {"ok": True}
    with db.connect() as con:
        con.execute(f"UPDATE net_subscriber SET {', '.join(f'{k}=%s' for k in sets)} WHERE topo_id=%s AND sub_id=%s",
                    (*sets.values(), topo_id, sub_id))
        con.commit()
    return {"ok": True}


@app.delete("/api/topologies/{topo_id}/subscribers/{sub_id}")
def delete_subscriber(topo_id: int, sub_id: int):
    with db.connect() as con:
        con.execute("DELETE FROM net_subscriber WHERE topo_id=%s AND sub_id=%s", (topo_id, sub_id))
        con.commit()
    return {"ok": True}


@app.get("/api/cust/search")
def cust_search(q: str = "", limit: int = 20):
    with db.connect() as con:
        rows = con.execute("""
            SELECT c.cust_id, c.cname, c.origin, c.tariff, b.contract_min, b.demand_max
              FROM cust c JOIN net_tariff_band b USING (tariff)
             WHERE c.cname ILIKE %s OR c.cust_id::text = %s
             ORDER BY c.cust_id LIMIT %s""", (f"%{q}%", q, limit)).fetchall()
        for r in rows:
            r["contract_min"] = float(r["contract_min"]); r["demand_max"] = float(r["demand_max"])
        return rows


@app.get("/api/tariff_bands")
def tariff_bands():
    with db.connect() as con:
        rows = con.execute("SELECT t.tariff, t.month_fee, t.minutes, t.min_fee, b.contract_min, b.demand_max "
                           "FROM tariffs t JOIN net_tariff_band b USING (tariff) ORDER BY b.contract_min").fetchall()
        return [{k: (float(v) if hasattr(v, "quantize") else v) for k, v in r.items()} for r in rows]


@app.post("/api/topologies/{topo_id}/estimate")
def run_estimate(topo_id: int, req: EstimateReq):
    with db.connect() as con:
        data = _load_topology(con, topo_id)
        res = estimate(_to_network(data, req.use_demand_cap))
        res["use_demand_cap"] = req.use_demand_cap
        if req.save:
            con.execute("""INSERT INTO net_estimate(topo_id,status,optimistic,realistic,total_flow,duration_ms,details)
                           VALUES (%s,%s,%s,%s,%s,%s,%s)""",
                        (topo_id, res["status"], res.get("optimistic"), res.get("realistic"), res.get("total_flow"),
                         res.get("duration_ms"), Jsonb({k: v for k, v in res.items()
                                                        if k in ("optimistic_per_sub", "sub_flows", "link_flows",
                                                                 "node_load", "use_demand_cap", "message",
                                                                 "optimistic_bottleneck_sub")})))
            con.commit()
        return res


@app.get("/api/topologies/{topo_id}/estimates")
def list_estimates(topo_id: int):
    with db.connect() as con:
        rows = con.execute("SELECT est_id, computed_at, status, optimistic, realistic, total_flow, duration_ms, "
                           "details->>'use_demand_cap' AS use_demand_cap FROM net_estimate WHERE topo_id=%s "
                           "ORDER BY est_id DESC LIMIT 50", (topo_id,)).fetchall()
        for r in rows:
            r["computed_at"] = r["computed_at"].isoformat()
            for k in ("optimistic", "realistic", "total_flow"):
                if r[k] is not None:
                    r[k] = float(r[k])
        return rows


app.mount("/static", StaticFiles(directory=STATIC), name="static")
