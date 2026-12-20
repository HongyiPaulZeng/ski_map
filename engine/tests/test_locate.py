"""test_locate: 判定状态机 14 用例（TDD，先写测试）。

用例编号与 docs/原型设计.md §13.1 一一对应。
坐标全部使用局部米制合成几何（离线、确定性）。
"""

import math
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import pytest

from skimg.locate import Fix, Junction, LocateConfig, LocateEngine, Seg


# ---------------------------------------------------------------------------
# 合成几何工具
# ---------------------------------------------------------------------------

PISTE_A = [Seg("pA", 0, 0, 0, 1000)]            # 一条沿 y 轴正直的雪道
PISTE_B = [Seg("pB", 0, 1000, 200, 1300)]       # 岔出的斜向道（路口在 (0,1000)）
CFG = LocateConfig()


def run(engine, fixes, segs, junctions=None):
    events = []
    for f in fixes:
        events.extend(engine.step(f, segs, junctions))
    return events


def line_fixes(track, speed=6.0, dt=1.0, course=0.0):
    """track: [(x,y), ...] 每秒一帧。"""
    return [Fix(x, y, i * dt, speed, course) for i, (x, y) in enumerate(track)]


# ---------------------------------------------------------------------------
# 1. 直线上正常进入 → 1 次 ENTER
# ---------------------------------------------------------------------------

def test_01_enter_on_straight_piste():
    eng = LocateEngine(CFG)
    fixes = line_fixes([(30, -50), (25, -40), (20, -30), (15, -20), (10, -10),
                        (5, 0), (2, 10), (0, 20), (0, 30), (0, 60)])
    ev = run(eng, fixes, PISTE_A)
    enters = [e for e in ev if e.kind == "ENTER"]
    assert len(enters) == 1
    assert enters[0].piste_id == "pA"
    assert enters[0].reason["frames"] >= CFG.confirm_frames


# 2. 沿同一道连续滑行 5 分钟 → 无重复 ENTER
# ---------------------------------------------------------------------------

def test_02_no_repeat_while_staying():
    eng = LocateEngine(CFG)
    fixes = [Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(300)]  # 300 帧 5 分钟
    ev = run(eng, fixes, PISTE_A)
    enters = [e for e in ev if e.kind == "ENTER"]
    assert len(enters) == 1


# 3. 距道中心 20 m 平行滑过 → 无 ENTER
# ---------------------------------------------------------------------------

def test_03_parallel_pass_20m_no_enter():
    eng = LocateEngine(CFG)
    fixes = line_fixes([(20, i) for i in range(0, 200, 10)])
    ev = run(eng, fixes, PISTE_A)
    assert not [e for e in ev if e.kind == "ENTER"]


# 4. 距道 5 m 但航向垂直（横穿）→ 无 ENTER
# ---------------------------------------------------------------------------

def test_04_perpendicular_cross_no_enter():
    eng = LocateEngine(CFG)
    fixes = line_fixes([(i * 10 - 50, 500) for i in range(15)], course=90.0)
    ev = run(eng, fixes, PISTE_A)
    assert not [e for e in ev if e.kind == "ENTER"]


# 5. 两条并行道（间距 10 m）反复摆动 → 只 ENTER 一次，粘性保持
# ---------------------------------------------------------------------------

def test_05_parallel_sticky():
    pA = [Seg("pA", 0, 0, 0, 1000)]
    pB = [Seg("pB", 10, 0, 10, 1000)]
    segs = pA + pB
    eng = LocateEngine(CFG)
    # 从 pA 进入，再横移到 pB 与 pA 之间摆动
    fixes = [Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(20)] \
          + [Fix(x, 200 + i * 5, 20.0 + i, 6.0, 0.0)
             for i, x in enumerate([5, 8, 6, 9, 7, 8, 5, 6, 8, 9, 7, 5])]
    ev = run(eng, fixes, segs)
    enters = [e for e in ev if e.kind == "ENTER"]
    assert len(enters) == 1
    assert all(e.piste_id == "pA" for e in enters)


# 6. 路口从 A 道切到 B 道 → EXIT A + ENTER B
# ---------------------------------------------------------------------------

def test_06_switch_at_junction():
    eng = LocateEngine(CFG)
    # 沿 A 到路口，再沿 B 方向滑
    fixes = ([Fix(0, 900 + i * 10, float(i), 6.0, 0.0) for i in range(12)]
             + [Fix(0 + 18 * i, 1000 + 27 * i, 12.0 + i, 6.0, 33.7)
                for i in range(1, 15)])
    junc = [Junction(0, 1000)]
    ev = run(eng, fixes, PISTE_A + PISTE_B, junc)
    kinds = [(e.kind, e.piste_id) for e in ev]
    assert ("ENTER", "pA") in kinds
    assert ("EXIT", "pA") in kinds
    assert ("ENTER", "pB") in kinds
    # 顺序：ENTER A 在前，EXIT A 紧邻 ENTER B
    i_exit = kinds.index(("EXIT", "pA"))
    assert kinds[i_exit + 1] == ("ENTER", "pB")


# 7. 道中静止 40 s → SUSPENDED，不产出 ENTER
# ---------------------------------------------------------------------------

def test_07_still_suspends():
    eng = LocateEngine(CFG)
    fixes = ([Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(10)]
             + [Fix(0, 100, 10.0 + i, 0.5, 0.0) for i in range(41)])
    ev = run(eng, fixes, PISTE_A)
    assert any(e.reason.get("reason_code") == "SUSPENDED" for e in ev if e.kind == "EXIT")


# 8. 缆车（上升 + 贴缆车线）→ 无雪道播报（本轮以"无 ENTER"近似：远离雪道线段）
# ---------------------------------------------------------------------------

def test_08_lift_no_piste_announce():
    lift_line = [Seg("pA", 5, 0, 5, 1000)]  # 演示用：即使有近线段，垂直上升场景由上层判定
    eng = LocateEngine(CFG)
    fixes = [Fix(50 - i, i * 10, float(i), 3.0, 45.0) for i in range(30)]  # 远离雪道
    ev = run(eng, fixes, PISTE_A)
    assert not [e for e in ev if e.kind == "ENTER"]
    assert lift_line  # 占位引用


# 9. GPS 抖动 ±10 m → 不产生抖动切换
# ---------------------------------------------------------------------------

def test_09_jitter_no_flapping():
    eng = LocateEngine(CFG)
    xs = []
    for i in range(60):
        x = ((i % 3) - 1) * 10  # -10, 0, +10 循环
        xs.append(Fix(x, i * 10, float(i), 6.0, 0.0))
    ev = run(eng, xs, PISTE_A)
    enters = [e for e in ev if e.kind == "ENTER"]
    exits = [e for e in ev if e.kind == "EXIT"]
    assert len(enters) == 1
    assert len(exits) == 0


# 10. 站在雪道端点外 20 m 平地 → 无 ENTER（投影落段外）
# ---------------------------------------------------------------------------

def test_10_beyond_endpoints_no_enter():
    eng = LocateEngine(CFG)
    fixes = line_fixes([(i - 50, -40) for i in range(15)], course=0.0)  # y=-40 < 0，段外
    ev = run(eng, fixes, PISTE_A)
    assert not [e for e in ev if e.kind == "ENTER"]


# 11. 冷却期内离开再进入同一道（<90 s）→ 不重复播报
# ---------------------------------------------------------------------------

def test_11_cooldown_suppresses_reenter():
    eng = LocateEngine(CFG)
    fixes = ([Fix(0, i * 10, float(i), 6.0, 0.0) for i in range(10)]     # 进入 pA
             + [Fix(30, 100 + i * 5, 10.0 + i, 6.0, 90.0) for i in range(12)]  # 横滑出（>25m）
             + [Fix(0, 180 + i * 10, 30.0 + i, 6.0, 0.0) for i in range(15)])  # 30s 后回到 pA
    ev = run(eng, fixes, PISTE_A)
    enters = [e for e in ev if e.kind == "ENTER"]
    assert len(enters) == 1  # 第二次进入在冷却期内，不播


# 12. 低速 1.0 m/s 沿道移动 → 无 ENTER（速度门限）
# ---------------------------------------------------------------------------

def test_12_low_speed_no_enter():
    eng = LocateEngine(CFG)
    fixes = [Fix(0, i * 1.0, float(i), 1.0, 0.0) for i in range(40)]
    ev = run(eng, fixes, PISTE_A)
    assert not [e for e in ev if e.kind == "ENTER"]


# 13. 40 m 短连接道快速通过 → 允许漏报，但不产生错误道名
# ---------------------------------------------------------------------------

def test_13_short_connector_no_wrong_name():
    short = [Seg("pSHORT", 200, 200, 240, 200)]
    eng = LocateEngine(CFG)
    fixes = [Fix(150 + i * 12, 200, float(i), 12.0, 90.0) for i in range(12)]
    ev = run(eng, fixes, short)
    ids = {e.piste_id for e in ev if e.kind == "ENTER"}
    assert len(ids) == 0 or ids == {"pSHORT"}


# 14. 反向滑行（倒滑）→ 正常 ENTER（双向容忍）
# ---------------------------------------------------------------------------

def test_14_switchback_reverse_still_enters():
    eng = LocateEngine(CFG)
    fixes = [Fix(0, 1000 - i * 10, float(i), 6.0, 180.0) for i in range(20)]
    ev = run(eng, fixes, PISTE_A)
    enters = [e for e in ev if e.kind == "ENTER"]
    assert len(enters) == 1
    assert enters[0].piste_id == "pA"
