import XCTest
@testable import GlanceCore

final class QuickAddParserTests: XCTestCase {
    private static let now = date(2026, 12, 15, 10, 0)
    private static let selected = DayKey(year: 2026, month: 12, day: 20)

    private func parse(_ text: String, selected: DayKey? = nil, now: Date? = nil) throws -> QuickAddResult {
        try QuickAddParser.parse(text, selectedDay: selected ?? Self.selected,
                                 now: now ?? Self.now, calendar: gregorian())
    }

    private func assertThrows(_ text: String, _ expected: QuickAddError,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(text), file: file, line: line) { error in
            XCTAssertEqual(error as? QuickAddError, expected, file: file, line: line)
        }
    }

    func testTitleDayAnd24HourTime() throws {
        let r = try parse("Dentist Fri 14:00")
        XCTAssertEqual(r.title, "Dentist")
        XCTAssertFalse(r.isAllDay)
        XCTAssertEqual(r.start, date(2026, 12, 18, 14, 0))
        XCTAssertEqual(r.end, date(2026, 12, 18, 15, 0))
    }

    func testTomorrowAnd12HourTime() throws {
        let r = try parse("Lunch with Sam tomorrow 12:30")
        XCTAssertEqual(r.title, "Lunch with Sam")
        XCTAssertEqual(r.start, date(2026, 12, 16, 12, 30))
        XCTAssertEqual(r.end, date(2026, 12, 16, 13, 30))
    }

    func testSelectedDayUsedWhenNoDayGiven() throws {
        let r = try parse("Dentist 14:00")
        XCTAssertEqual(r.title, "Dentist")
        XCTAssertEqual(r.start, date(2026, 12, 20, 14, 0))
        XCTAssertEqual(r.end, date(2026, 12, 20, 15, 0))
    }

    func testWeekdayNameOnOrAfterToday() throws {
        let r = try parse("Standup Friday 9:30")
        XCTAssertEqual(r.title, "Standup")
        XCTAssertEqual(r.start, date(2026, 12, 18, 9, 30))
        XCTAssertEqual(r.end, date(2026, 12, 18, 10, 30))
    }

    func testBareWeekdayCanMeanTodayButNextWeekdayIsLater() throws {
        let friday = date(2026, 12, 18, 10, 0)
        let todayResult = try parse("Dentist Fri 14:00", now: friday)
        XCTAssertEqual(todayResult.start, date(2026, 12, 18, 14, 0))
        let nextResult = try parse("Dentist next Fri 14:00", now: friday)
        XCTAssertEqual(nextResult.start, date(2026, 12, 25, 14, 0))
        let nextFullResult = try parse("Dentist next Friday 14:00", now: friday)
        XCTAssertEqual(nextFullResult.start, date(2026, 12, 25, 14, 0))
    }

    func testNextWeekdayFromTuesday() throws {
        let r = try parse("Review next Fri 14:00")
        XCTAssertEqual(r.start, date(2026, 12, 18, 14, 0))
    }

    func test24HourRangeWithHyphenAndTo() throws {
        let a = try parse("Review 9:30-10:00")
        XCTAssertEqual(a.title, "Review")
        XCTAssertEqual(a.start, date(2026, 12, 20, 9, 30))
        XCTAssertEqual(a.end, date(2026, 12, 20, 10, 0))
        let b = try parse("Review 9:30 to 10:00")
        XCTAssertEqual(b.start, date(2026, 12, 20, 9, 30))
        XCTAssertEqual(b.end, date(2026, 12, 20, 10, 0))
    }

    func test12HourTimesAndRanges() throws {
        let a = try parse("Call 2pm")
        XCTAssertEqual(a.start, date(2026, 12, 20, 14, 0))
        XCTAssertEqual(a.end, date(2026, 12, 20, 15, 0))
        let b = try parse("Call 2:30pm-3pm")
        XCTAssertEqual(b.start, date(2026, 12, 20, 14, 30))
        XCTAssertEqual(b.end, date(2026, 12, 20, 15, 0))
        let c = try parse("Call 11am to 12:30pm")
        XCTAssertEqual(c.start, date(2026, 12, 20, 11, 0))
        XCTAssertEqual(c.end, date(2026, 12, 20, 12, 30))
        let d = try parse("Call 12am-12pm")
        XCTAssertEqual(d.start, date(2026, 12, 20, 0, 0))
        XCTAssertEqual(d.end, date(2026, 12, 20, 12, 0))
    }

    func testAllDayWordAndDefaultAllDay() throws {
        let a = try parse("Team offsite all day")
        XCTAssertEqual(a.title, "Team offsite")
        XCTAssertTrue(a.isAllDay)
        XCTAssertEqual(a.start, date(2026, 12, 20, 0, 0))
        XCTAssertEqual(a.end, date(2026, 12, 20, 23, 59, 59))
        let b = try parse("Deep work")
        XCTAssertEqual(b.title, "Deep work")
        XCTAssertTrue(b.isAllDay)
        let c = try parse("Team offsite tomorrow all-day")
        XCTAssertEqual(c.title, "Team offsite")
        XCTAssertTrue(c.isAllDay)
        XCTAssertEqual(c.start, date(2026, 12, 16, 0, 0))
    }

    func testDuration() throws {
        let a = try parse("Dentist Fri 14:00 for 30 minutes")
        XCTAssertEqual(a.title, "Dentist")
        XCTAssertEqual(a.start, date(2026, 12, 18, 14, 0))
        XCTAssertEqual(a.end, date(2026, 12, 18, 14, 30))
        let b = try parse("Call 3pm for 1h")
        XCTAssertEqual(b.end, date(2026, 12, 20, 16, 0))
        let c = try parse("Sync 9:30 for 45m")
        XCTAssertEqual(c.end, date(2026, 12, 20, 10, 15))
        let d = try parse("Call 2:30pm for 1.5h")
        XCTAssertEqual(d.end, date(2026, 12, 20, 16, 0))
    }

    func testPrepositionsPunctuationAndHyphenatedTitle() throws {
        let a = try parse("Lunch at 12:30")
        XCTAssertEqual(a.title, "Lunch")
        XCTAssertEqual(a.start, date(2026, 12, 20, 12, 30))
        let b = try parse("Lunch on Friday 12:30")
        XCTAssertEqual(b.title, "Lunch")
        XCTAssertEqual(b.start, date(2026, 12, 18, 12, 30))
        let c = try parse("Check-in at 2pm")
        XCTAssertEqual(c.title, "Check-in")
        XCTAssertEqual(c.start, date(2026, 12, 20, 14, 0))
        let d = try parse("Dentist, Fri 14:00")
        XCTAssertEqual(d.title, "Dentist")
        XCTAssertEqual(d.start, date(2026, 12, 18, 14, 0))
        let e = try parse("9:30-10:00 review")
        XCTAssertEqual(e.title, "review")
        XCTAssertEqual(e.start, date(2026, 12, 20, 9, 30))
        XCTAssertEqual(e.end, date(2026, 12, 20, 10, 0))
    }

    func testBadInput() throws {
        assertThrows("", .emptyTitle)
        assertThrows("   ", .emptyTitle)
        assertThrows("tomorrow 14:00", .emptyTitle)
        assertThrows("Dentist 25:00", .invalidTime)
        assertThrows("Dentist 13pm", .invalidTime)
        assertThrows("Dentist 9:75am", .invalidTime)
        assertThrows("Dentist 14:00-13:00", .endBeforeStart)
        assertThrows("Dentist all day 14:00", .allDayWithTime)
        assertThrows("Dentist for 30 minutes", .durationWithoutStart)
        assertThrows("Dentist 14:00-15:00 for 30 minutes", .multipleEnds)
        assertThrows("Dentist Fri Sat 14:00", .multipleDays)
        assertThrows("Dentist 14:00 15:00", .multipleTimes)
        assertThrows("Dentist 14:00 for 0m", .invalidDuration)
    }

    func testAllDayResultSavesAsOneWholeDay() throws {
        let r = try parse("Team offsite all day")
        let draft = EventDraft(title: r.title, isAllDay: r.isAllDay, start: r.start, end: r.end, calendarID: "c")
        let dates = draft.normalizedDates(calendar: gregorian())
        XCTAssertEqual(dates.start, date(2026, 12, 20, 0, 0))
        XCTAssertEqual(dates.end, date(2026, 12, 21, 0, 0))
    }
    func testRepeatWordsCaseInsensitive() throws {
        let cases: [(String, RepeatPreset)] = [
            ("every day", .daily), ("DAILY", .daily),
            ("every week", .weekly), ("Weekly", .weekly),
            ("every month", .monthly), ("monthly", .monthly),
            ("every year", .yearly), ("yearly", .yearly), ("annually", .yearly),
        ]
        for (word, preset) in cases {
            let r = try parse("Team sync \(word)")
            XCTAssertEqual(r.title, "Team sync", word)
            XCTAssertEqual(r.repeatPreset, preset, word)
        }
    }

    func testRepeatWordWithDayAndTime() throws {
        let r = try parse("Dentist Fri 14:00 every week")
        XCTAssertEqual(r.title, "Dentist")
        XCTAssertEqual(r.start, date(2026, 12, 18, 14, 0))
        XCTAssertEqual(r.end, date(2026, 12, 18, 15, 0))
        XCTAssertEqual(r.repeatPreset, .weekly)
    }

    func testRepeatOnlyLineNeedsTitle() throws {
        assertThrows("every day", .emptyTitle)
        assertThrows("weekly", .emptyTitle)
    }

    func testUnsupportedRepeatPhrases() throws {
        assertThrows("Dentist every Monday", .unsupportedRepeat)
        assertThrows("Dentist weekdays", .unsupportedRepeat)
        assertThrows("Dentist every 2 weeks", .unsupportedRepeat)
        assertThrows("Dentist every other week", .unsupportedRepeat)
    }

    func testNoonAndMidnight() throws {
        let a = try parse("Lunch noon")
        XCTAssertEqual(a.title, "Lunch")
        XCTAssertEqual(a.start, date(2026, 12, 20, 12, 0))
        XCTAssertEqual(a.end, date(2026, 12, 20, 13, 0))
        let b = try parse("Late shift midnight")
        XCTAssertEqual(b.title, "Late shift")
        XCTAssertEqual(b.start, date(2026, 12, 20, 0, 0))
        XCTAssertEqual(b.end, date(2026, 12, 20, 1, 0))
    }

    func testRelativeMinutesNames() throws {
        let now = date(2026, 12, 15, 10, 0, 45)
        let a = try parse("Call in 30 minutes", now: now)
        XCTAssertEqual(a.title, "Call")
        XCTAssertEqual(a.start, date(2026, 12, 15, 10, 30))
        XCTAssertEqual(a.end, date(2026, 12, 15, 11, 30))
        let b = try parse("Call in 30 min", now: now)
        XCTAssertEqual(b.start, date(2026, 12, 15, 10, 30))
        let c = try parse("Call in 1 hour", now: now)
        XCTAssertEqual(c.start, date(2026, 12, 15, 11, 0))
        let d = try parse("Call in 2 h", now: now)
        XCTAssertEqual(d.start, date(2026, 12, 15, 12, 0))
    }

    func testRelativeHoursCrossMidnight() throws {
        let r = try parse("Deploy in 2 hours", now: date(2026, 12, 15, 23, 30))
        XCTAssertEqual(r.title, "Deploy")
        XCTAssertEqual(r.start, date(2026, 12, 16, 1, 30))
        XCTAssertEqual(r.end, date(2026, 12, 16, 2, 30))
    }

    func testRelativeConflictsWithDayOrTime() throws {
        assertThrows("Dentist in 30 minutes 14:00", .relativeConflict)
        assertThrows("Dentist tomorrow in 30 minutes", .relativeConflict)
        assertThrows("Dentist in 2 hours Fri", .relativeConflict)
    }

    func testAllDayRepeatingLine() throws {
        let r = try parse("Team offsite all day every day")
        XCTAssertEqual(r.title, "Team offsite")
        XCTAssertTrue(r.isAllDay)
        XCTAssertEqual(r.start, date(2026, 12, 20, 0, 0))
        XCTAssertEqual(r.end, date(2026, 12, 20, 23, 59, 59))
        XCTAssertEqual(r.repeatPreset, .daily)
    }

}
