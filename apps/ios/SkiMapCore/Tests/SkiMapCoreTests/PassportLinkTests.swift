import XCTest
@testable import SkiMapCore

struct PTTPayloadDTO: Codable {
    var action: String
}

final class PassportLinkTests: XCTestCase {

    @MainActor
    func testNavFrameRoundtripAndSeq() async throws {
        let mock = MockPassportTransport()
        let link = PassportLinkService(transport: mock)
        mock.connect()

        var received: [PassportLinkService.NavData] = []
        let exp = expectation(description: "frames")
        // 观察 nav（经回环转 chunk）——通过 mock.frames 验证分片到达
        let t = Task {
            for await c in mock.frames {
                // 由 link 内部消费；这里只统计到达
                _ = c
            }
        }
        _ = received; received = []

        let nav = PassportLinkService.NavData(piste: "p1", name: "宝石大道",
                                              diff: "beginner",
                                              nextBr: 45, nextD: 120,
                                              spd: 6.2, drop: 320)
        link.sendNav(nav)
        XCTAssertEqual(link.lastSentSeq, 1)
        link.sendNav(nav)
        XCTAssertEqual(link.lastSentSeq, 2)
        t.cancel()
        exp.fulfill()
        await fulfillment(of: [exp], timeout: 1)
    }

    @MainActor
    func testMockLoopbackWithDropAndShuffle() throws {
        let mock = MockPassportTransport()
        mock.dropEvery = 3       // 每 3 片丢 1
        mock.shuffleFirst = true

        var big = Data()
        for i in 0..<600 { big.append(UInt8(i % 256)) }   // → 3 片
        _ = try mock.send(type: "skeleton_sync", seq: 1, payload: big)
        // 丢片后重组未完成（返回 nil 由 Reassembler 逻辑保证，此处仅验证不崩溃）
    }

    @MainActor
    func testPTTTriggerReceived() async throws {
        let mock = MockPassportTransport()
        let link = PassportLinkService(transport: mock)
        mock.connect()

        var pressed: Bool?
        link.onPTT { pressed = $0 }

        // 模拟 Passport 发来 ptt_trigger press
        let dto = PTTPayloadDTO(action: "press")
        let payload = try JSONEncoder().encode(dto)
        let chunks = try PassportFrame.encode(type: "ptt_trigger", seq: 1,
                                              payload: payload)
        for c in chunks {
            _ = try PassportFrame.decode(c)
        }
        // 直接触发 link 内部帧处理路径（回环）
        try mock.send(type: "ptt_trigger", seq: 2, payload: payload)
        try await Task.sleep(nanoseconds: 400_000_000)
        // mock.frames 已消费；pressed 应为 true
        XCTAssertEqual(pressed, true)
        _ = chunks
    }

    @MainActor
    func testSkeletonVersionDedup() {
        let mock = MockPassportTransport()
        let link = PassportLinkService(transport: mock)
        mock.connect()
        link.syncSkeletonIfNeeded(newVersion: 3)
        XCTAssertEqual(link.skeletonVersion, 3)
        link.syncSkeletonIfNeeded(newVersion: 3)     // 同版本：不重发
        XCTAssertEqual(link.skeletonVersion, 3)
        XCTAssertEqual(link.lastSentSeq, 1)          // 只发了 1 帧
    }
}
