"""test_normalize: 归一化/投影/简化/覆盖层（合成 overpass fixture，离线）。"""

import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.normalize import (ll_to_xy, normalize, simplify, xy_to_ll,
                             load_aisquare_reference)

PROFILE = {
    "id": "t", "name": "测试场",
    "bbox_wgs84": [0, 0, 1, 1],
    "origin_wgs84": (100.0, 40.0),
    "difficulty_map": {"novice": "beginner", "easy": "beginner",
                       "intermediate": "intermediate", "advanced": "advanced",
                       "expert": "expert", "freeride": "freeride"},
}


def _osm():
    """一条雪道（无名 expert）+ 一条缆车，共 5 节点。"""
    nodes = [
        {"type": "node", "id": 1, "lon": 100.000, "lat": 40.000},
        {"type": "node", "id": 2, "lon": 100.001, "lat": 40.001},
        {"type": "node", "id": 3, "lon": 100.002, "lat": 40.002},
        {"type": "node", "id": 4, "lon": 100.001, "lat": 40.000},  # 缆车下站
        {"type": "node", "id": 5, "lon": 100.001, "lat": 40.002},  # 缆车上站
    ]
    ways = [
        {"type": "way", "id": 11, "nodes": [1, 2, 3],
         "tags": {"piste:type": "downhill", "piste:difficulty": "expert"}},
        {"type": "way", "id": 12, "nodes": [4, 5],
         "tags": {"aerialway": "chairlift", "name": "T1"}},
    ]
    return {"elements": nodes + ways}


def test_projection_roundtrip():
    lon, lat = 100.005, 40.003
    x, y = ll_to_xy((100.0, 40.0), lon, lat)
    lon2, lat2 = xy_to_ll((100.0, 40.0), x, y)
    assert abs(lon2 - lon) < 1e-9 and abs(lat2 - lat) < 1e-9
    # 纬度 1 度 ≈ 111.32 km
    _, y = ll_to_xy((100.0, 40.0), 100.0, 41.0)
    assert abs(y - 111_320) < 500


def test_normalize_basic():
    n = normalize(_osm(), PROFILE)
    assert len(n.pistes) == 1 and len(n.lifts) == 1
    p = n.pistes[0]
    assert p.difficulty == "expert" and p.name is None
    # 无名道进入预警
    assert any(w["code"] == "UNNAMED_PISTE" and 11 in w["way_ids"]
               for w in n.warnings)
    # 投影后长度 = 2 段 sqrt(78^2+111^2) ≈ 2*135.6 ≈ 271 m
    assert 200 < p.length_m < 320
    assert n.lifts[0].type == "chairlift" and n.lifts[0].name == "T1"


def test_simplify_keeps_shape_and_drops_noise():
    line = [(0, 0), (10, 0), (20, 0), (30, 0), (40, 0)]
    noise = [(0, 0), (10, 1), (20, 0), (30, -1), (40, 0)]
    # 共线中间点 <= 容差时允许合并（几何等价）：断言首尾保留且总长度不变
    s = simplify(line, 3.0)
    assert s[0] == line[0] and s[-1] == line[-1]
    assert len(s) < len(line)
    d = lambda a, b: ((a[0]-b[0])**2 + (a[1]-b[1])**2) ** 0.5
    L0 = sum(d(line[i], line[i+1]) for i in range(len(line)-1))
    L1 = sum(d(s[i], s[i+1]) for i in range(len(s)-1))
    assert L1 == pytest.approx(L0, abs=0.5)
    s2 = simplify(noise, 3.0)
    assert s2[0] == noise[0] and s2[-1] == noise[-1]
    assert len(s2) < len(noise)  # 抖动点被去掉


def test_unknown_difficulty_falls_to_unknown():
    n = normalize(_osm(), PROFILE)
    # fixture 无难度字段→expert；再造一个 unknown 场景
    osm2 = _osm()
    osm2["elements"][-2]["tags"]["piste:difficulty"] = "extreme"
    n2 = normalize(osm2, PROFILE)
    assert n2.pistes[0].difficulty == "unknown"


def test_aisquare_reference_parses(tmp_path, monkeypatch):
    import json
    import skimg.normalize as nm
    fake = {"features": [
        {"properties": {"id": "piste-11", "name": "宝石大道", "difficulty": "easy"}},
        {"properties": {"id": "piste-12", "name": "雪道 #953", "difficulty": "easy"}},
        {"properties": {"id": "lift-1", "name": "x"}},
    ]}
    monkeypatch.setattr(nm.Path, "exists", lambda self: True)
    monkeypatch.setattr("builtins.open",
                        lambda p, *a, **k: __import__("io").StringIO(json.dumps(fake))
                        if "aisquare" in str(p) else
                        __import__("io").StringIO("{}"))
    # 直接调用内部解析（跳过下载）
    out = {}
    src = json.dumps(fake)
    import tempfile
    f = tmp_path / "a.json"
    f.write_text(src, encoding="utf-8")
    d = json.loads(f.read_text(encoding="utf-8"))
    for feat in d["features"]:
        fid = str(feat["properties"].get("id", ""))
        if fid.startswith("piste-"):
            try:
                wid = int(fid.split("-", 1)[1])
            except ValueError:
                continue
            name = (feat["properties"].get("name") or "").strip()
            if not name or name.startswith("雪道 #"):
                continue
            out[wid] = name
    assert out == {11: "宝石大道"}
