"""package: 组装雪场包 package.json（符合 specs/resort-package.schema.json v1）。"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

from skimg.normalize import Normalized
from skimg.topo import Graph, LogicPiste

REPO = Path(__file__).resolve().parents[3]

SPEED_BY_TYPE = {
    "gondola": 5.0, "chairlift": 3.0, "tbar": 2.5, "platter": 2.2,
    "ropetow": 1.8, "jbar": 2.5, "cable_car": 5.0, "magic_carpet": 1.0,
}
BOARDING_SEC = 60.0


def build_package(profile: dict, n: Normalized, pistes: list[LogicPiste],
                  g: Graph, warnings: list[dict,
                  ], pois: list | None = None) -> dict:
    import math
    lifts_out = []
    for lw in n.lifts:
        if len(lw.polyline_xy) < 2:
            continue
        length = sum(math.dist(lw.polyline_xy[i], lw.polyline_xy[i + 1])
                     for i in range(len(lw.polyline_xy) - 1))
        speed = SPEED_BY_TYPE.get(lw.type, 2.5)
        lifts_out.append({
            "id": "l_%d" % lw.way_id, "name": lw.name, "type": lw.type,
            "source_way_id": lw.way_id,
            "length_m": round(length, 1),
            "est_sec": round(length / speed + BOARDING_SEC),
            "bidirectional": False,
            "from": list(lw.polyline_xy[0]),
            "to": list(lw.polyline_xy[-1]),
        })

    pistes_out = []
    for lp in pistes:
        length = sum(math.dist(lp.polyline_xy[i], lp.polyline_xy[i + 1])
                     for i in range(len(lp.polyline_xy) - 1))
        pistes_out.append({
            "id": lp.pid, "name": lp.name, "ref": lp.ref,
            "difficulty": lp.difficulty,
            "source_way_ids": lp.source_way_ids,
            "length_m": round(length, 1),
            "status": "groomed" if lp.groomed else "ungroomed",
            "polyline": [[round(x, 2), round(y, 2)] for x, y in lp.polyline_xy],
        })

    nodes_out = [{"id": nid, "xy": [xy[0], xy[1]]}
                 for nid, xy in g.nodes.items()]
    edges_out = [{"id": e["id"], "u": e["u"], "v": e["v"], "type": e["type"],
                  "length_m": e["length_m"],
                  **({"piste_id": e["piste_id"]} if "piste_id" in e else {}),
                  **({"way_id": e["way_id"]} if "way_id" in e else {})}
                 for e in g.edges]

    pois_out = []
    for p in (pois or []):
        pois_out.append({
            "id": p.osm_id, "name": p.name, "category": p.category,
            "xy": [round(p.xy[0], 1), round(p.xy[1], 1)],
            "elevation": (round(p.elevation, 1)
                          if getattr(p, "elevation", None) is not None else None),
        })

    return {
        "schema_version": 2,
        "resort": {
            "id": profile["id"], "name": profile["name"],
            "bbox": list(profile["bbox_wgs84"]),
            "origin": list(profile["origin_wgs84"]),
        },
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "sources": [
            {"name": "OpenStreetMap contributors", "license": "ODbL-1.0",
             "url": "https://www.openstreetmap.org/copyright"},
            {"name": "aisquare 雪道手册（命名参考）",
             "license": "OSM 衍生，见 https://www.aisquare.online/ski/",
             "url": "https://www.aisquare.online/ski/?resort=%s" % profile["id"]},
        ],
        "pistes": pistes_out,
        "lifts": lifts_out,
        "pois": pois_out,
        "graph": {"nodes": nodes_out, "edges": edges_out},
        "warnings": warnings,
    }


def write_package(pkg: dict, out_dir: Path) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    p = out_dir / "package.json"
    p.write_text(json.dumps(pkg, ensure_ascii=False, indent=1), encoding="utf-8")
    return p
