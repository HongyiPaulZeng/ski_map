import Foundation

/// Passport 帧协议层（specs/passport-ble.md v1）——与传输无关（一期 Mock 用，二期接 CoreBluetooth）

public enum PassportFrame {

    public enum Error: Swift.Error, Equatable {
        case badMagic
        case badCRC
        case tooLarge
        case badLength
    }

    public static let magic: UInt8 = 0xA7
    public static let maxPayload = 230          // 分片 payload 上限
    public static let reassemblyLimit = 32 * 1024

    /// type 稳定编号（specs 表）
    public static let typeNumber: [String: UInt8] = [
        "nav_frame": 1, "map_patch": 2, "skeleton_sync": 3, "voice_out": 4,
        "ptt_trigger": 5, "resync_req": 6, "resync_ack": 7,
        "ctrl_pair": 16, "ctrl_ping": 17, "ctrl_screen": 18,
    ]
    public static let typeName: [UInt8: String] = Dictionary(
        uniqueKeysWithValues: typeNumber.map { ($0.value, $0.key) })

    // MARK: - 编码（任意大小 payload 自动分片）

    public static func encode(type: String, seq: UInt16,
                              payload: Data) throws -> [Data] {
        guard let tn = typeNumber[type] else { throw Error.badLength }
        var chunks: [Data] = []
        let total = payload.isEmpty ? 1 : UInt16((payload.count + maxPayload - 1) / maxPayload)
        let slice = payload.isEmpty ? [Data()] :
            stride(from: 0, to: payload.count, by: maxPayload).map {
                payload.subdata(in: $0..<min($0 + maxPayload, payload.count))
            }
        for (idx, chunk) in slice.enumerated() {
            var d = Data()
            d.append(magic)
            d.append(tn)
            appendU16(&d, seq)
            appendU16(&d, total)
            appendU16(&d, UInt16(idx))
            appendU16(&d, UInt16(chunk.count))
            d.append(chunk)
            let crc = crc32(d)
            appendU32(&d, crc)
            chunks.append(d)
        }
        return chunks
    }

    // MARK: - 单片解码（不重组）

    public struct Chunk: Equatable {
        public var type: String
        public var seq: UInt16
        public var total: UInt16
        public var idx: UInt16
        public var payload: Data
    }

    public static func decode(_ data: Data) throws -> Chunk {
        guard data.count >= 11 else { throw Error.badLength }
        guard data[0] == magic else { throw Error.badMagic }
        let crcOff = data.count - 4
        let expected = crc32(data[0..<crcOff])
        let got = readU32(data, crcOff)
        guard expected == got else { throw Error.badCRC }
        let len = Int(readU16(data, 8))
        guard crcOff == 10 + len else { throw Error.badLength }
        guard let tn = typeName[readU8(data, 1)] else { throw Error.badLength }
        return Chunk(type: tn,
                     seq: readU16(data, 2),
                     total: readU16(data, 4),
                     idx: readU16(data, 6),
                     payload: data[10..<crcOff])
    }

    // MARK: - 重组器（接收侧）

    public final class Reassembler {
        private var buffers: [UInt16: [Int: Data]] = [:]   // seq → idx→chunk
        private var sizes: [UInt16: Int] = [:]
        private var received: Set<UInt16> = []
        private var lastSeq: [String: UInt16] = [:]        // type → max seq

        /// 喂入一个分片；集齐返回完整 payload（并做 seq 回退/重复丢弃）
        public func feed(_ c: Chunk) -> (type: String, seq: UInt16, payload: Data)? {
            if let last = lastSeq[c.type] {
                if c.seq < last { return nil }                       // 回退：丢
                if c.seq == last && completedSeqs[c.type]?.contains(c.seq) == true {
                    return nil                                        // 已完成重发：丢
                }
            }
            var buf = buffers[c.seq] ?? [:]
            if buf[c.idx] != nil { return nil }                      // 重复分片：丢
            buf[c.idx] = c.payload
            buffers[c.seq] = buf
            lastSeq[c.type] = max(lastSeq[c.type] ?? 0, c.seq)
            if buf.count == Int(c.total) {
                var out = Data()
                for i in 0..<Int(c.total) {
                    guard let part = buf[i] else { return nil }
                    out.append(part)
                }
                buffers[c.seq] = nil
                completedSeqs[c.type, default: []].insert(c.seq)
                guard out.count <= PassportFrame.reassemblyLimit else { return nil }
                return (c.type, c.seq, out)
            }
            return nil
        }

        private var completedSeqs: [String: Set<UInt16>] = [:]
            var buf = buffers[c.seq] ?? [:]
            if buf.isEmpty { sizes[c.seq] = 0 }
            guard buf[c.idx Int()] == nil else { return nil }   // placeholder
            buf[Int(c.idx)] = c.payload
            buffers[c.seq] = buf
            sizes[c.seq] = (sizes[c.seq] ?? 0) + c.payload.count
            received.insert(c.seq)
            lastSeq[c.type] = max(lastSeq[c.type] ?? 0, c.seq)
            if buf.count == Int(c.total) {
                var out = Data()
                for i in 0..<Int(c.total) {
                    guard let part = buf[i] else { return nil }
                    out.append(part)
                }
                buffers[c.seq] = nil
                sizes[c.seq] = nil
                guard out.count <= reassemblyLimit else { return nil }
                received.remove(c.seq)
                return (c.type, c.seq, out)
            }
            return nil
        }
    }

    // MARK: - 字节序工具

    static func appendU16(_ d: inout Data, _ v: UInt16) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8))
    }
    static func appendU32(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
    }
    static func readU8(_ d: Data, _ o: Int) -> UInt8 { d[o] }
    static func readU16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
    }
    static func readU32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8)
            | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    /// CRC32（多项式 0xEDB88320，与 specs/passport-ble.md 一致；两端互证）
    public static func crc32(_ data: Data) -> UInt32 {
        crc32(Array(data))
    }

    private static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    public static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes {
            crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
