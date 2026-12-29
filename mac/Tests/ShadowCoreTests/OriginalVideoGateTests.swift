import XCTest
@testable import ShadowCore

final class OriginalVideoGateTests: XCTestCase {
    func testOriginalVideoHoldPolicyTruthTable() {
        // 无视频组件上报（如远程服务/纯离线测试）：不拦截
        XCTAssertFalse(ModePolicy.shouldHoldForOriginalVideo(videoExpected: false, videoReady: false, allowEarly: false))
        // 需要画面但未就绪且未放行：拦截
        XCTAssertTrue(ModePolicy.shouldHoldForOriginalVideo(videoExpected: true, videoReady: false, allowEarly: false))
        // 画面已 ready：不拦截
        XCTAssertFalse(ModePolicy.shouldHoldForOriginalVideo(videoExpected: true, videoReady: true, allowEarly: false))
        // 用户显式「先听声音」：不拦截
        XCTAssertFalse(ModePolicy.shouldHoldForOriginalVideo(videoExpected: true, videoReady: false, allowEarly: true))
    }

    func testTransportCenterIconIsPlayOrPauseNeverReplay() {
        XCTAssertEqual(ModePolicy.transportCenterIcon(isPlaying: false), "play.fill")
        XCTAssertEqual(ModePolicy.transportCenterIcon(isPlaying: true), "pause.fill")
        XCTAssertNotEqual(ModePolicy.transportCenterIcon(isPlaying: false), "arrow.counterclockwise")
    }
}
