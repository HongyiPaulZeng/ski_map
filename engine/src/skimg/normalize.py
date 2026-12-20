"""normalize: 难度映射 / 简化 / 投影 / aisquare 覆盖层。

对应 docs/原型设计.md §6.2 与 §6.5 warnings。
输入：Overpass JSON + profile；输出：内存数据结构（局部米制）。
纯函数：网络数据由 fetch_osm 预先缓存，本模块不做 IO（aisquare 引用例外，
见 load_aisquare_reference，只在 build 流程调用一次并缓存）。
"""

from __future__ import annotations

import json
import math
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

REPO = Path(__file__).resolve().parents[3]

M_PER_DEG_LAT = 111_320.0


# ---------------------------------------------------------------------------
# 数据结构
# ---------------------------------------------------------------------------

@dataclass
class PisteWay:
    way_id: int
    name: Optional[str]
    ref: Optional[str]
    difficulty: str        # 归一化后：beginner/intermediate/advanced/expert/freeride
    groomed: bool
    polyline_ll: list[tuple[float, float]]   # (lon, lat)
    polyline_xy: list[tuple[float, float]] = field(default_factory=list)

    @property
    def length_m(self) -> float:
        return sum(math.dist(self.polyline_xy[i], self.polyline_xy[i + 1])
                   for i in range(len(self.polyline_xy) - 1))


@dataclass
class LiftWay:
    way_id: int
    name: Optional[str]
    type: str
    polyline_ll: list[tuple[float, float]]
    polyline_xy: list[tuple[float, float]] = field(default_factory=list)


@dataclass
class Normalized:
    origin: tuple[float, float]               # (lon, lat)
    pistes: list[PisteWay]
    lifts: list[LiftWay]
    warnings: list[dict] = field(default_factory=list)


# ---------------------------------------------------------------------------
# 投影：局部米制（等距近似：x 沿经度按 cos(lat) 缩放）
# ---------------------------------------------------------------------------

def ll_to_xy(origin: tuple[float, float], lon: float, lat: float) -> tuple[float, float]:
    olon, olat = origin
    kx = math.cos(math.radians(olat))
    return ((lon - olon) * M_PER_DEG_LAT * kx,
            (lat - olat) * M_PER_DEG_LAT)


def xy_to_ll(origin: tuple[float, float], x: float, y: float) -> tuple[float, float]:
    olon, olat = origin
    kx = math.cos(math.radians(olat))
    return (olon + x / (M_PER_DEG_LAT * kx),
            olat + y / M_PER_DEG_LAT)


# ---------------------------------------------------------------------------
# Douglas-Peucker（容差 3 m，原型设计 §6.2）
# ---------------------------------------------------------------------------

def simplify(points: list[tuple[float, float]], tol: float = 3.0) -> list[tuple[float, float]]:
    if len(points) < 3:
        return list(points)

    def seg_dist(p, a, b):
        ax, ay = a; bx, by = b; px, py = p
        dx, dy = bx - ax, by - ay
        l2 = dx * dx + dy * dy
        if l2 == 0:
            return math.dist(p, a)
        t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2))
        return math.dist(p, (ax + t * dx, ay + t * dy))

    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points) - 1)]
    while stack:
        s, e = stack.pop()
        if e <= s + 1:
            continue
        imax, dmax = None, 0.0
        for i in range(s + 1, e):
            d = seg_dist(points[i], points[s], points[e])
            if d > dmax:
                imax, dmax = i, d
        if imax is not None and dmax > tol:
            keep[imax] = True
            stack.append((s, imax))
            stack.append((imax, e))
    return [p for p, k in zip(points, keep) if k]


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

P2D = {"novice": "beginner", "easy": "beginner",
       "intermediate": "intermediate", "advanced": "advanced",
       "expert": "expert", "freeride": "freeride"}


def _iter_ways(elements: list[dict]):
    for e in elements:
        if e.get("type") != "way":
            continue
        tags = e.get("tags", {})
        nodes = e.get("nodes", [])
        if len(nodes) < 2:
            continue
        yield e, tags


def normalize(overpass: dict, profile: dict) -> Normalized:
    origin = tuple(profile["origin_wgs84"])
    dmap = profile.get("difficulty_map", P2D)
    node_ll = {e["id"]: (e["lon"], e["lat"])
               for e in overpass["elements"] if e.get("type") == "node"}

    pistes, lifts, unnamed = [], [], []
    for e, tags in _iter_ways(overpass["elements"]):
        poly_ll = [node_ll[n] for n in e["nodes"] if n in node_ll]
        if len(poly_ll) < 2:
            continue
        if "aerialway" in tags:
            lifts.append(LiftWay(
                way_id=e["id"], name=tags.get("name"), type=tags["aerialway"],
                polyline_ll=poly_ll))
        elif tags.get("piste:type") in ("downhill", "nordic"):
            diff = dmap.get(tags.get("piste:difficulty", ""), "unknown")
            name = tags.get("name")
            if not name:
                unnamed.append(e["id"])
            pistes.append(PisteWay(
                way_id=e["id"], name=name, ref=tags.get("ref"),
                difficulty=diff if diff in
                ("beginner", "intermediate", "advanced", "expert", "freeride") else "unknown",
                groomed=tags.get("piste:grooming") == "classic",
                polyline_ll=poly_ll))

    # 投影 + 简化（先投米制再简化，容差才是真米数）
    for p in pistes:
        p.polyline_xy = simplify([ll_to_xy(origin, *c) for c in p.polyline_ll])
    for l in lifts:
        l.polyline_xy = [ll_to_xy(origin, *c) for c in l.polyline_ll]

    warnings = []
    if unnamed:
        warnings.append({"code": "UNNAMED_PISTE", "count": len(unnamed),
                         "way_ids": unnamed})

    return Normalized(origin=origin, pistes=pistes, lifts=lifts, warnings=warnings)


# ---------------------------------------------------------------------------
# aisquare 命名参考（M1 用；单独函数便于缓存与测试）
# ---------------------------------------------------------------------------

def load_aisquare_reference(resort_id: str) -> dict[int, dict]:
    """下载 aisquare pistes.geojson，返回 {way_id: {name, difficulty}}。

    id 形如 piste-<way_id>（详细设计 附录 A 实测）。伪名（雪道 #NNN）跳过。
    """
    import urllib.request as _ur
    url = ("https://www.aisquare.online/ski/resorts/%s/pistes.geojson" % resort_id)
    cache = Path(__file__).resolve().parents[2] / ".cache" / ("aisquare-%s-pistes.json" % resort_id)
    if cache.exists():
        d = json.loads(cache.read_text(encoding="utf-8"))
    else:
        req = _ur.Request(url, headers={"User-Agent": "ski_map-engine/0.1"})
        with _ur.urlopen(req, timeout=60) as r:
            raw = r.read().decode("utf-8", "replace")
        d = json.loads(raw)
        cache.parent.mkdir(parents=True, exist_ok=True)
        cache.write_text(raw, encoding="utf-8")
    out: dict[int, dict] = {}
    for f in d.get("features", []):
        fid = str(f["properties"].get("id", ""))
        if not fid.startswith("piste-"):
            continue
        try:
            wid = int(fid.split("-", 1)[1])
        except ValueError:
            continue
        name = (f["properties"].get("name") or "").strip()
        if not name or name.startswith("雪道 #"):
            continue
        out[wid] = {"name": name,
                    "difficulty": f["properties"].get("difficulty"),
                    "source": "aisquare-reference"}
    return out
