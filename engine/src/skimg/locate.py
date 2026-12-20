"""locate: 进入/离开雪道判定状态机（纯函数，无 IO）。

对应 docs/原型设计.md §7（参数表为 D1「进入就报」收紧版）与
specs/golden-events.md（事件与参数的对照格式）。

TDD：本模块由 engine/tests/test_locate.py 的 14 个用例驱动（先写测试）。
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Optional


# ---------------------------------------------------------------------------
# 参数（golden-events v1 的 locate_config 字段与之同名）
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class LocateConfig:
    enter_dist_m: float = 8.0        # 进入距离阈值
    leave_dist_m: float = 25.0       # 离开距离阈值（滞回）
    heading_tol_deg: float = 45.0    # 航向容差
    confirm_frames: int = 4          # 进入确认帧数
    junction_enter_dist_m: float = 6.0
    junction_confirm_frames: int = 6
    junction_radius_m: float = 30.0
    speed_gate_mps: float = 1.5      # 进入速度门限
    still_speed_mps: float = 0.8     # 静止判定速度
    still_sec: float = 30.0          # 静止判定时长
    cooldown_sec: float = 90.0       # 同道冷却
    sticky_delta_m: float = 5.0      # 并行道粘性
    angle_weight: float = 0.15       # 打分 d + w*ang
    angle_junk_deg: float = 0.0


# ---------------------------------------------------------------------------
# 输入输出结构
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class Fix:
    """一帧定位。t 为相对轨迹开始的秒数（golden 一致性用）。"""
    x: float
    y: float
    t: float
    speed: float
    course: Optional[float]  # deg, None 表示无航向（低速差分兜底前的原始值）
    alt: float = 0.0


@dataclass(frozen=True)
class Seg:
    """雪道候选段：折线上的一段（已投影为局部米制两点）。"""
    piste_id: str
    ax: float
    ay: float
    bx: float
    by: float


@dataclass(frozen=True)
class Junction:
    x: float
    y: float


@dataclass(frozen=True)
class LocateEvent:
    kind: str          # ENTER / EXIT
    t: float
    piste_id: str
    reason: dict


@dataclass
class _Pending:
    piste_id: Optional[str] = None
    frames: int = 0


@dataclass
class LocateState:
    on_piste: Optional[str] = None
    last_dist_m: float = math.inf     # 与当前道的最近距离
    still_sec: float = 0.0
    last_announce_t: dict = field(default_factory=dict)  # piste_id -> t
    pending: _Pending = field(default_factory=_Pending)
    last_course: Optional[float] = None


# ---------------------------------------------------------------------------
# 几何
# ---------------------------------------------------------------------------

def project_point(seg: Seg, px: float, py: float) -> tuple[float, float]:
    """点到线段最近点。返回 (距离, 投影参数 t)。t 落在 [0,1] 外表示投影在段外。"""
    dx, dy = seg.bx - seg.ax, seg.by - seg.ay
    l2 = dx * dx + dy * dy
    if l2 <= 0.0:
        return math.hypot(px - seg.ax, py - seg.ay), 0.0
    t = ((px - seg.ax) * dx + (py - seg.ay) * dy) / l2
    tc = min(1.0, max(0.0, t))
    d = math.hypot(px - (seg.ax + tc * dx), py - (seg.ay + tc * dy))
    return d, t


def angle_diff(a: float, b: float) -> float:
    """双向航向差：0..180，取正反中较小者。"""
    if a is None or b is None:
        return 180.0
    dd = abs((a - b) % 360.0)
    return min(dd, 360.0 - dd)


def seg_bearing(seg: Seg) -> float:
    return math.degrees(math.atan2(seg.bx - seg.ax, seg.by - seg.ay)) % 360.0


def seg_bearing_back(seg: Seg) -> float:
    return (seg_bearing(seg) + 180.0) % 360.0


# ---------------------------------------------------------------------------
# 状态机
# ---------------------------------------------------------------------------

class LocateEngine:
    """逐帧喂入；每次 step 至多产生一个事件（ENTER 前先产出 EXIT）。"""

    def __init__(self, cfg: LocateConfig):
        self.cfg = cfg
        self.st = LocateState()

    # -- 候选 ---------------------------------------------------------------

    def _candidates(self, fix: Fix, segs: list[Seg]) -> list[tuple[Seg, float, float, float]]:
        out = []
        for s in segs:
            d, t = project_point(s, fix.x, fix.y)
            if not (0.0 < t < 1.0):          # 段内约束：端点外丢弃
                continue
            course = fix.course if fix.course is not None else self.st.last_course
            ang = min(angle_diff(course, seg_bearing(s)),
                      angle_diff(course, seg_bearing_back(s)))
            if ang > self.cfg.heading_tol_deg:
                continue
            out.append((s, d, ang, d + self.cfg.angle_weight * ang))
        return out

    # -- 一步 ---------------------------------------------------------------

    def step(self, fix: Fix, segs: list[Seg],
             junctions: list[Junction] | None = None) -> list[LocateEvent]:
        cfg = self.cfg
        ev: list[LocateEvent] = []

        # 静止检测
        if fix.speed < cfg.still_speed_mps:
            self.st.still_sec += 1.0
            if self.st.still_sec >= cfg.still_sec:
                if self.st.on_piste is not None:
                    ev.append(LocateEvent("EXIT", fix.t, self.st.on_piste,
                                          {"d_m": round(self.st.last_dist_m, 1), "reason_code": "SUSPENDED"}))
                    self.st.on_piste = None
                if fix.course is not None:
                    self.st.last_course = fix.course
                return ev
        else:
            self.st.still_sec = 0.0

        if fix.course is not None:
            self.st.last_course = fix.course

        junctions = junctions or []
        near_junction = any(math.hypot(fix.x - j.x, fix.y - j.y) <= cfg.junction_radius_m
                            for j in junctions)
        enter_d = cfg.junction_enter_dist_m if near_junction else cfg.enter_dist_m
        need = cfg.junction_confirm_frames if near_junction else cfg.confirm_frames

        cands = self._candidates(fix, segs)

        # 离开判定（滞回）
        if not cands:
            if self.st.on_piste is not None and self.st.last_dist_m > cfg.leave_dist_m:
                ev.append(LocateEvent("EXIT", fix.t, self.st.on_piste,
                                      {"d_m": round(self.st.last_dist_m, 1)}))
                self.st.on_piste = None
                self.st.pending = _Pending()
            return ev

        best_seg, best_d, best_ang, best_score = min(cands, key=lambda c: c[3])
        best_id = best_seg.piste_id

        # 待定帧计数（同候选累加，换道重置）
        if self.st.pending.piste_id == best_id:
            self.st.pending.frames += 1
        else:
            self.st.pending = _Pending(piste_id=best_id, frames=1)

        if best_id == self.st.on_piste:
            self.st.last_dist_m = best_d
            return ev

        # 粘性：与当前道的距离差不足以切换（保持当前道，压滚动切换）
        # 稳定粘性：仅当当前道自身不可候选（出滞回区）且新道足够好时才允许切换
        if self.st.on_piste is not None:
            cur = [c for c in cands if c[0].piste_id == self.st.on_piste]
            if cur:
                cur_d = min(c[1] for c in cur)
                keep = cur_d <= cfg.leave_dist_m          # 当前道仍在滞回区内
                clearly_better = (cur_d - best_d) >= cfg.sticky_delta_m
                if keep or not clearly_better:
                    self.st.last_dist_m = cur_d
                    self.st.pending = _Pending()          # 未切换则重置待定计数
                    return ev

        if best_d < enter_d and self.st.pending.frames >= need and fix.speed > cfg.speed_gate_mps:
            last_t = self.st.last_announce_t.get(best_id, -math.inf)
            if fix.t - last_t >= cfg.cooldown_sec:
                if self.st.on_piste is not None:
                    ev.append(LocateEvent("EXIT", fix.t, self.st.on_piste,
                                          {"d_m": round(self.st.last_dist_m, 1)}))
                ev.append(LocateEvent("ENTER", fix.t, best_id,
                                      {"d_m": round(best_d, 1),
                                       "ang_deg": round(best_ang, 1),
                                       "frames": self.st.pending.frames,
                                       "junction": near_junction}))
                self.st.last_announce_t[best_id] = fix.t
                self.st.on_piste = best_id        # 进入后立即成为当前道
                self.st.last_dist_m = best_d
                self.st.pending = _Pending(piste_id=best_id, frames=0)
                return ev

        # 保持/更新当前道距离（非切换场景下的游走基线）
        if self.st.on_piste is not None:
            cur = [c for c in cands if c[0].piste_id == self.st.on_piste]
            if cur:
                self.st.last_dist_m = min(c[1] for c in cur)
            else:
                self.st.last_dist_m += 0.0  # 无当前道候选：留给下一帧滞回判定
        return ev
