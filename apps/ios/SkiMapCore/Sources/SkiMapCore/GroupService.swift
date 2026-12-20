import Foundation

/// MQTT 传输协议（GroupService 依赖）：真机 CocoaMQTT / 测试 Mock 实现此协议
public protocol MQTTPubSub: AnyObject, Sendable {
    var onMessage: ((String, Data) -> Void)? { get set }
    func connect(broker: String, port: Int) async throws
    func publish(topic: String, data: Data) async
    func subscribe(topic: String) async
    func disconnect()
}

/// 组队服务（详细设计 §4.10；specs/mqtt-topics.md）
/// 状态机：无群 → 在群(在线) → 断线重连 → 过期/退出
@Observable
public final class GroupService {

    public struct Member: Identifiable, Sendable {
        public var id: String { mem }
        public var mem: String
        public var name: String
        public var lastUpdate: Date?
        public var piste: String?
        public var lat: Double?
        public var lon: Double?

        public init(mem: String, name: String) {
            self.mem = mem
            self.name = name
        }

        /// specs：>2min 未更新 显示“最后位置 HH:MM”（UI 卫生级，非离线功能）
        public var stale: Bool {
            guard let t = lastUpdate else { return true }
            return Date().timeIntervalSince(t) > 120
        }
    }

    public enum State: Equatable {
        case none               // 未入群
        case joined             // 已入群在线
        case reconnecting       // 指数退避重连中
        case expired
    }

    // MARK: 状态
    public private(set) var state: State = .none
    public private(set) var groupID: String?
    public private(set) var members: [Member] = []
    public private(set) var iAmLeader = false
    public private(set) var myMem: String = ""

    private var key: SymmetricKey?
    private var counter: UInt64 = 0
    private var replay = ReplayGuard()
    private var lastSend = Date.distantPast
    private let transport: MQTTPubSub
    private let brokerHost: String
    private let brokerPort: Int

    public struct LocPayload: Codable, Sendable {
        public var lat: Double
        public var lon: Double
        public var alt: Double
        public var acc: Double
        public var piste: String?
        public var spd: Double
    }

    public init(transport: MQTTPubSub,
                broker: String = "broker.emqx.io", port: Int = 8883) {
        self.transport = transport
        self.brokerHost = broker
        self.brokerPort = port
        transport.onMessage = { [weak self] topic, data in
            Task { @MainActor in self?.handle(topic: topic, data: data) }
        }
    }

    // MARK: - 建群 / 入群

    public struct JoinInfo: Codable, Sendable {
        public var g: String     // 群 id
        public var k: String     // 口令
        public var e: Int        // 过期 unix 秒
    }

    /// 建群（群主）
    public func createGroup(name: String) {
        let g = Self.randomHex(8)
        let pass = Self.randomHex(6)
        let exp = Int(Date().addingTimeInterval(24 * 3600).timeIntervalSince1970)
        myMem = "m" + Self.randomHex(2)
        iAmLeader = true
        startJoined(grp: g, passphrase: pass, expiry: exp)
        members = [Member(mem: myMem, name: name)]
    }

    /// 入群二维码链接（skimap://join?g=..&k=..&e=..）
    public func joinLink() -> String? {
        guard let info = joinInfo else { return nil }
        return "skimap://join?g=\(info.g)&k=\(info.k)&e=\(info.e)"
    }

    public var joinInfo: JoinInfo? {
        didSet { if let i = joinInfo { applyJoin(i, name: myNameFallback) } }
    }
    private var myNameFallback = "我"
    private var storedPass = ""

    /// 扫码入群
    public func join(link: String, myName: String) throws {
        guard let url = URL(string: link),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.scheme == "skimap",
              let g = comps.queryItems?.first(where: { $0.name == "g" })?.value,
              let k = comps.queryItems?.first(where: { $0.name == "k" })?.value,
              let eStr = comps.queryItems?.first(where: { $0.name == "e" })?.value,
              let e = Int(eStr) else {
            throw NSError(domain: "skimap.join", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "群链接无效"])
        }
        guard Date().timeIntervalSince1970 < Double(e) else {
            state = .expired
            throw NSError(domain: "skimap.join", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "群已过期"])
        }
        myNameFallback = myName
        myMem = "m" + Self.randomHex(2)
        iAmLeader = false
        startJoined(grp: g, passphrase: k, expiry: e)
        members = [Member(mem: myMem, name: myName)]
    }

    private func startJoined(grp: String, passphrase: String, expiry: Int) {
        groupID = grp
        storedPass = passphrase
        key = EnvelopeCodec.deriveKey(passphrase: passphrase, salt: grp)
        state = .joined
        Task { await connectLoop() }
    }

    // MARK: - 退群

    public func leave() {
        transport.disconnect()
        groupID = nil
        key = nil
        members = []
        state = .none
    }

    // MARK: - 位置发布（频控：移动 20s / 静止 3min；缆车静默由调用方跳过）

    public func publishLoc(_ fix: LocationFix, piste: String?, onLift: Bool) async {
        guard state == .joined, !onLift, let grp = groupID, let key else { return }
        let now = Date()
        let still = fix.speed < 0.8
        let interval: TimeInterval = still ? 180 : 20
        guard now.timeIntervalSince(lastSend) >= interval else { return }
        lastSend = now
        counter += 1
        let payload = LocPayload(lat: fix.lat, lon: fix.lon, alt: fix.alt,
                                 acc: fix.acc, piste: piste, spd: fix.speed)
        guard let data = try? EnvelopeCodec.encode(type: "loc", grp: grp,
                                                   mem: myMem,
                                                   t: Int(now.timeIntervalSince1970),
                                                   payload: payload, key: key,
                                                   counter: counter) else { return }
        await transport.publish(topic: "skimap/\(grp)/loc", data: data)
    }

    // MARK: - 接收

    @MainActor
    private func handle(topic: String, data: Data) {
        guard topic.hasSuffix("/loc"), let key else { return }
        guard let (env, loc) = try? EnvelopeCodec.decode(data, key: key,
                                                         as: LocPayload.self),
              env.mem != myMem else { return }
        if var m = members.first(where: { $0.mem == env.mem }) {
            m.lastUpdate = Date()
            m.lat = loc.lat
            m.lon = loc.lon
            m.piste = loc.piste
            if let i = members.firstIndex(where: { $0.mem == env.mem }) {
                members[i] = m
            }
        } else {
            // 未见过的成员：仅记录 mem（名字由入群协议补充；v1 从 payload piste 显示）
            var m = Member(mem: env.mem, name: env.mem)
            m.lastUpdate = Date()
            m.lat = loc.lat
            m.lon = loc.lon
            m.piste = loc.piste
            members.append(m)
        }
    }

    // MARK: - 连接（退避 1,2,5,10,30,60 封顶）

    private func connectLoop() async {
        var delays: [UInt64] = [1, 2, 5, 10, 30, 60]
        var attempt = 0
        while state == .joined || state == .reconnecting {
            do {
                state = .joined
                try await transport.connect(broker: brokerHost, port: brokerPort)
                if let grp = groupID {
                    await transport.subscribe(topic: "skimap/\(grp)/loc")
                }
                return
            } catch {
                state = .reconnecting
                let d = delays[min(attempt, delays.count - 1)]
                attempt += 1
                try? await Task.sleep(nanoseconds: d * 1_000_000_000)
            }
        }
    }

    static func randomHex(_ n: Int) -> String {
        let chars = Array("0123456789abcdef")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}
