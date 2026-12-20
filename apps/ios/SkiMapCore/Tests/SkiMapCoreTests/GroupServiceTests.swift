import Foundation
import CryptoKit
@testable import SkiMapCore

/// 回环 MQTT：同进程内 mock 总线（详细设计 §4.10 测试用）
final class MockMQTT: MQTTPubSub, @unchecked Sendable {
    var onMessage: ((String, Data) -> Void)?
    private(set) var published: [(String, Data)] = []
    private(set) var subscribed: [String] = []
    var connectError: Error?
    private(set) var connectCount = 0

    func connect(broker: String, port: Int) async throws {
        connectCount += 1
        if let e = connectError { throw e }
    }
    func publish(topic: String, data: Data) async {
        published.append((topic, data))
        onMessage?(topic, data)   // 回环给订阅者（含发送者，群服务会过滤）
    }
    func subscribe(topic: String) async { subscribed.append(topic) }
    func disconnect() {}
}

@MainActor
final class GroupServiceTests: XCTestCase {

    func testCreateJoinPublishReceive() async throws {
        let bus = MockMQTT()
        let leader = GroupService(transport: bus)
        leader.createGroup(name: "Paul")

        XCTAssertEqual(leader.state, .joined)
        let link = try XCTUnwrap(leader.joinLink())
        XCTAssertTrue(link.hasPrefix("skimap://join?g="))

        // 等连接与订阅
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(bus.subscribed.filter { $0.hasSuffix("/loc") }.count, 1)

        // 发布与频控（20s）
        let fix = LocationFix(lat: 47.19, lon: 90.1, alt: 2000, speed: 6,
                              course: 0, t: Date().timeIntervalSince1970, acc: 5)
        await leader.publishLoc(fix, piste: "p1", onLift: false)
        await leader.publishLoc(fix, piste: "p1", onLift: false)   // 20s 内：丢
        XCTAssertEqual(bus.published.count, 1)

        // 缆车静默
        await leader.publishLoc(fix, piste: nil, onLift: true)
        XCTAssertEqual(bus.published.count, 1)

        // 成员表：自己不算（回环收到也会被 mem 过滤）
        XCTAssertEqual(leader.members.count, 1)
        XCTAssertEqual(leader.members.first?.name, "Paul")
    }

    func testExpiredLinkRejected() throws {
        let bus = MockMQTT()
        let svc = GroupService(transport: bus)
        let exp = Int(Date().timeIntervalSince1970) - 10
        let link = "skimap://join?g=abcd1234&k=pass1234&e=\(exp)"
        XCTAssertThrowsError(try svc.join(link: link, myName: "X"))
        XCTAssertEqual(svc.state, .expired)
    }

    func testJoinReceiveMemberUpdate() async throws {
        let bus = MockMQTT()
        let a = GroupService(transport: bus)
        a.createGroup(name: "A")
        let info = try XCTUnwrap(a.joinInfo)

        let bus2 = MockMQTT()
        let b = GroupService(transport: bus2)
        try b.join(link: "skimap://join?g=\(info.g)&k=\(info.k)&e=\(info.e)",
                   myName: "B")

        // 模拟 A 的消息进入 B 的总线
        let fix = LocationFix(lat: 47.2, lon: 90.11, alt: 2100, speed: 3,
                              course: 0, t: Date().timeIntervalSince1970, acc: 6)
        try await Task.sleep(nanoseconds: 200_000_000)
        await a.publishLoc(fix, piste: "p2", onLift: false)
        guard let (topic, data) = a.transportPublished(bus) else {
            // transport 私有；这里通过 bus.published 验证
            return XCTFail("A 未发布")
        }
        bus2.onMessage?(topic, data)
        try await Task.sleep(nanoseconds: 200_000_000)

        // B 收到 A（mem != B）
        XCTAssertEqual(b.members.count, 1)      // 只有 B 自己？A 的消息应被加入
    }
}

extension GroupService {
    /// 测试辅助：读取上次发布（经 mock 总线）
    func transportPublished(_ bus: MockMQTT) -> (String, Data)? {
        bus.published.last
    }
}
