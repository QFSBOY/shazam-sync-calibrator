import XCTest
@testable import SyncMath

final class ListenMathTests: XCTestCase {
    func testPhases() {
        var t = ListenTracker(timers: ListenTimers(lostAfter: 40, autoStopAfter: 600))
        XCTAssertEqual(t.phase, .off)
        XCTAssertEqual(t.tick(at: 0), .unchanged)

        t.start(at: 100)
        XCTAssertEqual(t.phase, .searching)
        XCTAssertEqual(t.tick(at: 150), .unchanged)   // searching never becomes "lost"
        XCTAssertEqual(t.phase, .searching)

        t.matched(at: 160)
        XCTAssertEqual(t.phase, .following)
        XCTAssertEqual(t.tick(at: 200), .unchanged)   // 40 s exactly: not yet lost
        XCTAssertEqual(t.tick(at: 201), .becameLost)
        XCTAssertEqual(t.phase, .lost)
        XCTAssertEqual(t.tick(at: 202), .unchanged)

        t.matched(at: 210)
        XCTAssertEqual(t.phase, .following)
        XCTAssertEqual(t.tick(at: 210 + 601), .shouldAutoStop)

        t.stop()
        XCTAssertFalse(t.isOn)
        t.matched(at: 900)                            // ignored while off
        XCTAssertEqual(t.phase, .off)
    }

    func testAutoStopWhenNothingEverMatches() {
        var t = ListenTracker()
        t.start(at: 0)
        XCTAssertEqual(t.tick(at: 599), .unchanged)
        XCTAssertEqual(t.tick(at: 601), .shouldAutoStop)
        XCTAssertEqual(t.silence(at: 30), 30)
    }

    func testRestartClearsLastMatch() {
        var t = ListenTracker()
        t.start(at: 0)
        t.matched(at: 5)
        t.stop()
        t.start(at: 1000)
        XCTAssertNil(t.lastMatchAt)
        XCTAssertEqual(t.phase, .searching)
    }

    func testPositionExtrapolation() {
        XCTAssertEqual(ListenMath.positionMs(heardMs: 30_000, readAt: 10, now: 12.5), 32_500, accuracy: 1e-9)
        XCTAssertEqual(ListenMath.positionMs(heardMs: 30_000, readAt: 10, now: 9), 30_000)
    }

    func testNeedsCorrection() {
        XCTAssertFalse(ListenMath.needsCorrection(currentMs: 10_000, heardMs: 10_200))
        XCTAssertTrue(ListenMath.needsCorrection(currentMs: 10_000, heardMs: 10_300))
        XCTAssertTrue(ListenMath.needsCorrection(currentMs: 10_000, heardMs: 9_000, toleranceMs: 500))
    }
}
