"""fetch_osm: Overpass 抽取 + 磁盘缓存（引擎中唯一接触此 API 的模块）。

对应 docs/原型设计.md §6.1 与 M0 验收：响应落缓存、可离线重跑。
"""

from __future__ import annotations

import hashlib
import json
import time
import urllib.parse
import urllib.request
from pathlib import Path

# 双端点互备（原型设计 §6.1；实测 overpass-api.de 大 bbox 易 504）
ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
]
USER_AGENT = "ski_map-engine/0.1 (github.com/HongyiPaulZeng/ski_map)"
RETRIES_PER_ENDPOINT = 2  # 指数退避 2, 8 s

CACHE_DIR = Path(__file__).resolve().parents[2] / ".cache"  # engine/.cache（gitignore）

# Overpass QL 模板（bbox = min_lat, min_lon, max_lat, max_lon）
QUERY_TEMPLATE = """
[out:json][timeout:180];
(
  way["piste:type"="downhill"]({bbox});
  way["piste:type"="nordic"]({bbox});
  way["aerialway"]({bbox});
  node["aerialway"]({bbox});
);
(._;>;);
out body;
"""

# 地标单独查（out center 避免把建物几何全量拉回，显著降低 Overpass 负载）
POI_QUERY_TEMPLATE = """
[out:json][timeout:120];
(
  node["aerialway"]({bbox});
  node["natural"="peak"]({bbox});
  node["tourism"~"^(hotel|hostel|guest_house|motel|apartment|alpine_hut|wilderness_hut|chalet)$"]({bbox});
  node["amenity"~"^(restaurant|cafe|fast_food|bar|pub|ice_cream|parking)$"]({bbox});
  way["tourism"~"^(hotel|hostel|guest_house|motel|apartment|alpine_hut|wilderness_hut)$"]({bbox});
  way["amenity"~"^(restaurant|cafe|fast_food|bar|pub|parking)$"]({bbox});
);
out tags center;
"""


def cache_path(resort_id: str, bbox: tuple[float, float, float, float]) -> Path:
    key = "%s|%s" % (resort_id, ",".join("%.4f" % v for v in bbox))
    h = hashlib.sha1(key.encode()).hexdigest()[:12]
    return CACHE_DIR / ("osm-%s-%s.json" % (resort_id, h))


def cache_path(resort_id: str, bbox: tuple[float, float, float, float],
               kind: str = "osm") -> Path:
    key = "%s|%s" % (resort_id, ",".join("%.4f" % v for v in bbox))
    h = hashlib.sha1(key.encode()).hexdigest()[:12]
    return CACHE_DIR / ("%s-%s-%s.json" % (kind, resort_id, h))


def _run_query(cp: Path, query: str) -> dict:
    """执行 Overpass 查询并落缓存（双端点 + 指数退避）。"""
    body = urllib.parse.urlencode({"data": query}).encode()
    last_err: Exception | None = None
    for ep in ENDPOINTS:
        for attempt in range(RETRIES_PER_ENDPOINT):
            try:
                req = urllib.request.Request(ep, data=body,
                                             headers={"User-Agent": USER_AGENT})
                with urllib.request.urlopen(req, timeout=240) as r:
                    raw = r.read().decode("utf-8", "replace")
                data = json.loads(raw)  # 解析失败 → 抛出，进入重试
                cp.parent.mkdir(parents=True, exist_ok=True)
                cp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
                return data
            except Exception as e:  # noqa: BLE001 统一按可重试处理
                last_err = e
                time.sleep(2 * (4 ** attempt))
    raise RuntimeError("Overpass 全部端点失败: %s / 最后错误: %s"
                       % (ENDPOINTS, last_err))


def fetch_overpass(resort_id: str,
                   bbox: tuple[float, float, float, float],
                   force: bool = False,
                   ) -> dict:
    """抓取雪道/缆车 OSM 数据；有缓存则直接读（离线可跑）。

    bbox: (min_lat, min_lon, max_lat, max_lon)
    返回 Overpass JSON dict（elements + osm3s 元信息）。
    """
    cp = cache_path(resort_id, bbox)
    if not force and cp.exists():
        return json.loads(cp.read_text(encoding="utf-8"))
    q = QUERY_TEMPLATE.format(bbox=",".join("%.5f" % v for v in bbox))
    return _run_query(cp, q)


def fetch_pois(resort_id: str,
               bbox: tuple[float, float, float, float],
               force: bool = False,
               ) -> dict:
    """抓取地标（峰顶/缆车站/住宿/餐饮/停车场）OSM 数据；单独查询 + 独立缓存。"""
    cp = cache_path(resort_id, bbox, kind="osm-poi")
    if not force and cp.exists():
        return json.loads(cp.read_text(encoding="utf-8"))
    q = POI_QUERY_TEMPLATE.format(bbox=",".join("%.5f" % v for v in bbox))
    return _run_query(cp, q)
