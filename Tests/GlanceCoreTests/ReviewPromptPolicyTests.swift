import XCTest
@testable import GlanceCore

final class ReviewPromptPolicyTests: XCTestCase {
    func testThresholdIsFiveLaunches() {
        XCTAssertEqual(ReviewPromptPolicy.launchThreshold, 5)
        XCTAssertFalse(ReviewPromptPolicy.shouldRequest(launchCount: 0, hasRequested: false))
        XCTAssertFalse(ReviewPromptPolicy.shouldRequest(launchCount: 4, hasRequested: false))
        XCTAssertTrue(ReviewPromptPolicy.shouldRequest(launchCount: 5, hasRequested: false))
        XCTAssertTrue(ReviewPromptPolicy.shouldRequest(launchCount: 6, hasRequested: false))
    }

    func testDoesNotRequestAfterItHasBeenRequested() {
        XCTAssertFalse(ReviewPromptPolicy.shouldRequest(launchCount: 5, hasRequested: true))
        XCTAssertFalse(ReviewPromptPolicy.shouldRequest(launchCount: 50, hasRequested: true))
    }
}
