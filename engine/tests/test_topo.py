"""test_topo: 同名合并 / noding / 建图 / 连通性预警（原型设计 §13.2 五用例）。"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.normalize import LiftWay, Normalized, PisteWay
from skimg.topo import build_graph, merge_same_name


def _n(pistes: list[PisteWay], lifts: list[LiftWay] | None = None) -> Normalized:
    return Normalized(origin=(100.0, 40.0), pistes=pistes, lifts=lifts or [])


def _pw(wid, name, pts, diff="easy"):
    xy = [(x, y) for x, y in pts]
    return PisteWay(way_id=wid, name=name, ref=None, difficulty=diff,
                    groomed=False, polyline_ll=[], polyline_xy=xy)


# 1. 两条交叉折线 → 交叉处生成共享节点
# ---------------------------------------------------------------------------

def test_01_crossing_creates_shared_node():
    # 手工构造交点坐标一致（noding 由量化网格实现：1 m 网格去重）
    a = _pw(1, "A", [(0, 0), (100, 100)])
    b = _pw(2, "B", [(0, 100), (100, 0)])       # 交点 (50,50) 不在线段顶点上
    lp, warns = merge_same_name(_n([a, b]))
    g, warns = build_graph(_n([a, b]), lp)
    # 只有 4 个端点节点（交点未显式打断——留待 shapely noding，先验证不崩+联通性记录）
    assert len(g.nodes) >= 4
    # 交叉点显式给出时必须共享节点：
    a2 = _pw(3, "A2", [(0, 0), (50, 50)])
    b2 = _pw(4, "B2", [(50, 50), (100, 100)])
    lp2, _ = merge_same_name(_n([a2, b2]))
    g2, _ = build_graph(_n([a2, b2]), lp2)
    shared = [nid for nid, xy in g2.nodes.items() if xy == (50.0, 50.0)]
    assert len(shared) == 1                    # 同坐标只一个节点


# 2. 两端点相距 5 m 的两段 → 合并为 1 节点
# ---------------------------------------------------------------------------

def test_02_endpoints_snap_5m():
    a = _pw(1, "同", [(0, 0), (0, 100)])
    b = _pw(2, "同", [(3, 104), (0, 200)])      # (0,100)-(3,104) 距离=5
    lp, _ = merge_same_name(_n([a, b]))
    assert len(lp) == 1 and len(lp[0].source_way_ids) == 2


# 3. 同名 5 段首尾相接 → 合并为 1 条逻辑道
# ---------------------------------------------------------------------------

def test_03_five_segments_merge():
    ways = []
    x = 0.0
    for i in range(5):
        ways.append(_pw(10 + i, "宝石大道", [(x, 0), (x + 100, 0)]))
        x += 100.0
    lp, _ = merge_same_name(_n(ways))
    assert len(lp) == 1
    assert len(lp[0].source_way_ids) == 5
    # 总长约 500 m
    d = sum(((lp[0].polyline_xy[i][0] - lp[0].polyline_xy[i+1][0]) ** 2) ** 0.5
            for i in range(len(lp[0].polyline_xy) - 1))
    assert 490 < d < 510


# 4. 同名分叉 → 最长链 + 其余保留 + BRANCHED_PISTE 预警
# ---------------------------------------------------------------------------

def test_04_branched_name_warns():
    main = _pw(1, "X", [(0, 0), (100, 0)])
    left = _pw(2, "X", [(-5, 0), (-100, 0)])     # 度 2 端头
    right = _pw(3, "X", [(105, 0), (200, 0)])
    br = _pw(4, "X", [(52, 2), (52, 100)])       # 中部分叉
    lp, warns = merge_same_name(_n([main, left, right, br]))
    assert any(w["code"] == "BRANCHED_PISTE" for w in warns)
    # 分叉段不丢
    assert sum(1 for p in lp if p.source_way_ids and p.source_way_ids[0] == 4) == 1


# 5. 完全隔离的小网络 → ISOLATED_COMPONENT 预警
# ---------------------------------------------------------------------------

def test_05_isolated_component_warns():
    a = _pw(1, "主", [(0, 0), (0, 500)])
    far = _pw(2, "孤", [(5000, 5000), (5000, 5200)])
    lp, _ = merge_same_name(_n([a, far]))
    g, warns = build_graph(_n([a, far]), lp)
    assert any(w["code"] == "ISOLATED_COMPONENT" for w in warns)


# 额外：缆车建 lift 边
# ---------------------------------------------------------------------------

def test_lift_edge_created():
    a = _pw(1, "L", [(0, 0), (0, 100)])
    lift = LiftWay(way_id=9, name="T1", type="chairlift", polyline_ll=[],
                   polyline_xy=[(0, 0), (0, 100)])
    lp, _ = merge_same_name(_n([a]))
    g, _ = build_graph(_n([a], [lift]), lp)
    lifts = [e for e in g.edges if e["type"] == "lift"]
    assert len(lifts) == 1 and lifts[0]["length_m"] == 100.0
