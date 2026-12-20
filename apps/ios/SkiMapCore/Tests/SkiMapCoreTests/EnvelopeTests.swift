import XCTest
@testable import SkiMapCore

final class EnvelopeTests: XCTestCase {

    struct Loc: Codable, Equatable {
        var lat: Double
        var lon: Double
        var spd: Double
    }

    func testRoundtrip() throws {
        let key = EnvelopeCodec.deriveKey(passphrase: "口令123", salt: "g_7f3a")
        let loc = Loc(lat: 47.19, lon: 90.1, spd: 6.2)
        let data = try EnvelopeCodec.encode(type: "loc", grp: "g_7f3a", mem: "u1",
                                            t: 1734700000, seq: 42,
                                            payload: loc, key: key, counter: 7)
        let (env, out) = try EnvelopeCodec.decode(data, key: key, as: Loc.self)
        XCTAssertEqual(env.type, "loc")
        XCTAssertEqual(env.seq, 42)
        XCTAssertEqual(out, loc)
    }

    func testWrongKeyFails() throws {
        let k1 = EnvelopeCodec.deriveKey(passphrase: "a", salt: "g")
        let k2 = EnvelopeCodec.deriveKey(passphrase: "b", salt: "g")
        let data = try EnvelopeCodec.encode(type: "loc", grp: "g", mem: "u1",
                                            t: 1, payload: Loc(lat: 1, lon: 2, spd: 3),
                                            key: k1, counter: 1)
        XCTAssertThrowsError(try EnvelopeCodec.decode(data, key: k2, as: Loc.self))
    }

    func testReplayGuardMonotonic() {
        var g = ReplayGuard()
        XCTAssertTrue(g.accept(mem: "u1", counter: 5))
        XCTAssertFalse(g.accept(mem: "u1", counter: 5))   // 重放
        XCTAssertFalse(g.accept(mem: "u1", counter: 4))   // 回退
        XCTAssertTrue(g.accept(mem: "u1", counter: 6))
        XCTAssertTrue(g.accept(mem: "u2", counter: 1))    // 不同 mem 独立
    }

    func testKeyDeterministic() {
        let a = EnvelopeCodec.deriveKey(passphrase: "p", salt: "g")
        let b = EnvelopeCodec.deriveKey(passphrase: "p", salt: "g")
        XCTAssertEqual(a.withUnsafeBytes { Data($0) },
                       b.withUnsafeBytes { Data($0) })
    }

    func testNonceFormat() {
        let n = EnvelopeCodec.nonce(mem: "AB", counter: 3)
        XCTAssertEqual(n.count, 12)
        XCTAssertEqual(n[0], 65)  // 'A'
        XCTAssertEqual(n[1], 66)  // 'B'
    }
}
