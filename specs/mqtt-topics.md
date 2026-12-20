# MQTT Topic 与 Broker 规范

> 状态：**冻结**（I0）。改动需先改本文件，再改实现。

## Broker

| 字段 | 默认值 | 说明 |
|---|---|---|
| host | `broker.emqx.io` | 国内可达，默认 |
| port | `8883` | TLS |
| 备用 | `broker.hivemq.com:8883` | 配置项热切 |
| keepalive | 30 s | |
| clientId | `skimap-<mem>-<rand>` | 每次连接随机后缀 |
| clean session | true | 无持久订阅需求 |
| QoS | 全部 0 | 语音/位置均容忍丢失，追求低延迟 |

Broker 地址为 App 配置项（详细设计 §4.10），不改代码。

## Topics

| Topic | 方向 | 载荷 | Retain |
|---|---|---|---|
| `skimap/<grp>/loc` | 双向 | envelope(type=loc) | false |
| `skimap/<grp>/voice` | 双向 | envelope(type=voice / voice_chunk) | false |
| `skimap/<grp>/evt` | 双向 | 预留（上/下线广播） | false |

## 群生命周期

- `grp`：服务端不涉及；App 本地生成 8 hex 随机
- 口令：入群时共享，用于派生密钥（见 message-envelope.md）
- 入群二维码内容：`skimap://join?g=<grp>&k=<pass>&e=<expiry>`
- 过期：创建时刻 + 24 h；过期后再入群校验失败即拒绝
- 退出：本地清密钥与缓存；不发网络消息（QoS0 无需告别）

## 频控

| 状态 | loc 发送间隔 |
|---|---|
| 移动（spd ≥ 1.5 m/s） | 20 s |
| 静止 | 3 min |
| 缆车（判定 ON_LIFT） | 静默 |

## 断线重连

指数退避：1, 2, 5, 10, 30, 60 s 封顶；重连成功后重新订阅全部 topic。
