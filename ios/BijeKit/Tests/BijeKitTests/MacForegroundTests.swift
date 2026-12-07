import XCTest
@testable import BijeKit

final class MacForegroundTests: XCTestCase {
    func testOnlyAnActiveAppWithAVisibleWindowAndAnUnlockedScreenIsInTheForeground() {
        XCTAssertTrue(MacForeground.isForeground(appActive: true, windowVisible: true, screenLocked: false))
        XCTAssertFalse(MacForeground.isForeground(appActive: false, windowVisible: true, screenLocked: false),
                       "another app is frontmost")
        XCTAssertFalse(MacForeground.isForeground(appActive: true, windowVisible: false, screenLocked: false),
                       "window closed, minimized or covered")
        XCTAssertFalse(MacForeground.isForeground(appActive: true, windowVisible: true, screenLocked: true),
                       "screen locked")
    }

    func testAVisibleWindowStaysLiveEvenBehindAnotherApp() {
        XCTAssertTrue(MacForeground.showsLive(windowVisible: true, screenLocked: false))
        XCTAssertFalse(MacForeground.showsLive(windowVisible: false, screenLocked: false), "closed, minimized, covered")
        XCTAssertFalse(MacForeground.showsLive(windowVisible: true, screenLocked: true), "screen locked")
    }
}
