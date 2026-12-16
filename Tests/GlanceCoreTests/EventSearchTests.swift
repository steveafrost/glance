import XCTest
@testable import GlanceCore

final class EventSearchTests: XCTestCase {
    private let cal = gregorian()

    private func makeEvent(_ id: String, title: String? = nil, start: Date, end: Date, allDay: Bool = false,
                           location: String? = nil, notes: String? = nil, declined: Bool = false,
                           cal: Calendar? = nil) -> EventSnapshot {
        EventSnapshot(eventIdentifier: id, title: title ?? id, start: start, end: end,
                      isAllDay: allDay, location: location, notes: notes, isDeclined: declined)
    }

    func testNormalizationIgnoresCaseDiacriticsAndExtraSpaces() {
        XCTAssertEqual(EventSearch.normalize("  Café  AU  LAIT "), "cafe au lait")
        XCTAssertEqual(EventSearch.normalize("CAFÉ"), "cafe")
        XCTAssertEqual(EventSearch.terms(in: "  Café   au   lait "), ["cafe", "au", "lait"])
        XCTAssertTrue(EventSearch.isBlank("   "))
    }

    func testCaseInsensitiveTitleMatch() {
        let e = makeEvent("dentist", title: "Dentist Appointment",
                          start: date(2026, 12, 15, 9), end: date(2026, 12, 15, 10), cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "DENTIST").map { $0.eventIdentifier }, ["dentist"])
    }

    func testDiacriticInsensitiveMatch() {
        let e = makeEvent("cafe", title: "Café",
                          start: date(2026, 12, 15, 9), end: date(2026, 12, 15, 10), cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "cafe").map { $0.eventIdentifier }, ["cafe"])
        XCTAssertEqual(EventSearch.filter(events: [e], query: "CAFÉ").map { $0.eventIdentifier }, ["cafe"])
    }

    func testMatchInLocation() {
        let e = makeEvent("lunch", title: "Lunch",
                          start: date(2026, 12, 15, 12), end: date(2026, 12, 15, 13),
                          location: "Café Central", cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "cafe").map { $0.eventIdentifier }, ["lunch"])
    }

    func testMatchInNotes() {
        let e = makeEvent("plan", title: "Planning",
                          start: date(2026, 12, 15, 14), end: date(2026, 12, 15, 15),
                          notes: "Bring the quarterly report", cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "quarterly").map { $0.eventIdentifier }, ["plan"])
    }

    func testMultiWordQueryRequiresEveryWord() {
        let e = makeEvent("lunch", title: "Lunch with Sam",
                          start: date(2026, 12, 15, 12), end: date(2026, 12, 15, 13),
                          location: "Cafe", cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "  lunch   cafe ").map { $0.eventIdentifier }, ["lunch"])
        XCTAssertTrue(EventSearch.filter(events: [e], query: "lunch dentist").isEmpty)
    }

    func testNoMatchReturnsEmpty() {
        let e = makeEvent("lunch", title: "Lunch",
                          start: date(2026, 12, 15, 12), end: date(2026, 12, 15, 13), cal: cal)
        XCTAssertTrue(EventSearch.filter(events: [e], query: "dentist").isEmpty)
    }

    func testBlankQueryReturnsEmpty() {
        let e = makeEvent("lunch", title: "Lunch",
                          start: date(2026, 12, 15, 12), end: date(2026, 12, 15, 13), cal: cal)
        XCTAssertTrue(EventSearch.filter(events: [e], query: "   ").isEmpty)
        let r = EventSearch.result(events: [e], query: "   ")
        XCTAssertTrue(r.events.isEmpty)
        XCTAssertEqual(r.totalCount, 0)
    }

    func testDeclinedExcluded() {
        let declined = makeEvent("declined", title: "Dentist",
                                 start: date(2026, 12, 15, 9), end: date(2026, 12, 15, 10),
                                 declined: true, cal: cal)
        let accepted = makeEvent("accepted", title: "Dentist",
                                 start: date(2026, 12, 16, 9), end: date(2026, 12, 16, 10), cal: cal)
        XCTAssertTrue(EventSearch.filter(events: [declined], query: "dentist").isEmpty)
        XCTAssertEqual(EventSearch.filter(events: [declined, accepted], query: "dentist").map { $0.eventIdentifier }, ["accepted"])
    }

    func testAllDayIncluded() {
        let e = makeEvent("day", title: "Café Day",
                          start: date(2026, 12, 15), end: date(2026, 12, 16), allDay: true, cal: cal)
        XCTAssertEqual(EventSearch.filter(events: [e], query: "cafe").map { $0.eventIdentifier }, ["day"])
    }

    func testSortByStartEarliestFirst() {
        let late = makeEvent("late", title: "Meeting late",
                             start: date(2026, 12, 15, 16), end: date(2026, 12, 15, 17), cal: cal)
        let early = makeEvent("early", title: "Meeting early",
                              start: date(2026, 12, 15, 9), end: date(2026, 12, 15, 10), cal: cal)
        let middle = makeEvent("middle", title: "Meeting middle",
                               start: date(2026, 12, 15, 12), end: date(2026, 12, 15, 13), cal: cal)
        let ids = EventSearch.filter(events: [late, early, middle], query: "meeting").map { $0.eventIdentifier }
        XCTAssertEqual(ids, ["early", "middle", "late"])
    }

    func testFiftyResultCapAndMoreFlag() {
        let base = date(2026, 12, 15, 9, 0, cal: cal)
        let events = (0..<55).map { i in
            makeEvent("m" + String(i), title: "Match",
                      start: base.addingTimeInterval(Double(i) * 60), end: base.addingTimeInterval(Double(i) * 60 + 30), cal: cal)
        }
        XCTAssertEqual(EventSearch.filter(events: events, query: "match").count, 50)
        let r = EventSearch.result(events: events, query: "match")
        XCTAssertEqual(r.events.count, 50)
        XCTAssertEqual(r.totalCount, 55)
        XCTAssertTrue(r.hasMore)
        XCTAssertEqual(r.events.first?.eventIdentifier, "m0")
        XCTAssertEqual(r.events.last?.eventIdentifier, "m49")

        let exactly50 = Array(events.prefix(50))
        let full = EventSearch.result(events: exactly50, query: "match")
        XCTAssertEqual(full.events.count, 50)
        XCTAssertEqual(full.totalCount, 50)
        XCTAssertFalse(full.hasMore)
    }

    func testOneYearWindowCutoff() {
        let now = date(2026, 12, 15, 10, 0, cal: cal)
        let window = EventSearch.window(now: now, calendar: cal)
        XCTAssertEqual(window.lowerBound, date(2025, 12, 15, 0, 0, cal: cal))
        XCTAssertEqual(window.upperBound, date(2027, 12, 16, 0, 0, cal: cal))

        let atStart = makeEvent("start-edge", title: "Edge",
                                start: date(2025, 12, 15, 9), end: date(2025, 12, 15, 10), cal: cal)
        let before = makeEvent("before", title: "Edge",
                               start: date(2025, 12, 14, 23), end: date(2025, 12, 14, 23, 30), cal: cal)
        let atEnd = makeEvent("end-edge", title: "Edge",
                              start: date(2027, 12, 15, 9), end: date(2027, 12, 15, 10), cal: cal)
        let after = makeEvent("after", title: "Edge",
                              start: date(2027, 12, 16), end: date(2027, 12, 16, 1), cal: cal)
        let ids = EventSearch.filter(events: [before, after, atEnd, atStart], query: "edge", now: now, calendar: cal).map { $0.eventIdentifier }
        XCTAssertEqual(ids, ["start-edge", "end-edge"])
        XCTAssertTrue(EventSearch.isInWindow(atStart, window: window))
        XCTAssertFalse(EventSearch.isInWindow(before, window: window))
        XCTAssertTrue(EventSearch.isInWindow(atEnd, window: window))
        XCTAssertFalse(EventSearch.isInWindow(after, window: window))
    }
}
