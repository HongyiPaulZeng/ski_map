"""golden_cases: 判定 engine 的基准用例集（与 tests/test_locate.py 同几何）。

用途：为 Swift 端生成对照基准 specs/golden/<case>.json。
生成：python -m skimg.cli golden --out <dir>
"""

from __future__ import annotations

from skimg.locate import Fix, Junction, LocateConfig, LocateEngine, Seg

PA = [Seg("pA", 0, 0, 0, 1000)]
PB = [Seg("pB", 0, 1000, 200, 1300)]
PA_PAR = [Seg("pA", 0, 0, 0, 1000), Seg("pB2", 10, 0, 10, 1000)]


def _line(track, speed=6.0, course=0.0):
    return [Fix(x, y, float(i), speed, course) for i, (x, y) in enumerate(track)]


CASES = {}


def case(name):
    def deco(fn):
        CASES[name] = fn
        return fn
    return deco


@case("01_straight_enter")
def _01():
    return (_line([(30, -50), (25, -40), (20, -30), (15, -20), (10, -10),
                   (5, 0), (2, 10), (0, 20), (0, 30), (0, 60)]), PA, [])


@case("03_parallel_20m_no_enter")
def _03():
    return (_line([(20, i) for i in range(0, 200, 10)]), PA, [])


@case("04_perpendicular_no_enter")
def _04():
    return (_line([(i * 10 - 50, 500) for i in range(15)], course=90.0), PA, [])


@case("05_parallel_sticky")
def _05():
    fixes = [Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(20)] \
          + [Fix(x, 200 + i * 5, 20.0 + i, 6.0, 0.0)
             for i, x in enumerate([5, 8, 6, 9, 7, 8, 5, 6, 8, 9, 7, 5])]
    return (fixes, PA_PAR, [])


@case("06_junction_switch")
def _06():
    fixes = ([Fix(0, 900 + i * 10, float(i), 6.0, 0.0) for i in range(12)]
             + [Fix(0 + 18 * i, 1000 + 27 * i, 12.0 + i, 6.0, 33.7)
                for i in range(1, 15)])
    return (fixes, PA + PB, [Junction(0, 1000)])


@case("07_still_suspend")
def _07():
    fixes = ([Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(10)]
             + [Fix(0, 100, 10.0 + i, 0.5, 0.0) for i in range(41)])
    return (fixes, PA, [])


@case("09_jitter_no_flap")
def _09():
    fixes = [Fix((((i % 3) - 1) * 10), i * 10, float(i), 6.0, 0.0) for i in range(60)]
    return (fixes, PA, [])


@case("10_beyond_end_no_enter")
def _10():
    return (_line([(i - 50, -40) for i in range(15)]), PA, [])


@case("11_cooldown_suppress")
def _11():
    fixes = ([Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(10)]
             + [Fix(30, 100 + i * 5, 10.0 + i, 6.0, 90.0) for i in range(12)]
             + [Fix(0, 180 + i * 10, 30.0 + i, 6.0, 0.0) for i in range(15)])
    return (fixes, PA, [])


@case("12_low_speed_no_enter")
def _12():
    return ([Fix(0, i * 1.0, float(i), 1.0, 0.0) for i in range(40)], PA, [])


@case("14_reverse_still_enter")
def _14():
    return ([Fix(0, 1000 - i * 10, float(i), 6.0, 180.0) for i in range(20)], PA, [])


def run_case(name: str) -> dict:
    fixes, segs, junctions = CASES[name]()
    eng = LocateEngine(LocateConfig())
    events = []
    for f in fixes:
        for e in eng.step(f, segs, junctions):
            events.append({"kind": e.kind, "t": round(e.t, 2),
                           "piste_id": e.piste_id,
                           "reason": e.reason})
    cfg = LocateConfig()
    return {
        "schema_version": 1,
        "case": name,
        "locate_config": {k: getattr(cfg, k) for k in cfg.__dataclass_fields__},
        "fixture": {
            "fixes": [{"x": f.x, "y": f.y, "t": f.t, "speed": f.speed,
                       "course": f.course, "alt": f.alt} for f in fixes],
            "segs": [{"piste_id": s.piste_id, "ax": s.ax, "ay": s.ay,
                      "bx": s.bx, "by": s.by} for s in segs],
            "junctions": [{"x": j.x, "y": j.y} for j in junctions],
        },
        "events": events,
    }
