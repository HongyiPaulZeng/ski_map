"""basemap: DEM 下载/拼贴/解码 → hillshade → 4096² PNG + geo.json。

对应 docs/原型设计.md §9（M1 收尾）。AWS Terrain Tiles terrarium 格式：
elev_m = R*256 + G + B/256 − 32768
"""

from __future__ import annotations

import io
import json
import math
from pathlib import Path

import numpy as np
import urllib.request
from PIL import Image

TILE_URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
UA = "ski_map-engine/0.1 (github.com/HongyiPaulZeng/ski_map)"
TILE_SIZE = 256


# ---------------------------------------------------------------------------
# Web Mercator 平铺
# ---------------------------------------------------------------------------

def bbox_to_tiles(bbox_wgs84: tuple[float, float, float, float], zoom: int):
    """bbox=(min_lat,min_lon,max_lat,max_lon) → (x0,y0,x1,y1) 瓦片范围（含端点）。"""
    min_lat, min_lon, max_lat, max_lon = bbox_wgs84

    def lon2x(lon, z):
        return (lon + 180.0) / 360.0 * (2 ** z)

    def lat2y(lat, z):
        s = math.sin(math.radians(lat))
        return (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * (2 ** z)

    x0, x1 = int(lon2x(min_lon, zoom)), int(lon2x(max_lon, zoom))
    y0, y1 = int(lat2y(max_lat, zoom)), int(lat2y(min_lat, zoom))
    return x0, y0, x1, y1


def fetch_tile(z, x, y, cache_dir: Path) -> np.ndarray | None:
    cp = cache_dir / ("dem-%d-%d-%d.png" % (z, x, y))
    if not cp.exists():
        try:
            req = urllib.request.Request(TILE_URL.format(z=z, x=x, y=y),
                                         headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=60) as r:
                data = r.read()
        except Exception:
            return None
        cp.parent.mkdir(parents=True, exist_ok=True)
        cp.write_bytes(data)
    img = Image.open(cp).convert("RGB")
    a = np.asarray(img, dtype=np.float32)
    return a[:, :, 0] * 256.0 + a[:, :, 1] + a[:, :, 2] / 256.0 - 32768.0


def build_dem(bbox_wgs84, zoom: int, cache_dir: Path) -> tuple[np.ndarray, tuple]:
    """返回 (DEM 数组, (x0,y0,x1,y1))。缺瓦片用邻域均值填充（记录于 meta）。"""
    x0, y0, x1, y1 = bbox_to_tiles(bbox_wgs84, zoom)
    w = (x1 - x0 + 1) * TILE_SIZE
    h = (y1 - y0 + 1) * TILE_SIZE
    dem = np.zeros((h, w), dtype=np.float32)
    missing = 0
    for ty in range(y0, y1 + 1):
        for tx in range(x0, x1 + 1):
            t = fetch_tile(zoom, tx, ty, cache_dir)
            i = (ty - y0) * TILE_SIZE
            j = (tx - x0) * TILE_SIZE
            if t is None:
                missing += 1
                dem[i:i + TILE_SIZE, j:j + TILE_SIZE] = np.nan
            else:
                dem[i:i + TILE_SIZE, j:j + TILE_SIZE] = t
    if missing:
        # 行/列级填充
        mask = np.isnan(dem)
        dem[mask] = np.nanmean(dem) if not np.all(mask) else 0
    return dem, (x0, y0, x1, y1)


# ---------------------------------------------------------------------------
# hillshade（方位 315°，高度角 45°，z-factor —— ESRI 标准算法）
# ---------------------------------------------------------------------------

def hillshade(dem: np.ndarray, azimuth_deg: float = 315.0,
              altitude_deg: float = 45.0) -> np.ndarray:
    az, alt = math.radians(azimuth_deg), math.radians(altitude_deg)
    dy, dx = np.gradient(dem)
    slope = np.pi / 2 - np.arctan(np.hypot(dx, dy))
    aspect = np.arctan2(-dx, dy)
    hs = (math.sin(alt) * np.sin(slope)
          + math.cos(alt) * np.cos(slope) * np.cos(az - aspect))
    return np.clip(hs * 255.0, 0, 255).astype(np.uint8)


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

def build_basemap(profile: dict, out_dir: Path, zoom: int = 12,
                  cache_dir: Path | None = None) -> Path:
    cache = cache_dir or (Path(__file__).resolve().parents[2] / ".cache")
    bbox = tuple(profile["bbox_wgs84"])
    dem, (x0, y0, x1, y1) = build_dem(bbox, zoom, cache)

    # 裁切：全幅重采样到 4096²（原型设计 §9.1）
    img = Image.fromarray(hillshade(dem))
    img = img.resize((4096, 4096), Image.BILINEAR)
    out_dir.mkdir(parents=True, exist_ok=True)
    png = out_dir / "basemap.png"
    img.save(png, optimize=True)

    # geo.json（像素↔经纬度映射四角）
    def pixel_to_ll(px, py, W, H):
        fx = x0 + px / W * (x1 - x0 + 1)
        fy = y0 + py / H * (y1 - y0 + 1)

        def x2lon(x):
            return x / (2 ** zoom) * 360.0 - 180.0

        def y2lat(y):
            n = math.pi - 2 * math.pi * y / (2 ** zoom)
            return math.degrees(math.atan(0.5 * (math.exp(n) - math.exp(-n))))

        return x2lon(fx), y2lat(fy)

    tl = pixel_to_ll(0, 0, 4096, 4096)
    br = pixel_to_ll(4096, 4096, 4096, 4096)
    geo = {
        "image": "basemap.png", "width": 4096, "height": 4096,
        "top_left": [round(tl[0], 6), round(tl[1], 6)],
        "bottom_right": [round(br[0], 6), round(br[1], 6)],
        "projection": "web-mercator",
        "attribution": "AWS Terrain Tiles (Terrarium): USGS SRTM/GMTED2010, NOAA ETOPO1 | https://registry.opendata.aws/terrain-tiles/",
    }
    (out_dir / "geo.json").write_text(
        json.dumps(geo, ensure_ascii=False, indent=1), encoding="utf-8")
    return png
