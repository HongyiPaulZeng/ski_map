"""test_pois: 地标（POI）抽取/去重/投影/分类（合成 overpass fixture，离线）。

TDD：先写测试，再实现 skimg.normalize.extract_pois 与 package.build_package 的 pois 输出。
"""

import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.normalize import extract_pois, ll_to_xy

PROFILE = {
    "id": "t", "name": "测试场",
    "bbox_wgs84": [0, 0, 1, 1],
    "origin_wgs84": (100.0, 40.0),
}


def _osm():
    nodes = [
        # 峰顶（有 ele）
        {"type": "node", "id": 1001, "lon": 100.010, "lat": 40.010,
         "tags": {"natural": "peak", "name": "主峰", "ele": "3069.1"}},
        # 缆车站（无名）
        {"type": "node", "id": 1002, "lon": 100.002, "lat": 40.002,
         "tags": {"aerialway": "station"}},
        # 酒店
        {"type": "node", "id": 1003, "lon": 100.004, "lat": 40.004,
         "tags": {"tourism": "hotel", "name": "山顶酒店"}},
        # 餐厅
        {"type": "node", "id": 1004, "lon": 100.005, "lat": 40.005,
         "tags": {"amenity": "restaurant", "name": "雪场西餐厅"}},
        # 停车场
        {"type": "node", "id": 1005, "lon": 100.006, "lat": 40.006,
         "tags": {"amenity": "parking", "name": "1 号停车场"}},
        # 无关节点（无 POI 标签）
        {"type": "node", "id": 1006, "lon": 100.007, "lat": 40.007,
         "tags": {"highway": "bus_stop"}},
        # 未知名餐厅
        {"type": "node", "id": 1007, "lon": 100.008, "lat": 40.008,
         "tags": {"amenity": "fast_food"}},
        # 山屋（走 way，测质心）
        {"type": "node", "id": 2001, "lon": 100.0200, "lat": 40.0200},
        {"type": "node", "id": 2002, "lon": 100.0210, "lat": 40.0200},
        {"type": "node", "id": 2003, "lon": 100.0210, "lat": 40.0210},
        {"type": "node", "id": 2004, "lon": 100.0200, "lat": 40.0210},
    ]
    ways = [
        {"type": "way", "id": 5001, "nodes": [2001, 2002, 2003, 2004],
         "tags": {"tourism": "alpine_hut", "name": "山屋"}},
        {"type": "way", "id": 5002, "nodes": [2001, 2002],
         "tags": {"highway": "service"}},
    ]
    return {"elements": nodes + ways}


def _by_name(pois):
    return {p.name: p for p in pois}


def test_categories_and_names():
    pois = extract_pois(_osm(), PROFILE)
    names = {p.name for p in pois}
    assert "主峰" in names
    assert "山顶酒店" in names
    assert "雪场西餐厅" in names
    assert "1 号停车场" in names
    assert "山屋" in names
    cats = {p.name: p.category for p in pois}
    assert cats["主峰"] == "peak"
    assert cats["山顶酒店"] == "hotel"
    assert cats["雪场西餐厅"] == "food"
    assert cats["1 号停车场"] == "parking"
    assert cats["山屋"] == "lodge"


def test_ignores_irrelevant_elements():
    pois = extract_pois(_osm(), PROFILE)
    names = {p.name for p in pois}
    assert len(pois) == len(names)          # 去重后无重名
    assert not any("bus_stop" == p.category for p in pois)
    assert all(p.category in {"peak", "station", "lodge", "hotel",
                              "food", "parking", "other"} for p in pois)


def test_unnamed_station_gets_fallback_name():
    pois = extract_pois(_osm(), PROFILE)
    stations = [p for p in pois if p.category == "station"]
    assert len(stations) == 1
    assert stations[0].name                 # 无名缆车站也要有可见文案
    assert "缆车" in stations[0].name


def test_unnamed_food_node_kept_with_fallback():
    pois = extract_pois(_osm(), PROFILE)
    foods = [p for p in pois if p.category == "food"]
    assert len(foods) == 2                  # 有名 + 无名都保留
    assert all(f.name for f in foods)


def test_peak_elevation_parsed():
    pois = _by_name(extract_pois(_osm(), PROFILE))
    assert pois["主峰"].elevation == pytest.approx(3069.1)


def test_way_poi_uses_centroid():
    pois = _by_name(extract_pois(_osm(), PROFILE))
    hut = pois["山屋"]
    lon = (100.0200 + 100.0210 + 100.0210 + 100.0200) / 4
    lat = (40.0200 + 40.0200 + 40.0210 + 40.0210) / 4
    ex, ey = ll_to_xy((100.0, 40.0), lon, lat)
    assert hut.xy[0] == pytest.approx(ex, abs=0.5)
    assert hut.xy[1] == pytest.approx(ey, abs=0.5)


def test_projection_consistent_with_ll_to_xy():
    pois = _by_name(extract_pois(_osm(), PROFILE))
    hotel = pois["山顶酒店"]
    ex, ey = ll_to_xy((100.0, 40.0), 100.004, 40.004)
    assert hotel.xy[0] == pytest.approx(ex, abs=0.5)
    assert hotel.xy[1] == pytest.approx(ey, abs=0.5)


def test_dedupe_same_name_within_threshold():
    osm = _osm()
    # 同名酒店，相距约 20 m
    osm["elements"].append(
        {"type": "node", "id": 1103, "lon": 100.00418, "lat": 40.004,
         "tags": {"tourism": "hotel", "name": "山顶酒店"}})
    pois = extract_pois(osm, PROFILE)
    same = [p for p in pois if p.name == "山顶酒店"]
    assert len(same) == 1


def test_sort_stable_by_category_then_name():
    pois = extract_pois(_osm(), PROFILE)
    order = {"peak": 0, "station": 1, "lodge": 2, "hotel": 3,
             "food": 4, "parking": 5, "other": 6}
    keys = [(order[p.category], p.name) for p in pois]
    assert keys == sorted(keys)


def test_build_package_includes_pois():
    from skimg.package import build_package
    from skimg.topo import Graph

    module = __import__("skimg.package", fromlist=["build_package"])
    pkg = build_package(PROFILE, _normalized(), [], Graph(nodes={}, edges=[]),
                        [], pois=extract_pois(_osm(), PROFILE))
    assert pkg["schema_version"] == 2
    assert len(pkg["pois"]) == len(extract_pois(_osm(), PROFILE))
    first = pkg["pois"][0]
    assert set(first) >= {"id", "name", "category", "xy"}
    assert "elevation" in first


def _normalized():
    from skimg.normalize import Normalized
    return Normalized(origin=(100.0, 40.0), pistes=[], lifts=[], warnings=[])


def test_blocklisted_uncertain_name_skipped():
    osm = _osm()
    osm["elements"].append(
        {"type": "node", "id": 1201, "lon": 100.03, "lat": 40.03,
         "tags": {"natural": "peak", "name": "某狼入口-预估"}})
    names = {p.name for p in extract_pois(osm, PROFILE)}
    assert not any("预估" in n for n in names)


def test_extra_pois_loaded_and_merged(tmp_path):
    import json as _json

    from skimg.normalize import load_extra_pois, merge_pois

    path = tmp_path / "extra.json"
    path.write_text(_json.dumps({
        "pois": [
            {"id": "x-lodge", "name": "1900 雪具大厅", "category": "lodge",
             "lon": 100.003, "lat": 40.003, "elevation": 1877.6},
            # 与 OSM 已有同名近邻（< 80 m）→ 应被去重
            {"id": "x-dup", "name": "山顶酒店", "category": "hotel",
             "lon": 100.00401, "lat": 40.00401},
        ]
    }, ensure_ascii=False), encoding="utf-8")

    extra = load_extra_pois(path, PROFILE)
    assert len(extra) == 2
    merged = merge_pois(extract_pois(_osm(), PROFILE), extra)
    names = [p.name for p in merged]
    assert "1900 雪具大厅" in names
    assert names.count("山顶酒店") == 1


def test_load_extra_pois_missing_file_returns_empty(tmp_path):
    from skimg.normalize import load_extra_pois
    assert load_extra_pois(tmp_path / "nope.json", PROFILE) == []
