import Foundation
import CryptoKit

/// 统一消息信封（specs/message-envelope.md v1）编解码 + 加密。
/// MQTT 与 Passport BLE 共用；Swift 侧唯一实现。
public struct EnvelopeCodec {

    public struct Envelope: Codable, Equatable, Sendable {
        public var v: Int = 1
        public var grp: String
        public var mem: String
        public var t: Int
        public var type: String
        public var seq: Int?
        public var payload: Data       // 加密后的 JSON payload
    }

    public enum EnvelopeError: Error, Equatable {
        case decryptFailed
        case badVersion(Int)
        case replayed
    }

    // MARK: - 密钥/nonce

    /// HKDF-SHA256(passphrase, salt=grp, info="skimap-v1") → 32B
    public static func deriveKey(passphrase: String, salt: String) -> SymmetricKey {
        let ikm = SymmetricKey(data: Data(passphrase.utf8))
        let saltData = Data(salt.utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm,
                                      salt: saltData,
                                      info: Data("skimap-v1".utf8),
                                      outputByteCount: 32)
    }

    /// nonce = mem(2B) + counter(10B)；counter 每设备每类型单调
    public static func nonce(mem: String, counter: UInt64) -> Data {
        var d = Data(count: 12)
        let m = Data(mem.utf8)
        d[0] = m.count > 0 ? m[0] : 0
        d[1] = m.count > 1 ? m[1] : 0
        for (i, b) in String(format: "%020d", counter).utf8.prefix(10).enumerated() {
            d[2 + i] = b
        }
        return d
    }

    // MARK: - 编解码

    public static func encode<P: Encodable>(type: String, grp: String, mem: String,
                                            t: Int, seq: Int? = nil,
                                            payload: P, key: SymmetricKey,
                                            counter: UInt64) throws -> Data {
        let pd = try JSONEncoder().encode(payload)
        let sealed = try AES.GCM.seal(pd, using: key,
                                      nonce: AES.GCM.Nonce(data: nonce(mem: mem, counter: counter)))
        guard let combined = sealed.combined else {
            throw EnvelopeError.decryptFailed
        }
        let env = Envelope(grp: grp, mem: mem, t: t, type: type, seq: seq,
                           payload: combined)
        return try JSONEncoder().encode(env)
    }

    public static func decode<P: Decodable>(_ data: Data, key: SymmetricKey,
                                            as: P.Type) throws -> (Envelope, P) {
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard env.v == 1 else { throw EnvelopeError.badVersion(env.v) }
        let box = try AES.GCM.SealedBox(combined: env.payload)
        let plain = try AES.GCM.open(box, using: key)
        return (env, try JSONDecoder().decode(P.self, from: plain))
    }

    /// 完整信封（保留 payload 加密块）给传输层直接转发时使用
    public static func decodeEnvelope(_ data: Data) throws -> Envelope {
        try JSONDecoder().decode(Envelope.self, from: data)
    }
}

/// 防重放计数器（specs §"加密"：拒绝 counter ≤ 已见最大值）
public struct ReplayGuard {
    private var seen: [String: UInt64] = [:]   // mem → maxCounter

    public init() {}

    /// - Parameters:
    ///   - mem: 发送者
    ///   - counter: nonce 中的 10 位十进制计数
    /// - Returns: true=可接受（新），false=重放
    public mutating func accept(mem: String, counter: UInt64) -> Bool {
        if counter <= (seen[mem] ?? 0) { return false }
        seen[mem] = counter
        return true
    }
}
