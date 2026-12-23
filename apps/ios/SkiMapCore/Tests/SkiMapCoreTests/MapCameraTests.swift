import XCTest
@testable import SkiMapCore

final class MapCameraTests: XCTestCase {

    private let size = CGSize(width: 400, height: 800)

    func testScreenPointMapsCenterToMiddle() {
        let cam = CameraState(centerX: 100, centerY: 200, scale: 0.2)
        let p = cam.screenPoint(x: 100, y: 200, size: size)
        XCTAssertEqual(p.x, 200, accuracy: 0.001)
        XCTAssertEqual(p.y, 400, accuracy: 0.001)
    }

    func testNorthIsUpSoLargerYGoesUp() {
        let cam = CameraState(centerX: 0, centerY: 0, scale: 0.1)
        let up = cam.screenPoint(x: 0, y: 100, size: size)
        XCTAssertLessThan(up.y, size.height / 2)
    }

    func testDragRightMovesMapRight() {
        // 手指右移 → 屏幕上的同一地理点也应右移（内容跟手）
        var cam = CameraState(centerX: 0, centerY: 0, scale: 0.1)
        let before = cam.screenPoint(x: 0, y: 0, size: size)
        cam.pan(dxPixels: 40, dyPixels: 0)
        let after = cam.screenPoint(x: 0, y: 0, size: size)
        XCTAssertGreaterThan(after.x, before.x)
        XCTAssertEqual(after.x - before.x, 40, accuracy: 0.001)
    }

    func testDragDownMovesMapDown() {
        var cam = CameraState(centerX: 0, centerY: 0, scale: 0.1)
        let before = cam.screenPoint(x: 0, y: 0, size: size)
        cam.pan(dxPixels: 0, dyPixels: 40)
        let after = cam.screenPoint(x: 0, y: 0, size: size)
        XCTAssertGreaterThan(after.y, before.y)
    }

    func testZoomKeepsAnchorFixed() {
        var cam = CameraState(centerX: 120, centerY: -80, scale: 0.12)
        let anchor = CGPoint(x: 90, y: 640)
        let world = cam.worldPoint(anchor, size: size)
        cam.zoom(factor: 2.5, anchor: anchor, size: size)
        let after = cam.screenPoint(x: world.x, y: world.y, size: size)
        XCTAssertEqual(after.x, anchor.x, accuracy: 0.01)
        XCTAssertEqual(after.y, anchor.y, accuracy: 0.01)
    }

    func testZoomClampsScale() {
        var cam = CameraState(scale: 1.5)
        cam.zoom(factor: 100, anchor: .zero, size: size)
        XCTAssertEqual(cam.scale, CameraState.maxScale, accuracy: 1e-9)
        cam.zoom(factor: 0.000001, anchor: .zero, size: size)
        XCTAssertEqual(cam.scale, CameraState.minScale, accuracy: 1e-9)
    }

    func testFitCoversBoundingBox() {
        var cam = CameraState()
        cam.fit(minX: -2000, maxX: 2000, minY: -1500, maxY: 1500, size: size)
        let p0 = cam.screenPoint(x: -2000, y: -1500, size: size)
        let p1 = cam.screenPoint(x: 2000, y: 1500, size: size)
        XCTAssertGreaterThanOrEqual(p0.x, 0)
        XCTAssertLessThanOrEqual(p1.x, size.width)
        XCTAssertGreaterThanOrEqual(p1.y, 0)      // 北在上：maxY 的 y 更小
        XCTAssertLessThanOrEqual(p0.y, size.height)
    }

    func testWorldPointRoundTrip() {
        let cam = CameraState(centerX: 33, centerY: -12, scale: 0.37)
        let screen = CGPoint(x: 123, y: 456)
        let w = cam.worldPoint(screen, size: size)
        let back = cam.screenPoint(x: w.x, y: w.y, size: size)
        XCTAssertEqual(back.x, screen.x, accuracy: 0.001)
        XCTAssertEqual(back.y, screen.y, accuracy: 0.001)
    }
}
