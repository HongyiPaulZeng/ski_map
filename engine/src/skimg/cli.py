"""cli: build / fetch / replay 子命令入口（原型设计 §11）。

用法：
  python -m skimg.cli fetch --resort koktokay   # M0 真实抓取（落缓存）
  python -m skimg.cli build  --resort koktokay   # M1 产出雪场包（后续里程碑）
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]          # D:\ski_map
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from skimg.fetch_osm import fetch_overpass  # noqa: E402


def load_profile(resort_id: str) -> dict:
    p = REPO / "data" / "resorts" / resort_id / "profile.json"
    if not p.exists():
        raise FileNotFoundError("profile 不存在: %s" % p)
    return json.loads(p.read_text(encoding="utf-8"))


def cmd_fetch(args):
    prof = load_profile(args.resort)
    min_lat, min_lon, max_lat, max_lon = prof["bbox_wgs84"]
    print("抓取 %s bbox=%s ..." % (args.resort, prof["bbox_wgs84"]))
    data = fetch_overpass(args.resort, (min_lat, min_lon, max_lat, max_lon),
                          force=args.force)
    ways_downhill = sum(1 for e in data["elements"]
                        if e.get("type") == "way"
                        and e.get("tags", {}).get("piste:type") == "downhill")
    ways_lift = sum(1 for e in data["elements"]
                    if e.get("type") == "way" and "aerialway" in e.get("tags", {}))
    nodes_lift = sum(1 for e in data["elements"]
                     if e.get("type") == "node" and "aerialway" in e.get("tags", {}))
    print("OK elements=%d downhill_ways=%d lift_ways=%d lift_nodes=%d"
          % (len(data["elements"]), ways_downhill, ways_lift, nodes_lift))


def main(argv=None):
    ap = argparse.ArgumentParser("skimg")
    sub = ap.add_subparsers(dest="cmd", required=True)

    f = sub.add_parser("fetch", help="Overpass 抓取并缓存")
    f.add_argument("--resort", required=True)
    f.add_argument("--force", action="store_true", help="忽略缓存强制抓取")
    f.set_defaults(func=cmd_fetch)

    args = ap.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
