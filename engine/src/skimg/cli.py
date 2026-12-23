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

from skimg.fetch_osm import fetch_overpass, fetch_pois  # noqa: E402
from skimg.normalize import (extract_pois, load_aisquare_reference,  # noqa: E402
                             load_extra_pois, merge_pois, normalize)
from skimg.topo import build_graph, merge_same_name  # noqa: E402
from skimg.package import build_package, write_package  # noqa: E402
from skimg.basemap import build_basemap  # noqa: E402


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


def cmd_build(args):
    prof = load_profile(args.resort)
    min_lat, min_lon, max_lat, max_lon = prof["bbox_wgs84"]
    data = fetch_overpass(args.resort, (min_lat, min_lon, max_lat, max_lon))
    if args.no_poi:
        poi_data = {"elements": []}
    else:
        poi_data = fetch_pois(args.resort, (min_lat, min_lon, max_lat, max_lon),
                              force=getattr(args, "force", False))

    n = normalize(data, prof)
    print("normalized: pistes=%d lifts=%d warnings=%d"
          % (len(n.pistes), len(n.lifts), len(n.warnings)))

    # aisquare 覆盖层补名（伪名跳过；带预估字样仍写入但标 source 待人工复核）
    if not args.no_reference:
        ref = load_aisquare_reference(args.resort)
        applied = 0
        for p in n.pistes + n.lifts:
            info = ref.get(p.way_id)
            if info and not getattr(p, "name", None):
                p.name = info["name"]
                applied += 1
        print("aisquare reference applied: %d" % applied)
        if applied:
            n.warnings = [w for w in n.warnings if w["code"] != "UNNAMED_PISTE"] or n.warnings

    lp, w_merge = merge_same_name(n)
    g, w_graph = build_graph(n, lp)
    all_warnings = n.warnings + w_merge + w_graph
    print("logic pistes=%d nodes=%d edges=%d warnings=%d"
          % (len(lp), len(g.nodes), len(g.edges), len(all_warnings)))

    pois = extract_pois(poi_data, prof)
    extra_path = REPO / "data" / "resorts" / args.resort / "pois.extra.json"
    extra = load_extra_pois(extra_path, prof)
    if extra:
        before = len(pois)
        pois = merge_pois(pois, extra)
        print("extra pois: %d (%d 新增)" % (len(extra), len(pois) - before))
    print("pois=%d (%s)" % (len(pois), ", ".join(
        sorted({"%s:%d" % (c, sum(1 for p in pois if p.category == c))
                for c in {p.category for p in pois}}))))

    pkg = build_package(prof, n, lp, g, all_warnings, pois=pois)
    out = REPO / "out" / "packages" / args.resort
    p = write_package(pkg, out)
    print("package written: %s (%.1f KB)"
          % (p, p.stat().st_size / 1024))
    if all_warnings:
        print("warnings:", json.dumps(all_warnings, ensure_ascii=False)[:400])
    if not args.no_basemap:
        png = build_basemap(prof, out)
        print("basemap written: %s (%.1f KB)"
              % (png, png.stat().st_size / 1024))
        print("ALL DONE M1 for %s" % args.resort)


def cmd_golden(args):
    from skimg.golden_cases import CASES, run_case
    out = Path(args.out) if args.out else (REPO / "specs" / "golden")
    out.mkdir(parents=True, exist_ok=True)
    for name in sorted(CASES):
        g = run_case(name)
        p = out / ("%s.json" % name)
        p.write_text(json.dumps(g, ensure_ascii=False, indent=1), encoding="utf-8")
        print("golden: %s events=%d" % (p.name, len(g["events"])))


def main(argv=None):
    ap = argparse.ArgumentParser("skimg")
    sub = ap.add_subparsers(dest="cmd", required=True)

    f = sub.add_parser("fetch", help="Overpass 抓取并缓存")
    f.add_argument("--resort", required=True)
    f.add_argument("--force", action="store_true", help="忽略缓存强制抓取")
    f.set_defaults(func=cmd_fetch)

    b = sub.add_parser("build", help="产出雪场包（M1）")
    b.add_argument("--resort", required=True)
    b.add_argument("--no-reference", action="store_true",
                   help="跳过 aisquare 命名参考")
    b.add_argument("--no-basemap", action="store_true", help="跳过底图（调试用）")
    b.add_argument("--no-poi", action="store_true", help="跳过地标抓取（调试用）")
    b.set_defaults(func=cmd_build)

    g = sub.add_parser("golden", help="生成 Swift 对照基准（specs/golden）")
    g.add_argument("--out", default=None)
    g.set_defaults(func=cmd_golden)

    args = ap.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
