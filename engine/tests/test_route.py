"""test_route: 4 组路径用例（原型设计 §13.3），合成小图，离线。

图构造（米制）：
  山顶 S(0,1000) ──piste 黑 P1──► 交汇 M(0,500) ──link──► 起点 M2(0,400)
  M2 ──piste 蓝 P2──► 基地 B(0,0)
  B ──piste 蓝 P3──► 邻区 C(400,0)
  M ──lift L1──► S（上行）
  孤立子图：X(5000,5000) ──piste P9──► Y(5000,5200)
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.route import Router


def pkg():
    nodes = [
        {"id": "S", "xy": [0, 1000]},
        {"id": "M", "xy": [0, 500]},
        {"id": "M2", "xy": [0, 400]},
        {"id": "B", "xy": [0, 0]},
        {"id": "C", "xy": [400, 0]},
        {"id": "X", "xy": [5000, 5000]},
        {"id": "Y", "xy": [5000, 5200]},
    ]
    edges = [
        {"id": "e1", "u": "S", "v": "M", "type": "piste", "piste_id": "P1", "length_m": 500},
        {"id": "e2", "u": "M", "v": "S", "type": "lift", "way_id": 91, "length_m": 500},
        {"id": "e6", "u": "M", "v": "M2", "type": "link", "length_m": 100},
        {"id": "e3", "u": "M2", "v": "B", "type": "piste", "piste_id": "P2", "length_m": 400},
        {"id": "e4", "u": "B", "v": "C", "type": "piste", "piste_id": "P3", "length_m": 400},
        {"id": "e5", "u": "X", "v": "Y", "type": "piste", "piste_id": "P9", "length_m": 200},
    ]
    pistes = [
        {"id": "P1", "name": "黑道", "difficulty": "advanced", "polyline": [[0, 1000], [0, 500]]},
        {"id": "P2", "name": "蓝道", "difficulty": "beginner", "polyline": [[0, 400], [0, 0]]},
        {"id": "P3", "name": "连通道", "difficulty": "beginner", "polyline": [[0, 0], [400, 0]]},
        {"id": "P9", "name": "孤立", "difficulty": "beginner", "polyline": [[5000, 5000], [5000, 5200]]},
    ]
    lifts = [{"id": "L1", "name": "1索", "type": "chairlift", "source_way_id": 91,
              "from": [0, 500], "to": [0, 1000]}]
    return {"schema_version": 1, "resort": {"id": "t", "name": "t"},
            "generated_at": "", "sources": [],
            "pistes": pistes, "lifts": lifts,
            "graph": {"nodes": nodes, "edges": edges}, "warnings": []}


# 1. 山顶 → 基地（目标为 P2 雪道；路由语义：到达目标雪道最近顶点即达）
def test_01_summit_to_base():
    r = Router(pkg()).route((0, 1000), {"kind": "piste", "id": "P2"})
    assert "error" not in r
    types = [l["type"] for l in r["legs"]]
    assert "lift" not in types                      # 不坐缆车下去
    assert types == ["piste", "link"]                # P1 黑道 + 连接段到 P2 入口
    # 500/9 + 100/3 ≈ 88.9 s
    assert 80 < r["total_sec"] < 100
    assert abs(r["total_m"] - 600) < 1


# 2. 基地 → 指定缆车站（目标为 lift 两端之一；最短路径不坐缆车）
def test_02_base_to_lift_station():
    r = Router(pkg()).route((0, 0), {"kind": "lift", "id": "L1"})
    assert "error" not in r
    types = [l["type"] for l in r["legs"]]
    assert "piste" in types and "lift" not in types
    assert r["total_m"] <= 900


# 3. 跨区单程（山顶 → 邻区 C，需连滑三段）
def test_03_cross_area():
    r = Router(pkg()).route((0, 1000), {"kind": "piste", "id": "P3"})
    assert "error" not in r
    assert r["total_m"] >= 900
    assert [l["type"] for l in r["legs"]].count("piste") >= 2


# 4. 目标在孤立子图 → NO_PATH
def test_04_isolated_target():
    r = Router(pkg()).route((0, 0), {"kind": "piste", "id": "P9"})
    assert r["error"] == "NO_PATH"


# 额外：未知目标
def test_unknown_target():
    r = Router(pkg()).route((0, 0), {"kind": "piste", "id": "NOPE"})
    assert r["error"] == "TARGET_OFF_GRAPH"


# 额外：已在目标上
def test_already_there():
    r = Router(pkg()).route((0, 1000), {"kind": "lift", "id": "L1"})
    assert r.get("error") in ("ALREADY_THERE", None)
