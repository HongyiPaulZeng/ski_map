import XCTest
@testable import SkiMapCore

final class PassportFrameTests: XCTestCase {

    func testSingleFrameRoundtrip() throws {
        let chunks = try PassportFrame.encode(type: "nav_frame", seq: 100,
                                              payload: Data([1, 2, 3, 4, 5]))
        XCTAssertEqual(chunks.count, 1)
        let c = try PassportFrame.decode(chunks[0])
        XCTAssertEqual(c.type, "nav_frame")
        XCTAssertEqual(c.seq, 100)
        XCTAssertEqual(c.total, 1)
        XCTAssertEqual(c.payload, Data([1, 2, 3, 4, 5]))
    }

    func testEmptyPayloadSingleChunk() throws {
        let chunks = try PassportFrame.encode(type: "ctrl_ping", seq: 1,
                                              payload: Data())
        XCTAssertEqual(chunks.count, 1)
        let c = try PassportFrame.decode(chunks[0])
        XCTAssertEqual(c.payload, Data())
    }

    func testMultiChunkReassembly() throws {
        // 700B → 4 片（230+230+230+10）
        var big = Data()
        for i in 0..<700 { big.append(UInt8(i % 251)) }
        let chunks = try PassportFrame.encode(type: "skeleton_sync", seq: 9,
                                              payload: big)
        XCTAssertEqual(chunks.count, 4)
        let r = PassportFrame.Reassembler()
        // 乱序喂入：3,0,2
        XCTAssertNil(r.feed(try PassportFrame.decode(chunks[3])))
        XCTAssertNil(r.feed(try PassportFrame.decode(chunks[0])))
        XCTAssertNil(r.feed(try PassportFrame.decode(chunks[2])))
        // 最后一片
        let done = r.feed(try PassportFrame.decode(chunks[1]))
        XCTAssertNotNil(done)
        XCTAssertEqual(done?.payload, big)
        XCTAssertEqual(done?.type, "skeleton_sync")
    }

    func testCRCTamperRejected() throws {
        var chunks = try PassportFrame.encode(type: "nav_frame", seq: 1,
                                              payload: Data([9, 9, 9]))
        var d = chunks[0]
        d[11] ^= 0xFF    // 篡改 payload 一个字节
        XCTAssertThrowsError(try PassportFrame.decode(d)) { e in
            XCTAssertEqual(e as? PassportFrame.Error, .badCRC)
        }
        _ = chunks
    }

    func testBadMagicRejected() throws {
        let chunks = try PassportFrame.encode(type: "ctrl_ping", seq: 1,
                                              payload: Data([1]))
        var d = chunks[0]
        d[0] = 0x00
        XCTAssertThrowsError(try PassportFrame.decode(d))
    }

    func testSeqReplayDropped() throws {
        let r = PassportFrame.Reassembler()
        let chunks = try PassportFrame.encode(type: "ptt_trigger", seq: 5,
                                              payload: Data([1]))
        XCTAssertNotNil(r.feed(try PassportFrame.decode(chunks[0])))
        // 同 seq 完成帧重发：丢弃
        XCTAssertNil(r.feed(try PassportFrame.decode(chunks[0])))
        // 回退 seq：丢弃
        let older = try PassportFrame.encode(type: "ptt_trigger", seq: 4,
                                             payload: Data([1]))
        XCTAssertNil(r.feed(try PassportFrame.decode(older[0])))
    }

    func testCRC32KnownVector() {
        // CRC-32/IEEE 802.3 "123456789" = 0xCBF43926（标准校验向量，跨端互证基准）
        XCTAssertEqual(PassportFrame.crc32(Data("123456789".utf8)), 0xCBF43926)
    }
}
