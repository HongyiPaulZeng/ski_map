"""test_fetch_osm: 缓存与解析逻辑（不打真实网络）。

网络路径本身由 M0 的真实抓取验收（见 cli fetch）。
"""

import json
import os
import sys
from unittest import mock
from urllib.error import URLError

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

from skimg.fetch_osm import ENDPOINTS, cache_path, fetch_overpass


SAMPLE = {"elements": [{"type": "way", "id": 1}], "osm3s": {}}


def test_cache_roundtrip(tmp_path, monkeypatch):
    monkeypatch.setattr("skimg.fetch_osm.CACHE_DIR", tmp_path)
    bbox = (47.16, 89.66, 47.24, 89.82)

    # 第一次：网络返回 SAMPLE，落盘
    def fake_urlopen(req, timeout=None):
        class R:
            def read(self):
                return json.dumps(SAMPLE).encode()
            def __enter__(self):
                return self
            def __exit__(self, *a):
                return False
        return R()
    with mock.patch("skimg.fetch_osm.urllib.request.urlopen", fake_urlopen):
        d1 = fetch_overpass("koktokay", bbox)
    assert d1 == SAMPLE
    assert cache_path("koktokay", bbox).exists()

    # 第二次：断网（urlopen 抛错）也能命中缓存
    with mock.patch("skimg.fetch_osm.urllib.request.urlopen",
                    mock.Mock(side_effect=URLError("down"))):
        d2 = fetch_overpass("koktokay", bbox)
    assert d2 == SAMPLE


def test_cache_key_stable():
    a = cache_path("koktokay", (47.16, 89.66, 47.24, 89.82))
    b = cache_path("koktokay", (47.16, 89.66, 47.24, 89.82))
    c = cache_path("koktokay", (47.17, 89.66, 47.24, 89.82))
    assert a == b
    assert a != c


def test_endpoint_failover_runs_out(tmp_path, monkeypatch):
    monkeypatch.setattr("skimg.fetch_osm.CACHE_DIR", tmp_path)
    monkeypatch.setattr("skimg.fetch_osm.RETRIES_PER_ENDPOINT", 1)
    import time as _t
    monkeypatch.setattr(_t, "sleep", lambda s: None)
    with mock.patch("skimg.fetch_osm.urllib.request.urlopen",
                    mock.Mock(side_effect=URLError("down"))):
        try:
            fetch_overpass("x", (0, 0, 1, 1), force=True)
            assert False, "应当抛 RuntimeError"
        except RuntimeError as e:
            assert str(ENDPOINTS[0]) in str(e)
