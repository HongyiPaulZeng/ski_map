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
class Poi:
    """地标（峰顶/缆车站/雪具大厅/酒店/餐饮/停车场）。"""
    osm_id: str
    name: str
    category: str          # peak|station|lodge|hotel|food|parking|other
    lon: float
    lat: float
    xy: tuple[float, float] = (0.0, 0.0)
    elevation: Optional[float] = None
    source: str = "osm"


@dataclass
class Normalized:
    origin: tuple[float, float]               # (lon, lat)
    pistes: list[PisteWay]
    lifts: list[LiftWay]
    warnings: list[dict] = field(default_factory=list)
    pois: list[Poi] = field(default_factory=list)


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
# 地标（POI）抽取：OSM 标签 → 统一类别（M1+，schema v2）
# ---------------------------------------------------------------------------

POI_ORDER = {"peak": 0, "station": 1, "lodge": 2, "hotel": 3,
             "food": 4, "parking": 5, "other": 6}

TOURISM_HOTEL = {"hotel", "hostel", "guest_house", "motel", "apartment"}
TOURISM_LODGE = {"alpine_hut", "wilderness_hut", "chalet"}
AMENITY_FOOD = {"restaurant", "cafe", "fast_food", "bar", "pub", "ice_cream"}
AMENITY_PARKING = {"parking"}

DEFAULT_POI_NAME = {"peak": "峰顶", "station": "缆车站", "lodge": "山屋",
                    "hotel": "住宿", "food": "餐饮", "parking": "停车场",
                    "other": "地标"}

POI_DEDUPE_M = 50.0

# 名称含这些字样的 OSM 地标属推测/待核，不上图（避免误导）
POI_NAME_BLOCKLIST = ("预估", "待核", "猜测")


def _poi_category(tags: dict, allow_station: bool = True) -> Optional[str]:
    if allow_station and "aerialway" in tags:
        return "station"
    if tags.get("natural") == "peak":
        return "peak"
    tourism = (tags.get("tourism") or "").strip()
    if tourism in TOURISM_HOTEL:
        return "hotel"
    if tourism in TOURISM_LODGE:
        return "lodge"
    amenity = (tags.get("amenity") or "").strip()
    if amenity in AMENITY_FOOD:
        return "food"
    if amenity in AMENITY_PARKING:
        return "parking"
    return None


def _poi_elevation(tags: dict) -> Optional[float]:
    raw = tags.get("ele")
    if raw is None:
        return None
    try:
        return float(str(raw).replace("m", "").strip())
    except ValueError:
        return None


def extract_pois(overpass: dict, profile: dict) -> list[Poi]:
    """从 Overpass 元素抽取地标；同名且相距 < 50 m 的合并为一个。

    名称优先 OSM name，其次按类别兜底（峰顶带海拔），保证地图上不出现空白标签。
    """
    origin = tuple(profile["origin_wgs84"])
    node_ll = {e["id"]: (e["lon"], e["lat"])
               for e in overpass.get("elements", []) if e.get("type") == "node"}

    raw: list[Poi] = []
    for e in overpass.get("elements", []):
        tags = e.get("tags") or {}
        if e.get("type") == "node":
            cat = _poi_category(tags)
            if cat is None:
                continue
            lon, lat = e["lon"], e["lat"]
            osm_id = "n%d" % e["id"]
        elif e.get("type") == "way":
            cat = _poi_category(tags, allow_station=False)
            if cat is None:
                continue
            center = e.get("center")
            if center:
                lon, lat = center["lon"], center["lat"]
            else:
                pts = [node_ll[n] for n in e.get("nodes", []) if n in node_ll]
                if not pts:
                    continue
                lon = sum(p[0] for p in pts) / len(pts)
                lat = sum(p[1] for p in pts) / len(pts)
            osm_id = "w%d" % e["id"]
        else:
            continue

        ele = _poi_elevation(tags)
        name = (tags.get("name") or "").strip()
        if any(b in name for b in POI_NAME_BLOCKLIST):
            continue
        if not name:
            if cat == "peak" and ele is not None:
                name = "%.0fm %s" % (ele, DEFAULT_POI_NAME["peak"])
            else:
                name = DEFAULT_POI_NAME[cat]
        raw.append(Poi(osm_id=osm_id, name=name, category=cat,
                       lon=lon, lat=lat, elevation=ele))

    # 确定性排序后再去重（同名近邻只留第一个）
    raw.sort(key=lambda p: (POI_ORDER.get(p.category, 9), p.name, p.osm_id))
    kept: list[Poi] = []
    for p in raw:
        p.xy = ll_to_xy(origin, p.lon, p.lat)
        dup = False
        for q in kept:
            if q.name == p.name and math.dist(q.xy, p.xy) < POI_DEDUPE_M:
                dup = True
                break
        if not dup:
            kept.append(p)
    kept.sort(key=lambda p: (POI_ORDER.get(p.category, 9), p.name))
    return kept


def load_extra_pois(path, profile: dict) -> list[Poi]:
    """手工补充地标（OSM 未映射的雪具大厅/酒店/主峰等），坐标取参考数据。"""
    from pathlib import Path as _P
    p = _P(path)
    if not p.exists():
        return []
    raw = json.loads(p.read_text(encoding="utf-8"))
    origin = tuple(profile["origin_wgs84"])
    out = []
    for item in raw.get("pois", []):
        name = (item.get("name") or "").strip()
        if not name:
            continue
        poi = Poi(osm_id=str(item.get("id") or ("x-" + name)),
                  name=name,
                  category=item.get("category") or "other",
                  lon=float(item["lon"]), lat=float(item["lat"]),
                  elevation=(float(item["elevation"])
                             if item.get("elevation") is not None else None),
                  source=item.get("source") or "curated")
        poi.xy = ll_to_xy(origin, poi.lon, poi.lat)
        out.append(poi)
    return out


def merge_pois(base: list[Poi], extra: list[Poi],
               dedupe_m: float = 80.0) -> list[Poi]:
    """合并两组地标：同名且近邻的保留 base（OSM 优先），其余追加。"""
    out = list(base)
    for p in extra:
        if any(q.name == p.name and math.dist(q.xy, p.xy) < dedupe_m for q in out):
            continue
        out.append(p)
    out.sort(key=lambda p: (POI_ORDER.get(p.category, 9), p.name))
    return out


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
