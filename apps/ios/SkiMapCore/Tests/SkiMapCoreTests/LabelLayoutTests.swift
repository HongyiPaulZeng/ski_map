import XCTest
@testable import SkiMapCore

final class LabelLayoutTests: XCTestCase {

    func testCJKTextEstimatedWiderThanASCII() {
        let cjk = LabelLayout.estimateSize(text: "大狼王", fontSize: 12)
        let ascii = LabelLayout.estimateSize(text: "wolf", fontSize: 12)
        XCTAssertGreaterThan(cjk.width, ascii.width)
    }

    func testEstimateHeightGrowsWithFontSize() {
        let small = LabelLayout.estimateSize(text: "雪道", fontSize: 10)
        let big = LabelLayout.estimateSize(text: "雪道", fontSize: 20)
        XCTAssertGreaterThan(big.height, small.height)
    }

    func testOverlappingLabelsAreSkipped() {
        let size = CGSize(width: 60, height: 16)
        let a = LabelCandidate(text: "甲", point: CGPoint(x: 100, y: 100),
                               size: size, priority: 0)
        let b = LabelCandidate(text: "乙", point: CGPoint(x: 104, y: 102),
                               size: size, priority: 1)
        let placed = LabelLayout.place([b, a], bounds: CGRect(x: 0, y: 0,
                                                              width: 400, height: 400))
        XCTAssertEqual(placed.count, 1)
        XCTAssertEqual(placed.first?.text, "甲")   // 优先级高的留下
    }

    func testLabelsOutsideBoundsAreSkipped() {
        let size = CGSize(width: 40, height: 16)
        let c = LabelCandidate(text: "外", point: CGPoint(x: 5, y: 5),
                               size: size, priority: 0)
        let placed = LabelLayout.place([c], bounds: CGRect(x: 0, y: 0,
                                                           width: 400, height: 400))
        XCTAssertTrue(placed.isEmpty)
    }

    func testFittingLabelsAllPlaced() {
        var cands: [LabelCandidate] = []
        for i in 0..<5 {
            cands.append(LabelCandidate(text: "雪道\(i)",
                                        point: CGPoint(x: 60 + CGFloat(i) * 80, y: 200),
                                        size: CGSize(width: 50, height: 16),
                                        priority: i))
        }
        let placed = LabelLayout.place(cands, bounds: CGRect(x: 0, y: 0,
                                                             width: 500, height: 400))
        XCTAssertEqual(placed.count, 5)
    }

    func testMaxCountRespected() {
        var cands: [LabelCandidate] = []
        for i in 0..<10 {
            cands.append(LabelCandidate(text: "t\(i)",
                                        point: CGPoint(x: 40 + CGFloat(i) * 30, y: 200),
                                        size: CGSize(width: 20, height: 12),
                                        priority: i))
        }
        let placed = LabelLayout.place(cands, bounds: CGRect(x: 0, y: 0,
                                                             width: 500, height: 400),
                                       maxCount: 3)
        XCTAssertEqual(placed.count, 3)
    }
}
