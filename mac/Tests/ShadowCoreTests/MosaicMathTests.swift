import XCTest
@testable import ShadowCore

final class MosaicMathTests: XCTestCase {
    func testAspectFitRectLetterboxAndPillarbox() {
        // 16:9 容器无黑边
        let exact = MosaicMath.aspectFitRect(containerW: 1600, containerH: 900, ratio: 16.0 / 9.0)
        XCTAssertEqual(exact, CGRect(x: 0, y: 0, width: 1600, height: 900))
        // 竖向容器偏高 -> 左右黑边
        let tall = MosaicMath.aspectFitRect(containerW: 1000, containerH: 1000, ratio: 16.0 / 9.0)
        XCTAssertEqual(tall.width, 1000, accuracy: 0.01)
        XCTAssertEqual(tall.height, 562.5, accuracy: 0.01)
        XCTAssertEqual(tall.minY, (1000 - 562.5) / 2, accuracy: 0.01)
        // 超宽容器 -> 上下黑边
        let wide = MosaicMath.aspectFitRect(containerW: 2000, containerH: 500, ratio: 16.0 / 9.0)
        XCTAssertEqual(wide.height, 500, accuracy: 0.01)
        XCTAssertEqual(wide.width, 500 * 16.0 / 9.0, accuracy: 0.01)
    }

    func testMosaicStripAnchorsToVideoBottomNotLetterbox() {
        let r = MosaicMath.mosaicStripRect(containerW: 1000, containerH: 1000, ratio: 16.0 / 9.0, fraction: 0.20)
        let v = MosaicMath.aspectFitRect(containerW: 1000, containerH: 1000, ratio: 16.0 / 9.0)
        XCTAssertEqual(r.height, v.height * 0.20, accuracy: 0.01)
        XCTAssertEqual(r.maxY, v.maxY, accuracy: 0.01)
        XCTAssertEqual(r.minX, v.minX, accuracy: 0.01)
        // 高度百分比越界夹紧在 5%–45%
        let low = MosaicMath.mosaicStripRect(containerW: 1000, containerH: 562.5, ratio: 16.0 / 9.0, fraction: 0.01)
        XCTAssertEqual(low.height, 562.5 * 0.05, accuracy: 0.01)
    }
}
