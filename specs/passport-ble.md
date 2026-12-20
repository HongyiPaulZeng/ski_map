# Passport BLE 帧协议规范（passport-ble v1）

> 状态：**冻结**（I0）。第一期以本文件实现 Swift 协议层 + MockTransport；第二期固件按本文件实现，双端用同一组二进制测试向量互证（向量文件 specs/vectors/ 由脚本生成）。
> 本文件只定义"帧层"；消息语义（nav_frame 等九种 type）见 message-envelope.md。

## GATT 服务

| 项 | 值 |
|---|---|
| Service UUID | `9f1d0001-7a31-4e6a-b3c5-0d2e8f9a1b4d`（v1 冻结） |
| `SKI_CTRL` | UUID `...0002...`；Write；配对（6 位码）、ping、开关屏 |
| `SKI_RX` | UUID `...0003...`；Notify；手机 → Passport 数据流 |
| `SKI_TX` | UUID `...0004...`；WriteWithoutResponse；Passport → 手机 |
| 连接参数 | 请求 interval 15 ms；MTU 协商至 247 |
| bonding | 持久，重连自动 |

（UUID 全量写入本文件随实现交付，格式如上骨架。）

## 帧格式（应用层，位于 GATT 之上）

```
偏移  长度  字段
0     1    magic = 0xA7
1     1    type（信封 type 的枚举值，见 envelope type 表的稳定编号）
2     2    seq（小端，16-bit 回绕）
4     2    total（分片总数，不分片时 =1）
6     2    idx（0 起）
8     2    len（本片 payload 字节数）
10    N    payload 片段（≤230 B）
10+N  4    CRC32（帧头 + payload，小端，多项式 0xEDB88320）
```

- 分片上限：**240 B**（MTU 247 − ATT 头 3 − 协议头中已含的部分），实现取 ≤230 B payload
- 发送侧任意帧可分片；接收侧按 (type, seq) 重组，乱序按 idx 归位
- 重组缓冲上限 **32 KB**：超限丢弃整帧并计入计数（防内存耗尽，无 PSRAM 约束）
- CRC 校验失败：丢弃该分片；若整帧在 5 s 内未重组完成：丢弃并 resync

## type 稳定编号（供帧头使用）

| 编号 | type |
|---|---|
| 1 | nav_frame |
| 2 | map_patch |
| 3 | skeleton_sync |
| 4 | voice_out |
| 5 | ptt_trigger |
| 6 | resync_req |
| 7 | resync_ack |
| 16 | ctrl_pair |
| 17 | ctrl_ping |
| 18 | ctrl_screen |

（对讲消息 voice/voice_chunk 仅走 MQTT，不经 BLE。）

## 加密

- `ctrl_pair` 成功后，双方以 6 位配对码派生会话密钥（详见 message-envelope.md "加密"节，salt = 设备对 ID）
- **payload 片段整体加密**（每帧独立 AES-GCM；帧头明文，CRC 覆盖加密后的 bytes）
- nonce 采用帧头 type+seq 派生，保证帧间不重复

## 同步与恢复（seq/resync 语义）

1. 手机每 (type) 维护 16-bit 递增 seq；接收端拒绝 seq 回退
2. 检测到 seq 跳跃 → Passport 发 `resync_req{last_seq, skel_ver}`
3. `skeleton_ver` 一致 → 只补 nav_frame/map_patch 增量；不一致 → 手机先推 `skeleton_sync` 全量
4. 手机回 `resync_ack{恢复到 seq}`，Passport 从该 seq 起接受新帧
5. 目标：重连后 **≤2 s** 恢复可用视图

## 测试向量

- `specs/vectors/ble-frames-*.bin` + 同名 `.json`（期望解析结果）
- 生成脚本：engine 侧 Python（M 阶段交付），向量覆盖：单帧不分片 / 跨 3 片分片 / CRC 错误 / 乱序 / seq 回退 / 超限丢弃
- Swift（PassportProtocolTests）与 C（test_ski_frame.c）加载同一向量文件
