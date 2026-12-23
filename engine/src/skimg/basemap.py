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
# 分层设色 / 等高线 / 地形出图（M1 视觉重制）
# ---------------------------------------------------------------------------

# 高程色带（雪场图审美：谷底冷青灰 → 岩坡灰蓝 → 高处雪白）
RAMP: list[tuple[float, tuple[int, int, int]]] = [
    (0.00, (66, 90, 104)),
    (0.18, (100, 128, 146)),
    (0.35, (138, 166, 182)),
    (0.52, (172, 196, 210)),
    (0.68, (204, 220, 232)),
    (0.84, (228, 238, 246)),
    (1.00, (246, 249, 252)),
]


def terrain_color(elev: float, lo: float, hi: float) -> tuple[int, int, int]:
    """按高程线性映射到雪场色带；超出范围自动夹取。"""
    if not math.isfinite(elev):
        elev = lo
    if not math.isfinite(lo):
        lo = 0.0
    if not math.isfinite(hi) or hi <= lo:
        t = 0.5
    else:
        t = (elev - lo) / (hi - lo)
        t = max(0.0, min(1.0, t))
    for i in range(len(RAMP) - 1):
        t0, c0 = RAMP[i]
        t1, c1 = RAMP[i + 1]
        if t <= t1:
            f = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
            return (int(round(c0[0] + (c1[0] - c0[0]) * f)),
                    int(round(c0[1] + (c1[1] - c0[1]) * f)),
                    int(round(c0[2] + (c1[2] - c0[2]) * f)))
    return RAMP[-1][1]


def terrain_lut() -> np.ndarray:
    """256 级色带查表（向量化出图用）。"""
    return np.array([terrain_color(i / 255.0 * 5000.0, 0.0, 5000.0)
                     for i in range(256)], dtype=np.float32)


def contour_mask(dem: np.ndarray, interval: float = 50.0) -> np.ndarray:
    """高程跨过 interval 整数倍的像素（等高线）。平坦处返回全 False。"""
    d = np.asarray(dem, dtype=np.float32)
    valid = np.isfinite(d)
    safe = np.where(valid, d, 0.0)
    band = np.floor(safe / float(interval))
    mask = np.zeros(d.shape, dtype=bool)
    if d.shape[0] > 1:
        mask[1:, :] |= (band[1:, :] != band[:-1, :]) & valid[1:, :] & valid[:-1, :]
    if d.shape[1] > 1:
        mask[:, 1:] |= (band[:, 1:] != band[:, :-1]) & valid[:, 1:] & valid[:, :-1]
    return mask


def _upscale(arr: np.ndarray, size: int) -> np.ndarray:
    img = Image.fromarray(np.asarray(arr, dtype=np.float32), mode="F")
    return np.asarray(img.resize((size, size), Image.LANCZOS), dtype=np.float32)


def _smooth(arr: np.ndarray, passes: int = 2) -> np.ndarray:
    """3x3 均值模糊若干次：抑制 DEM 上采样带来的颗粒噪点。"""
    a = np.asarray(arr, dtype=np.float32)
    for _ in range(passes):
        p = np.pad(a, 1, mode="edge")
        a = (p[:-2, :-2] + p[:-2, 1:-1] + p[:-2, 2:]
             + p[1:-1, :-2] + p[1:-1, 1:-1] + p[1:-1, 2:]
             + p[2:, :-2] + p[2:, 1:-1] + p[2:, 2:]) / 9.0
    return a


def _dilate(mask: np.ndarray) -> np.ndarray:
    """4 邻域膨胀 1 px（让计曲线更粗、更易读）。"""
    m = mask.copy()
    m[1:, :] |= mask[:-1, :]
    m[:-1, :] |= mask[1:, :]
    m[:, 1:] |= mask[:, :-1]
    m[:, :-1] |= mask[:, 1:]
    return m


def render_relief(dem: np.ndarray, size: int = 4096,
                  interval: float = 50.0, major_interval: float = 200.0,
                  ) -> Image.Image:
    """DEM → 分层设色 + 晕渲 + 等高线的 RGB 底图（雪场底图风格）。"""
    d = np.asarray(dem, dtype=np.float32)
    if d.ndim != 2:
        raise ValueError("dem 必须是二维数组")
    filled = d.copy()
    if not np.isfinite(filled).all():
        med = float(np.nanmedian(filled)) if np.isfinite(filled).any() else 0.0
        filled[~np.isfinite(filled)] = med
    filled = _smooth(filled, 3)

    up = _upscale(filled, size)
    lo = float(np.percentile(up, 2))
    hi = float(np.percentile(up, 98))
    if hi - lo < 1.0:
        hi = lo + 1.0

    # 色带（按高程归一化后查表）：先定高程色，再叠光影
    t = np.clip((up - lo) / (hi - lo), 0.0, 1.0)
    idx = (t * 255.0).astype(np.uint8)
    lut = terrain_lut()
    rgb = lut[idx].astype(np.float32)

    # 晕渲：原始分辨率计算后放大（避免上采样把坡度抹平）；整体提亮
    hs = hillshade(filled).astype(np.float32) / 255.0
    shade = 0.80 + 0.20 * _upscale(hs, size)
    rgb *= shade[..., None]

    # 坡度（用于抑制陡坡上的密集细等高线）
    dy, dx = np.gradient(filled)
    steep = _upscale(np.clip(np.hypot(dx, dy), 0.0, 2.0), size)

    # 等高线：细线 50 m（陡坡处跳过，避免线团），粗线 200 m 始终保留
    minor = contour_mask(up, interval) & (steep < 0.55)
    major = _dilate(contour_mask(up, major_interval))
    rgb[minor] *= 0.74
    rgb[major] *= 0.56

    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB")


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

def build_basemap(profile: dict, out_dir: Path, zoom: int = 15,
                  cache_dir: Path | None = None,
                  size: int = 3072) -> Path:
    cache = cache_dir or (Path(__file__).resolve().parents[2] / ".cache")
    bbox = tuple(profile["bbox_wgs84"])
    dem, (x0, y0, x1, y1) = build_dem(bbox, zoom, cache)

    # 分层设色 + 晕渲 + 等高线（原型设计 §9.1）
    img = render_relief(dem, size=size)
    # 256 色量化：4K 直出 RGB PNG 近 10 MB，量化后约 1/3，侧载包体更可控
    img = img.quantize(colors=256, method=Image.MEDIANCUT,
                       dither=Image.FLOYDSTEINBERG)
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

    tl = pixel_to_ll(0, 0, size, size)
    br = pixel_to_ll(size, size, size, size)
    geo = {
        "image": "basemap.png", "width": size, "height": size,
        "top_left": [round(tl[0], 6), round(tl[1], 6)],
        "bottom_right": [round(br[0], 6), round(br[1], 6)],
        "projection": "web-mercator",
        "attribution": "AWS Terrain Tiles (Terrarium): USGS SRTM/GMTED2010, NOAA ETOPO1 | https://registry.opendata.aws/terrain-tiles/",
    }
    (out_dir / "geo.json").write_text(
        json.dumps(geo, ensure_ascii=False, indent=1), encoding="utf-8")
    return png
