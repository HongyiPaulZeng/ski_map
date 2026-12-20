# Golden 事件测试格式（golden-events v1）

> 状态：**冻结**（I0）。引擎（Python）产出、App（Swift）对照消费；两端口径的唯一事实源。

## 用途

判定引擎（locate）的行为基准：同一条 fixture 轨迹喂给 Python 实现与 Swift 实现，
**事件序列必须逐字段一致**。任何不一致 = 行为漂移 = 修复或显式变更基准。

## 文件布局

```
engine/tests/fixtures/
  <case_name>.gpx                     # 输入轨迹（或 .json 轨迹，语义同）
  <case_name>.package.json            # 使用的雪场包 fixture（小型合成）
  <case_name>.golden.json             # 引擎产出的事件基准
  <case_name>.truth.json              # （仅评估用）人工标注的真值，golden 不依赖
```

14 个用例对应原型设计 §13.1（直入、平行道、垂直横穿、并行摆动、路口切换、静止、缆车、抖动、端点外平地、冷却、低速、短连接道、倒滑……）。

## golden.json 格式

```json
{
  "schema_version": 1,
  "case": "parallel_pass_20m",
  "locate_config": {
    "enter_dist_m": 8.0,
    "leave_dist_m": 25.0,
    "heading_tol_deg": 45.0,
    "confirm_frames": 4,
    "junction_enter_dist_m": 6.0,
    "junction_confirm_frames": 6,
    "junction_radius_m": 30.0,
    "speed_gate_mps": 1.5,
    "still_speed_mps": 0.8,
    "still_sec": 30,
    "cooldown_sec": 90,
    "sticky_delta_m": 5.0,
    "angle_weight": 0.15
  },
  "events": [
    {
      "kind": "ENTER",
      "t": 12.0,
      "piste_id": "p1",
      "reason": { "d_m": 6.2, "ang_deg": 12.0, "frames": 4, "junction": false }
    },
    {
      "kind": "EXIT",
      "t": 47.5,
      "piste_id": "p1",
      "reason": { "d_m": 27.1 }
    }
  ]
}
```

## 一致性断言（Swift 侧 LocateGoldenTests / Python 侧 test_locate）

对每个事件，以下字段必须相等：

| 字段 | 精度 |
|---|---|
| kind | 精确 |
| piste_id | 精确 |
| t | ±0.25 s（帧对齐容差；时间戳一致时必须相等） |
| reason.d_m / ang_deg | ±0.05（同一浮点输入时必须 bit 相等；不同实现路径的容差） |
| reason.frames / junction | 精确 |

事件数量与顺序必须一致。**参数表必须完整写入 golden**（防止"默认值不同"造成的假绿）。

## 再生机制

- Python 引擎是**基准生产者**：`python -m skimg.cli golden --case <name> --regen` 重新生成
- 只有两种情况允许改 golden：① 引擎参数/算法**有意**变更（commit 说明）；② bug 修复（附 issue）
- Swift 测试只读 golden，不写
