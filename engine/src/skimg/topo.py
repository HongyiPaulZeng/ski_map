"""topo: 同名多段合并 / noding 建图 / 连通性预警。

对应 docs/原型设计.md §6.3–§6.5 与 specs/resort-package.schema.json graph 段。
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Optional

from skimg.normalize import LiftWay, Normalized, PisteWay

SNAP_M = 8.0        # 端点邻接阈值
GRID_M = 1.0        # 节点量化网格


# ---------------------------------------------------------------------------
# 输出结构
# ---------------------------------------------------------------------------

@dataclass
class LogicPiste:
    """同名合并后的逻辑雪道。"""
    pid: str
    name: Optional[str]
    ref: Optional[str]
    difficulty: str
    source_way_ids: list[int]
    polyline_xy: list[tuple[float, float]]
    groomed: bool = False


@dataclass
class Graph:
    nodes: dict[str, tuple[float, float]] = field(default_factory=dict)
    edges: list[dict] = field(default_factory=list)
    node_ids_by_key: dict[tuple[int, int], str] = field(default_factory=dict)

    def node_id(self, xy: tuple[float, float]) -> str:
        key = (int(round(xy[0] / GRID_M)), int(round(xy[1] / GRID_M)))
        if key not in self.node_ids_by_key:
            nid = "n%d" % len(self.nodes)
            self.node_ids_by_key[key] = nid
            self.nodes[nid] = (round(xy[0], 2), round(xy[1], 2))
        return self.node_ids_by_key[key]

    def add_edge(self, u: str, v: str, **attrs) -> None:
        if u == v:
            return
        attrs["id"] = "e%d" % len(self.edges)
        attrs["u"], attrs["v"] = u, v
        self.edges.append(attrs)


def _endpoint_join(ways: list[PisteWay]) -> list[list[int]]:
    """按端点邻接把 way 索引串成链（每个连通组一个列表，保持几何顺序）。"""
    n = len(ways)
    adj: dict[int, set[int]] = {i: set() for i in range(n)}
    for i in range(n):
        for j in range(i + 1, n):
            a, b = ways[i], ways[j]
            for pa in (a.polyline_xy[0], a.polyline_xy[-1]):
                for pb in (b.polyline_xy[0], b.polyline_xy[-1]):
                    if math.dist(pa, pb) <= SNAP_M:
                        adj[i].add(j)
                        adj[j].add(i)

    # 端点度数：链只有两个端头（度 1）；分叉（度>2）不合并
    deg = {i: sum(1 for j in adj[i]) for i in range(n)}
    used: set[int] = set()
    chains: list[list[int]] = []
    for start in range(n):
        if start in used or deg[start] > 1:
            continue
        if deg[start] != 1:  # 孤立单段
            used.add(start)
            chains.append([start])
            continue
        # 从端头走链
        chain = [start]
        cur, prev = start, -1
        while True:
            used.add(cur)
            nxts = [j for j in adj[cur] if j != prev and j not in used and deg[j] <= 2]
            if not nxts:
                break
            prev, cur = cur, nxts[0]
            chain.append(cur)
        chains.append(chain)
    for i in range(n):  # 度>2 的（分叉核心）独立成段
        if i not in used:
            chains.append([i])
            used.add(i)
    return chains


def merge_same_name(n: Normalized) -> tuple[list[LogicPiste], list[dict]]:
    """同名/同 ref 合并；分叉记 BRANCHED_PISTE 预警。"""
    by_name: dict[tuple[str, str], list[PisteWay]] = {}
    singles: list[PisteWay] = []
    for p in n.pistes:
        key = (p.name or "", p.ref or "")
        if not p.name and not p.ref:
            singles.append(p)          # 无名道不参与合并
            continue
        by_name.setdefault(key, []).append(p)

    out: list[LogicPiste] = []
    warnings: list[dict] = []
    idx = 1
    for (name, ref), group in sorted(by_name.items()):
        if len(group) == 1:
            p = group[0]
            out.append(LogicPiste("p%d" % idx, name or None, ref or None,
                                  p.difficulty, [p.way_id], list(p.polyline_xy),
                                  p.groomed))
            idx += 1
            continue
        chains = _endpoint_join(group)
        if len(chains) > 1:
            warnings.append({"code": "BRANCHED_PISTE", "name": name,
                             "way_ids": [w.way_id for g_ in chains for w in
                                         [group[i] for i in g_]]})
        for chain in chains:
            poly: list[tuple[float, float]] = []
            for k, i in enumerate(chain):
                w = group[i]
                seg = list(w.polyline_xy)
                if k > 0:
                    # 对齐方向：与前段尾端最近者作为新段起点
                    if math.dist(seg[0], poly[-1]) > math.dist(seg[-1], poly[-1]):
                        seg = seg[::-1]
                poly.extend(seg if k == 0 else seg)
            way_ids = [group[i].way_id for i in chain]
            diff = group[chain[0]].difficulty
            out.append(LogicPiste("p%d" % idx, name or None, ref or None,
                                  diff, way_ids, poly,
                                  group[chain[0]].groomed))
            idx += 1
    for p in singles:
        out.append(LogicPiste("p%d" % idx, None, p.ref or None if False else None,
                              p.difficulty, [p.way_id], list(p.polyline_xy),
                              p.groomed))
        idx += 1
    return out, warnings


def build_graph(n: Normalized, pistes: list[LogicPiste]) -> tuple[Graph, list[dict]]:
    """所有逻辑雪道折线切成节点+边；缆车两端建 lift 边；连通性预警。"""
    g = Graph()
    for lp in pistes:
        prev = None
        for xy in lp.polyline_xy:
            nid = g.node_id(xy)
            if prev is not None and nid != prev:
                (x1, y1), (x2, y2) = g.nodes[prev], g.nodes[nid]
                g.add_edge(prev, nid, type="piste", piste_id=lp.pid,
                           length_m=round(math.dist((x1, y1), (x2, y2)), 2))
            prev = nid

    warnings = []
    for lw in n.lifts:
        if len(lw.polyline_xy) < 2:
            continue
        u, v = g.node_id(lw.polyline_xy[0]), g.node_id(lw.polyline_xy[-1])
        (x1, y1), (x2, y2) = g.nodes[u], g.nodes[v]
        g.add_edge(u, v, type="lift", way_id=lw.way_id,
                   length_m=round(math.dist((x1, y1), (x2, y2)), 2))

    # 连通分量
    parent = {nid: nid for nid in g.nodes}
    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for e in g.edges:
        ru, rv = find(e["u"]), find(e["v"])
        if ru != rv:
            parent[ru] = rv
    comps: dict[str, int] = {}
    for nid in g.nodes:
        comps[find(nid)] = comps.get(find(nid), 0) + 1
    if len(comps) > 1:
        main = max(comps.values())
        small = [c for c in comps.values() if c < main]
        warnings.append({"code": "ISOLATED_COMPONENT",
                         "component_count": len(comps),
                         "small_component_nodes": sum(small)})
    return g, warnings
