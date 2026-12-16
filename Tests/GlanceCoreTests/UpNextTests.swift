import XCTest
@testable import GlanceCore

final class UpNextTests: XCTestCase {
    private let now = date(2026, 12, 15, 10, 0)

    private func makeEvent(_ id: String, start: Date, end: Date, allDay: Bool = false,
                           meeting: URL? = nil, declined: Bool = false) -> EventSnapshot {
        EventSnapshot(eventIdentifier: id, title: id, start: start, end: end,
                      isAllDay: allDay, meetingURL: meeting, isDeclined: declined)
    }

    func testEventInProgressIsPicked() {
        let running = makeEvent("running", start: date(2026, 12, 15, 9, 30), end: date(2026, 12, 15, 10, 30))
        let later = makeEvent("later", start: date(2026, 12, 15, 14, 0), end: date(2026, 12, 15, 15, 0))
        let picked = UpNext.pick(events: [later, running], now: now)
        XCTAssertEqual(picked?.id, running.id)
    }

    func testLaterTodayIsPickedBeforeTomorrow() {
        let later = makeEvent("later", start: date(2026, 12, 15, 11, 0), end: date(2026, 12, 15, 12, 0))
        let tomorrow = makeEvent("tomorrow", start: date(2026, 12, 16, 9, 0), end: date(2026, 12, 16, 10, 0))
        let picked = UpNext.pick(events: [tomorrow, later], now: now)
        XCTAssertEqual(picked?.id, later.id)
    }

    func testTomorrowIsPicked() {
        let tomorrow = makeEvent("tomorrow", start: date(2026, 12, 16, 9, 0), end: date(2026, 12, 16, 10, 0))
        XCTAssertEqual(UpNext.pick(events: [tomorrow], now: now)?.id, tomorrow.id)
    }

    func testAllDayOnlyReturnsNil() {
        let allDay = makeEvent("all-day", start: date(2026, 12, 15, 0, 0), end: date(2026, 12, 16, 0, 0), allDay: true)
        XCTAssertNil(UpNext.pick(events: [allDay], now: now))
    }

    func testAllDaySkippedWhenTimedEventExists() {
        let allDay = makeEvent("all-day", start: date(2026, 12, 15, 0, 0), end: date(2026, 12, 16, 0, 0), allDay: true)
        let timed = makeEvent("timed", start: date(2026, 12, 15, 13, 0), end: date(2026, 12, 15, 14, 0))
        XCTAssertEqual(UpNext.pick(events: [allDay, timed], now: now)?.id, timed.id)
    }

    func testDeclinedOnlyReturnsNil() {
        let declined = makeEvent("declined", start: date(2026, 12, 15, 11, 0), end: date(2026, 12, 15, 12, 0), declined: true)
        let accepted = makeEvent("accepted", start: date(2026, 12, 15, 14, 0), end: date(2026, 12, 15, 15, 0))
        XCTAssertNil(UpNext.pick(events: [declined], now: now))
        XCTAssertEqual(UpNext.pick(events: [declined, accepted], now: now)?.id, accepted.id)
    }

    func testEndedOnlyReturnsNil() {
        let ended = makeEvent("ended", start: date(2026, 12, 15, 8, 0), end: date(2026, 12, 15, 9, 0))
        let endsNow = makeEvent("ends-now", start: date(2026, 12, 15, 9, 0), end: now)
        XCTAssertNil(UpNext.pick(events: [ended, endsNow], now: now))
    }

    func testEmptyListReturnsNil() {
        XCTAssertNil(UpNext.pick(events: [], now: now))
    }

    func testMeetingLinkPresentAndAbsent() {
        let link = URL(string: "https://zoom.us/j/123456")!
        let withLink = makeEvent("linked", start: date(2026, 12, 15, 11, 0), end: date(2026, 12, 15, 12, 0), meeting: link)
        let withoutLink = makeEvent("plain", start: date(2026, 12, 15, 12, 0), end: date(2026, 12, 15, 13, 0))
        let pickedLink = UpNext.pick(events: [withLink], now: now)
        XCTAssertEqual(pickedLink?.meetingURL, link)
        let pickedPlain = UpNext.pick(events: [withoutLink], now: now)
        XCTAssertEqual(pickedPlain?.id, withoutLink.id)
        XCTAssertNil(pickedPlain?.meetingURL)
    }

    func testSevenDayCutoff() {
        let within = makeEvent("within", start: date(2026, 12, 15, 11, 0), end: date(2026, 12, 15, 12, 0))
        let atCutoff = makeEvent("cutoff", start: now.addingTimeInterval(7 * 24 * 60 * 60),
                                 end: now.addingTimeInterval(7 * 24 * 60 * 60 + 3600))
        let afterCutoff = makeEvent("after", start: now.addingTimeInterval(7 * 24 * 60 * 60 + 1),
                                    end: now.addingTimeInterval(7 * 24 * 60 * 60 + 3601))
        XCTAssertEqual(UpNext.pick(events: [within], now: now)?.id, within.id)
        XCTAssertEqual(UpNext.pick(events: [atCutoff], now: now)?.id, atCutoff.id)
        XCTAssertEqual(UpNext.pick(events: [within, atCutoff], now: now)?.id, within.id)
        XCTAssertNil(UpNext.pick(events: [afterCutoff], now: now))
    }
}
