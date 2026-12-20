"""route: 在雪场包 graph 上做 A* 寻路（只到雪道/缆车站，D2）。

对应 docs/原型设计.md §8 与 docs/详细设计.md §4.9。
输入 package.json 的 graph（Python 与 Swift 同输入同输出，用 golden 对齐）。
"""

from __future__ import annotations

import heapq
import math
from dataclasses import dataclass
from typing import Optional

# 速度模型（原型设计 §8.1）：难度→基准速度 m/s
SPEED_BY_DIFF = {
    "beginner": 5.0, "intermediate": 7.0, "advanced": 9.0,
    "expert": 11.0, "freeride": 8.0, "unknown": 5.0,
}
LIFT_BOARDING_SEC = 60.0
LIFT_SPEED = 2.5
MAX_SPEED = max(SPEED_BY_DIFF.values())


@dataclass
class Leg:
    type: str            # piste | lift | link
    name: Optional[str]
    ref_id: str
    length_m: float
    sec: float
    turn: str = "continue"


def edge_seconds(edge: dict, pistes_by_id: dict, lifts_by_id: dict,
                 lifts_by_way: dict | None = None) -> float:
    """与 package.build 中的权重口径一致（Swift 端照此实现）。

    缆车优先用 package 里的 est_sec（按类型速度+上客时间），缺省回退固定公式。
    """
    if edge["type"] == "lift":
        l = (lifts_by_way or {}).get(edge.get("way_id"))
        if l and l.get("est_sec"):
            return float(l["est_sec"])
        return edge["length_m"] / LIFT_SPEED + LIFT_BOARDING_SEC
    if edge["type"] == "link":
        return edge["length_m"] / 3.0
    p = pistes_by_id.get(edge.get("piste_id"))
    diff = p["difficulty"] if p else "unknown"
    return edge["length_m"] / SPEED_BY_DIFF.get(diff, 5.0)


class Router:
    def __init__(self, pkg: dict):
        self.pkg = pkg
        self.nodes = {n["id"]: tuple(n["xy"]) for n in pkg["graph"]["nodes"]}
        self.pistes_by_id = {p["id"]: p for p in pkg["pistes"]}
        self.lifts_by_id = {l["id"]: l for l in pkg["lifts"]}
        self.lifts_by_way = {l.get("source_way_id"): l for l in pkg["lifts"]
                             if l.get("source_way_id") is not None}
        self.adj: dict[str, list[tuple[str, dict]]] = {nid: [] for nid in self.nodes}
        for e in pkg["graph"]["edges"]:
            w = edge_seconds(e, self.pistes_by_id, self.lifts_by_id, self.lifts_by_way)
            e = dict(e, _sec=w)
            self.adj[e["u"]].append((e["v"], e))
            self.adj[e["v"]].append((e["u"], e))

    # -- 吸附 ---------------------------------------------------------------
    def nearest_node(self, xy: tuple[float, float]) -> tuple[Optional[str], float]:
        best, bd = None, math.inf
        for nid, nxy in self.nodes.items():
            d = math.dist(xy, nxy)
            if d < bd:
                best, bd = nid, d
        return best, bd

    def target_nodes(self, target: dict) -> set[str]:
        """target: {kind:"piste"|"lift", id} → 目标节点集合。"""
        ids: set[str] = set()
        if target["kind"] == "piste":
            p = self.pistes_by_id.get(target["id"])
            if not p:
                return ids
            pts = [tuple(c) for c in p["polyline"]]
            for nid, nxy in self.nodes.items():
                if any(math.dist(nxy, pt) <= 2.0 for pt in pts):
                    ids.add(nid)
        else:
            l = self.lifts_by_id.get(target["id"])
            if l:
                for nid, nxy in self.nodes.items():
                    if math.dist(nxy, tuple(l["from"])) <= 2.0 or \
                       math.dist(nxy, tuple(l["to"])) <= 2.0:
                        ids.add(nid)
        return ids

    # -- A* ----------------------------------------------------------------
    def route(self, start_xy: tuple[float, float], target: dict) -> Optional[dict]:
        s, _ = self.nearest_node(start_xy)
        goals = self.target_nodes(target)
        if s is None:
            return {"error": "EMPTY_GRAPH"}
        if not goals:
            return {"error": "TARGET_OFF_GRAPH"}

        def h(nid: str) -> float:
            return min(math.dist(self.nodes[nid], self.nodes[g]) for g in goals) / MAX_SPEED

        open_heap = [(h(s), 0.0, s)]
        gscore = {s: 0.0}
        came: dict[str, tuple[str, dict]] = {}
        closed: set[str] = set()

        while open_heap:
            _, g, cur = heapq.heappop(open_heap)
            if cur in closed:
                continue
            closed.add(cur)
            if cur in goals and cur != s:
                return self._build(cur, came)
            if cur in goals and cur == s:
                return {"error": "ALREADY_THERE"}
            for nxt, e in self.adj.get(cur, []):
                ng = g + e["_sec"]
                if ng < gscore.get(nxt, math.inf):
                    gscore[nxt] = ng
                    came[nxt] = (cur, e)
                    heapq.heappush(open_heap, (ng + h(nxt), ng, nxt))
        return {"error": "NO_PATH"}

    def _build(self, end: str, came: dict) -> dict:
        chain = []
        cur = end
        while cur in came:
            prev, e = came[cur]
            chain.append(e)
            cur = prev
        chain.reverse()
        legs: list[Leg] = []
        for e in chain:
            if e["type"] == "piste":
                p = self.pistes_by_id.get(e.get("piste_id"), {})
                legs.append(Leg("piste", p.get("name"), e["piste_id"],
                                e["length_m"], round(e["_sec"], 1)))
            elif e["type"] == "lift":
                l = self.lifts_by_id.get(next((lid for lid, lv in self.lifts_by_id.items()
                                               if lv.get("source_way_id") == e.get("way_id")), ""), {})
                legs.append(Leg("lift", l.get("name"), l.get("id", "lift"),
                                e["length_m"], round(e["_sec"], 1), "board"))
            else:
                legs.append(Leg("link", None, "-", e["length_m"], round(e["_sec"], 1)))
        # 相邻同 piste 段合并（图上一条道被切成多段）
        merged: list[Leg] = []
        for lg in legs:
            if merged and lg.type == merged[-1].type == "piste" and lg.ref_id == merged[-1].ref_id:
                m = merged[-1]
                m.length_m = round(m.length_m + lg.length_m, 1)
                m.sec = round(m.sec + lg.sec, 1)
            else:
                merged.append(lg)
        return {"total_sec": round(sum(l.sec for l in merged), 1),
                "total_m": round(sum(l.length_m for l in merged), 1),
                "legs": [l.__dict__ for l in merged]}
