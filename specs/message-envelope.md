# 消息信封规范（envelope v1）

> 状态：**冻结**（I0）。改动需先改本文件并升版本号，再改三端实现。
> 适用：MQTT（组队/对讲）与 Passport BLE 上层消息，二者共用。

## 结构

```json
{
  "v": 1,
  "grp": "g_7f3a",
  "mem": "u2",
  "t": 1734700000,
  "type": "loc",
  "seq": 1041,
  "payload": { }
}
```

| 字段 | 类型 | 说明 |
|---|---|---|
| v | int | 信封版本，本规范固定 1 |
| grp | string | 群 ID（MQTT）；BLE 链路填设备对 ID |
| mem | string | 发送者成员 ID；BLE 下为 `phone` / `passport` |
| t | int | Unix 秒（发送时刻） |
| type | string | 消息类型，见下表 |
| seq | int | 每 (grp, mem, type) 维度**单调递增**；MQTT 可选，BLE 必填 |
| payload | object | **加密载荷**（见"加密"节），各 type 自定义 |

## type 一览

| type | 载荷字段 | 通道 | 说明 |
|---|---|---|---|
| loc | lat, lon, alt, acc, piste, spd | MQTT | 位置 |
| voice | dur_ms, mime, body_b64 | MQTT | 语音留言（≤60s，AAC 16kbps 单声道） |
| voice_chunk | idx, total, body_b64 | MQTT | B 级 PTT 分片（100ms/片） |
| nav_frame | piste, name, diff, next_br, next_d, spd, drop | BLE | 导航状态帧（1–2s/帧） |
| map_patch | center, scale, lines[], members[] | BLE | 微型地图补丁（≤64 点折线，CBOR） |
| skeleton_sync | ver, lines[] | BLE | 全雪场粗骨架（≤16KB，版本化） |
| voice_out | 同 voice | BLE | 对讲音频转发 Passport 外放 |
| ptt_trigger | action: press/release | BLE→ | Passport 按键 |
| resync_req | last_seq, skel_ver | BLE→ | Passport 重连请求差量 |

## 加密

- 密钥派生：`HKDF-SHA256(ikm=passphrase, salt=grp, info="skimap-v1")` → 256-bit
- 加密：AES-256-GCM，仅 **payload** 字段整体加密；`grp/type/seq/t` 明文（路由与去重需要）
- nonce：12 字节 = `mem(2B) + counter(10B)`；counter 每设备每类型单调、重连不重置
- 防重放：接收端拒绝 nonce counter ≤ 已见最大值；首次见到的 mem 记录基线
- BLE 通道：passphrase = 6 位配对码，salt = 设备对 ID，派生方式同上

## 错误处理

- 无法解密 → 静默丢弃并计数（可能是密钥不一致或非本群消息）
- seq 回退 → 丢弃；seq 跳跃（BLE）→ 发 resync_req
