"""test_basemap: 底图重制（分层设色 + 晕渲 + 等高线）纯函数测试。

TDD：先写测试，再实现 terrain_color / contour_mask / render_relief。
不触网：合成 DEM 数组。
"""

import os
import sys

import numpy as np
import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.basemap import contour_mask, render_relief, terrain_color


def _hill(n=64, size=1200.0):
    """一个圆形山丘：中心高，四周低。"""
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    cx = cy = (n - 1) / 2.0
    r = np.hypot(xx - cx, yy - cy) / (n / 2.0)
    return (size * (1.0 - np.clip(r, 0, 1)) + 1800.0).astype(np.float32)


def test_terrain_color_brightens_with_elevation():
    low = terrain_color(1800.0, 1800.0, 3100.0)
    mid = terrain_color(2450.0, 1800.0, 3100.0)
    high = terrain_color(3100.0, 1800.0, 3100.0)
    assert sum(low) < sum(mid) < sum(high)


def test_terrain_color_high_is_snow_white():
    high = terrain_color(3100.0, 1800.0, 3100.0)
    assert min(high) >= 225


def test_terrain_color_low_is_cold_dark():
    low = terrain_color(1800.0, 1800.0, 3100.0)
    assert max(low) < 160


def test_terrain_color_clamps_out_of_range():
    below = terrain_color(0.0, 1800.0, 3100.0)
    above = terrain_color(9999.0, 1800.0, 3100.0)
    assert below == terrain_color(1800.0, 1800.0, 3100.0)
    assert above == terrain_color(3100.0, 1800.0, 3100.0)


def test_terrain_color_degenerate_range_does_not_crash():
    c = terrain_color(2000.0, 2000.0, 2000.0)
    assert len(c) == 3 and all(0 <= v <= 255 for v in c)


def test_contour_mask_marks_interval_crossings():
    # 每行 +10 m，每 50 m 一条等高线 → 60 行 0..590 m 约 11~12 条
    dem = (np.arange(60, dtype=np.float32) * 10.0).reshape(60, 1)
    mask = contour_mask(dem, interval=50.0)
    assert mask.shape == dem.shape
    rows = np.where(mask[:, 0])[0]
    assert 10 <= len(rows) <= 12


def test_contour_mask_empty_on_flat_terrain():
    dem = np.full((20, 20), 2000.0, dtype=np.float32)
    mask = contour_mask(dem, interval=50.0)
    assert not mask.any()


def test_render_relief_returns_rgb_image_of_requested_size():
    dem = _hill()
    img = render_relief(dem, size=256)
    assert img.size == (256, 256)
    assert img.mode == "RGB"


def test_render_relief_is_not_uniform():
    img = render_relief(_hill(), size=256)
    arr = np.asarray(img, dtype=np.float32)
    assert arr.std() > 5.0


def test_render_relief_shows_contours_darker_than_neighbors():
    """等高线像素应比其上下相邻行更暗。"""
    dem = (np.arange(200, dtype=np.float32) * 5.0).reshape(200, 1)
    dem = np.repeat(dem, 8, axis=1)
    img = render_relief(dem, size=200)
    arr = np.asarray(img.convert("L"), dtype=np.float32)
    mask = contour_mask(dem, interval=50.0)
    rows = np.where(mask[:, 0])[0]
    r = int(rows[len(rows) // 2] * 200 / dem.shape[0])
    if 3 < r < 195:
        lum = arr[:, 4]
        near = lum[r - 3:r + 4].min()          # 平滑会让线略偏移，取窗口内最暗
        far = (lum[r - 10] + lum[r + 10]) / 2.0
        assert near < far - 1.0
