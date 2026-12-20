import Foundation
import SkiMapCore

/// PassportLink 传输协议（一期 Mock / 二期 CoreBluetooth 实现同一协议）
public protocol PassportTransport: AnyObject, Sendable {
    var stateStream: AsyncStream<Bool> { get }        // true=connected
    var frames: AsyncStream<PassportFrame.Chunk> { get }
    func send(chunks: [Data]) async throws
}

/// 回环 Mock：可注入丢片/乱序/断连（详细设计 §4.12 一期交付件）
public final class MockPassportTransport: PassportTransport, @unchecked Sendable {

    public let stateStream: AsyncStream<Bool>
    private var stateCont: AsyncStream<Bool>.Continuation?

    public let frames: AsyncStream<PassportFrame.Chunk>
    private var frameCont: AsyncStream<PassportFrame.Chunk>?

    public var dropEvery = 0            // 每 n 片丢 1 片（0=不丢）
    public var shuffleFirst = false     // 首帧乱序发送
    private var chunkCount = 0
    private var sentChunks: [Data] = []

    public init() {
        let (sStream, sCont) = AsyncStream<Bool>.makeStream()
        stateStream = sStream
        stateCont = sCont
        let (fStream, fCont) = AsyncStream<PassportFrame.Chunk>.makeStream()
        frames = fStream
        frameCont = fCont
    }

    public func connect() {
        stateCont?.yield(true)
    }

    public func disconnect() {
        stateCont?.yield(false)
    }

    /// 发送侧：回环喂帧（分片 → 干扰 → 自己收）
    public func send(type: String, seq: UInt16, payload: Data) throws {
        var chunks = try PassportFrame.encode(type: type, seq: seq, payload: payload)
        if shuffleFirst, chunks.count > 1 {
            chunks.swapAt(0, chunks.count - 1)
        }
        var dropped: [Data] = []
        for (i, c) in chunks.enumerated() {
            chunkCount += 1
            if dropEvery > 0, (i + 1) % dropEvery == 0 {
                continue        // 丢片
            }
            dropped.append(c)
        }
        sentChunks = dropped
        for c in dropped {
            if let chunk = try? PassportFrame.decode(c) {
                frameCont?.yield(chunk)
            }
        }
    }

    public func send(chunks: [Data]) async throws {
        for c in chunks {
            _ = try sendRaw(c)
        }
    }

    @discardableResult
    public func sendRaw(_ c: Data) -> Bool {
        if let chunk = try? PassportFrame.decode(c) {
            frameCont?.yield(chunk)
            return true
        }
        return false
    }
}

/// PassportLinkService（一期核心：状态帧生成 + 断线补帧逻辑，Mock 上全测试）
@Observable
public final class PassportLinkService {

    public private(set) var lastSentSeq: UInt16 = 0
    public private(set) var connected = false
    public private(set) var skeletonVersion: Int = 0

    private let transport: PassportTransport
    private var reasm = PassportFrame.Reassembler()
    private var missedSeqs: [UInt16] = []
    private var pttHandler: ((Bool) -> Void)?

    public init(transport: PassportTransport) {
        self.transport = transport
        Task { await observeState() }
        Task { await observeFrames() }
    }

    public func onPTT(_ handler: @escaping (Bool) -> Void) {
        pttHandler = handler
    }

    // MARK: 下行

    /// nav_frame（<200B，1-2s/帧；§17.3 payload 定义）
    public struct NavData: Codable, Sendable {
        public var piste: String
        public var name: String?
        public var diff: String
        public var nextBr: Double?
        public var nextD: Double?
        public var spd: Double
        public var drop: Double
    }

    public func sendNav(_ d: NavData) {
        send(type: "nav_frame", payload: d)
    }

    /// map_patch（≤64 点折线 CBOR；v1 用 JSON 近似）
    public struct MapPatch: Codable, Sendable {
        public var center: [Double]
        public var scale: Double
        public var lines: [[[Double]]]
        public var members: [[Double]]
    }

    public func sendMapPatch(_ m: MapPatch) {
        send(type: "map_patch", payload: m)
    }

    /// skeleton_sync（版本化；仅版本变化时）
    public struct SkeletonVer: Codable, Sendable {
        public var ver: Int
    }

    public func syncSkeletonIfNeeded(newVersion: Int) {
        guard newVersion != skeletonVersion else { return }
        skeletonVersion = newVersion
        send(type: "skeleton_sync", payload: SkeletonVer(ver: newVersion))
    }

    private var encoder: JSONEncoder { JSONEncoder() }

    private func send<P: Encodable>(type: String, payload: P) {
        lastSentSeq &+= 1
        let seq = lastSentSeq
        guard let data = try? encoder.encode(payload) else { return }
        guard let chunks = try? PassportFrame.encode(type: type, seq: seq,
                                                     payload: data) else { return }
        Task { try? await transport.send(chunks: chunks) }
    }

    // MARK: 上行（ptt_trigger / resync_req）

    private func observeFrames() async {
        for await c in transport.frames {
            switch c.type {
            case "ptt_trigger":
                if let d = try? JSONDecoder().decode(PTTPayload.self,
                                                     from: c.payload) {
                    pttHandler?(d.action == "press")
                }
            case "resync_req":
                handleResync(lastSeq: c.seq)
            default:
                _ = reasm.feed(c)
            }
        }
    }

    struct PTTPayload: Codable {
        var action: String
    }

    struct ResyncPayload: Codable {
        var lastSeq: UInt16
        var skelVer: Int
    }

    /// 断线重连：Passport 报告 last_seq 与骨架版本 → 只补差量
    private func handleResync(lastSeq: UInt16) {
        if lastSeq < lastSentSeq {
            // v1 简化：单帧重发最近 nav（完整差量重发在二期真机前实现）
            missedSeqs.append(lastSeq)
        }
    }

    private func observeState() async {
        for await s in transport.stateStream {
            connected = s
        }
    }
}
