import XCTest
@testable import GlanceCore

final class QuickAddParserTests: XCTestCase {
    private static let now = date(2026, 12, 15, 10, 0)
    private static let selected = DayKey(year: 2026, month: 12, day: 20)

    private func parse(_ text: String, selected: DayKey? = nil, now: Date? = nil,
                       calendarNames: [String] = []) throws -> QuickAddResult {
        try QuickAddParser.parse(text, selectedDay: selected ?? Self.selected,
                                 now: now ?? Self.now, calendar: gregorian(),
                                 calendarNames: calendarNames)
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

    func testWeekdayAndIntervalRepeats() throws {
        let monday = try parse("Dentist every Monday")
        XCTAssertEqual(monday.title, "Dentist")
        XCTAssertEqual(monday.repeatPreset, .custom)
        XCTAssertEqual(monday.repeatRule, RepeatRuleSpec(frequency: .weekly, weekdays: [2]))
        // The selected day is Sunday 20 December 2026, so the first Monday is the 21st.
        XCTAssertEqual(monday.start, date(2026, 12, 21, 0, 0))
        XCTAssertTrue(monday.isAllDay)

        let timed = try parse("Standup every Monday 9:00")
        XCTAssertEqual(timed.title, "Standup")
        XCTAssertEqual(timed.start, date(2026, 12, 21, 9, 0))
        XCTAssertEqual(timed.end, date(2026, 12, 21, 10, 0))
        XCTAssertEqual(timed.repeatPreset, .custom)
        XCTAssertEqual(timed.repeatRule, RepeatRuleSpec(frequency: .weekly, weekdays: [2]))

        let weekdays = try parse("Dentist weekdays")
        XCTAssertEqual(weekdays.title, "Dentist")
        XCTAssertEqual(weekdays.repeatPreset, .custom)
        XCTAssertEqual(weekdays.repeatRule, RepeatRuleSpec(frequency: .weekly, weekdays: [2, 3, 4, 5, 6]))
        XCTAssertEqual(weekdays.start, date(2026, 12, 21, 0, 0))

        let multiple = try parse("Standup every Monday and Wednesday 9:00")
        XCTAssertEqual(multiple.title, "Standup")
        XCTAssertEqual(multiple.repeatRule, RepeatRuleSpec(frequency: .weekly, weekdays: [2, 4]))
        XCTAssertEqual(multiple.start, date(2026, 12, 21, 9, 0))

        let interval = try parse("Dentist every 2 weeks")
        XCTAssertEqual(interval.title, "Dentist")
        XCTAssertEqual(interval.repeatPreset, .custom)
        XCTAssertEqual(interval.repeatRule, RepeatRuleSpec(frequency: .weekly, interval: 2))
        XCTAssertEqual(interval.start, date(2026, 12, 20, 0, 0))

        let other = try parse("Dentist every other week")
        XCTAssertEqual(other.repeatPreset, .custom)
        XCTAssertEqual(other.repeatRule, RepeatRuleSpec(frequency: .weekly, interval: 2))

        let words = try parse("Team sync every two weeks")
        XCTAssertEqual(words.title, "Team sync")
        XCTAssertEqual(words.repeatRule, RepeatRuleSpec(frequency: .weekly, interval: 2))

        let biweekly = try parse("Payroll biweekly")
        XCTAssertEqual(biweekly.title, "Payroll")
        XCTAssertEqual(biweekly.repeatRule, RepeatRuleSpec(frequency: .weekly, interval: 2))

        let weekend = try parse("Laundry every weekend 10:00")
        XCTAssertEqual(weekend.title, "Laundry")
        XCTAssertEqual(weekend.repeatRule, RepeatRuleSpec(frequency: .weekly, weekdays: [1, 7]))
        // The selected day is Sunday the 20th, which is already in the weekend set.
        XCTAssertEqual(weekend.start, date(2026, 12, 20, 10, 0))
    }

    func testUnsupportedRepeatPhrases() throws {
        assertThrows("Dentist every blue moon", .unsupportedRepeat)
        assertThrows("Dentist every 2 fortnights", .unsupportedRepeat)
        assertThrows("Dentist every Monday every Tuesday", .unsupportedRepeat)
    }

    func testUnknownRepeatOnlyLineNeedsTitle() throws {
        assertThrows("every blue moon", .unsupportedRepeat)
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

    func testSpacedMeridiemAndDottedSuffixes() throws {
        let a = try parse("Lunch tomorrow 12:30 pm")
        XCTAssertEqual(a.title, "Lunch")
        XCTAssertEqual(a.start, date(2026, 12, 16, 12, 30))
        XCTAssertEqual(a.end, date(2026, 12, 16, 13, 30))
        let b = try parse("Call at 2 pm")
        XCTAssertEqual(b.title, "Call")
        XCTAssertEqual(b.start, date(2026, 12, 20, 14, 0))
        let c = try parse("Call at 9:30 a.m.")
        XCTAssertEqual(c.title, "Call")
        XCTAssertEqual(c.start, date(2026, 12, 20, 9, 30))
        let d = try parse("Sync 3 PM")
        XCTAssertEqual(d.title, "Sync")
        XCTAssertEqual(d.start, date(2026, 12, 20, 15, 0))
        let e = try parse("Lunch midday")
        XCTAssertEqual(e.title, "Lunch")
        XCTAssertEqual(e.start, date(2026, 12, 20, 12, 0))
        let f = try parse("Lunch 12 noon")
        XCTAssertEqual(f.title, "Lunch")
        XCTAssertEqual(f.start, date(2026, 12, 20, 12, 0))
        let g = try parse("Late shift 12 midnight")
        XCTAssertEqual(g.title, "Late shift")
        XCTAssertEqual(g.start, date(2026, 12, 20, 0, 0))
    }

    func testPeriodWordsUseSensibleDefaultTimes() throws {
        let a = try parse("Lunch tomorrow morning")
        XCTAssertEqual(a.title, "Lunch")
        XCTAssertEqual(a.start, date(2026, 12, 16, 9, 0))
        XCTAssertEqual(a.end, date(2026, 12, 16, 10, 0))

        let b = try parse("Call tomorrow afternoon")
        XCTAssertEqual(b.title, "Call")
        XCTAssertEqual(b.start, date(2026, 12, 16, 14, 0))

        let c = try parse("Dinner tonight")
        XCTAssertEqual(c.title, "Dinner")
        XCTAssertEqual(c.start, date(2026, 12, 15, 19, 0))
        XCTAssertEqual(c.end, date(2026, 12, 15, 20, 0))

        let d = try parse("Dinner tonight at 7 pm")
        XCTAssertEqual(d.title, "Dinner")
        XCTAssertEqual(d.start, date(2026, 12, 15, 19, 0))

        let e = try parse("Standup this afternoon 2 pm")
        XCTAssertEqual(e.title, "Standup")
        XCTAssertEqual(e.start, date(2026, 12, 20, 14, 0))

        let f = try parse("Review this evening")
        XCTAssertEqual(f.title, "Review")
        XCTAssertEqual(f.start, date(2026, 12, 20, 19, 0))

        // A period word without a day or "this" stays in the title.
        let g = try parse("Morning pages 8:00")
        XCTAssertEqual(g.title, "Morning pages")
        XCTAssertEqual(g.start, date(2026, 12, 20, 8, 0))

        // A period word resolves a bare hour or a bare range.
        let h = try parse("Standup tomorrow morning at 8")
        XCTAssertEqual(h.title, "Standup")
        XCTAssertEqual(h.start, date(2026, 12, 16, 8, 0))

        let i = try parse("Call tomorrow afternoon at 3")
        XCTAssertEqual(i.title, "Call")
        XCTAssertEqual(i.start, date(2026, 12, 16, 15, 0))

        let j = try parse("Dinner tonight at 8")
        XCTAssertEqual(j.title, "Dinner")
        XCTAssertEqual(j.start, date(2026, 12, 15, 20, 0))

        let k = try parse("Standup tomorrow morning 9-10")
        XCTAssertEqual(k.title, "Standup")
        XCTAssertEqual(k.start, date(2026, 12, 16, 9, 0))
        XCTAssertEqual(k.end, date(2026, 12, 16, 10, 0))

        let l = try parse("Call this afternoon 2-3")
        XCTAssertEqual(l.title, "Call")
        XCTAssertEqual(l.start, date(2026, 12, 20, 14, 0))
        XCTAssertEqual(l.end, date(2026, 12, 20, 15, 0))
    }

    func testRangesWithBareHoursAndFrom() throws {
        let a = try parse("Call 9-10am")
        XCTAssertEqual(a.title, "Call")
        XCTAssertEqual(a.start, date(2026, 12, 20, 9, 0))
        XCTAssertEqual(a.end, date(2026, 12, 20, 10, 0))
        let b = try parse("Call 2-3pm")
        XCTAssertEqual(b.start, date(2026, 12, 20, 14, 0))
        XCTAssertEqual(b.end, date(2026, 12, 20, 15, 0))
        let c = try parse("Call 2pm-3")
        XCTAssertEqual(c.start, date(2026, 12, 20, 14, 0))
        XCTAssertEqual(c.end, date(2026, 12, 20, 15, 0))
        let d = try parse("Call 9 to 10 am")
        XCTAssertEqual(d.title, "Call")
        XCTAssertEqual(d.start, date(2026, 12, 20, 9, 0))
        XCTAssertEqual(d.end, date(2026, 12, 20, 10, 0))
        let e = try parse("Call from 9 to 10am")
        XCTAssertEqual(e.title, "Call")
        XCTAssertEqual(e.start, date(2026, 12, 20, 9, 0))
        XCTAssertEqual(e.end, date(2026, 12, 20, 10, 0))
        let f = try parse("Call 9:30 to 11")
        XCTAssertEqual(f.start, date(2026, 12, 20, 9, 30))
        XCTAssertEqual(f.end, date(2026, 12, 20, 11, 0))
        let g = try parse("Call 9 pm - 10 pm")
        XCTAssertEqual(g.start, date(2026, 12, 20, 21, 0))
        XCTAssertEqual(g.end, date(2026, 12, 20, 22, 0))
    }

    func testBareAndAmbiguousTimes() throws {
        let a = try parse("Lunch at 15")
        XCTAssertEqual(a.title, "Lunch")
        XCTAssertEqual(a.start, date(2026, 12, 20, 15, 0))
        let noon = try parse("Lunch at 12")
        XCTAssertEqual(noon.title, "Lunch")
        XCTAssertEqual(noon.start, date(2026, 12, 20, 12, 0))
        assertThrows("Lunch at 3", .ambiguousTime)
        assertThrows("Call 9-10", .ambiguousTime)
        assertThrows("Call 9 to 10", .ambiguousTime)
        assertThrows("Dentist at 25", .invalidTime)
        // A bare number that is not after a time preposition stays in the title.
        let b = try parse("Room 3 booking 14:00")
        XCTAssertEqual(b.title, "Room 3 booking")
        XCTAssertEqual(b.start, date(2026, 12, 20, 14, 0))
    }

    func testMonthNamesAndNumericDates() throws {
        let a = try parse("Dentist Dec 25 14:00")
        XCTAssertEqual(a.title, "Dentist")
        XCTAssertEqual(a.start, date(2026, 12, 25, 14, 0))
        XCTAssertEqual(a.end, date(2026, 12, 25, 15, 0))

        let b = try parse("Dentist 25 December 14:00")
        XCTAssertEqual(b.title, "Dentist")
        XCTAssertEqual(b.start, date(2026, 12, 25, 14, 0))

        let c = try parse("Dentist Dec 25th")
        XCTAssertEqual(c.title, "Dentist")
        XCTAssertTrue(c.isAllDay)
        XCTAssertEqual(c.start, date(2026, 12, 25, 0, 0))

        let d = try parse("Dentist 25th of Dec 2027")
        XCTAssertEqual(d.title, "Dentist")
        XCTAssertEqual(d.start, date(2027, 12, 25, 0, 0))

        let e = try parse("Dentist Jan 5 9:00")
        XCTAssertEqual(e.title, "Dentist")
        XCTAssertEqual(e.start, date(2027, 1, 5, 9, 0))

        let f = try parse("Dentist 2027-01-05 9:00")
        XCTAssertEqual(f.title, "Dentist")
        XCTAssertEqual(f.start, date(2027, 1, 5, 9, 0))

        let g = try parse("Dentist 12/25 14:00")
        XCTAssertEqual(g.title, "Dentist")
        XCTAssertEqual(g.start, date(2026, 12, 25, 14, 0))

        let h = try parse("Dentist 25/12 14:00")
        XCTAssertEqual(h.title, "Dentist")
        XCTAssertEqual(h.start, date(2026, 12, 25, 14, 0))

        let i = try parse("Dentist 12/25/2026")
        XCTAssertEqual(i.title, "Dentist")
        XCTAssertEqual(i.start, date(2026, 12, 25, 0, 0))

        let j = try parse("Dentist on December 25 at 2 pm")
        XCTAssertEqual(j.title, "Dentist")
        XCTAssertEqual(j.start, date(2026, 12, 25, 14, 0))

        let k = try parse("Dentist Friday Dec 18 14:00")
        XCTAssertEqual(k.title, "Dentist")
        XCTAssertEqual(k.start, date(2026, 12, 18, 14, 0))

        let l = try parse("Dentist Dec 18 Friday 14:00")
        XCTAssertEqual(l.title, "Dentist")
        XCTAssertEqual(l.start, date(2026, 12, 18, 14, 0))

        assertThrows("Dentist Friday Dec 19 14:00", .multipleDays)
        assertThrows("Dentist Feb 30", .invalidDate)
        assertThrows("Dentist 2026-02-30", .invalidDate)
        assertThrows("Dentist 2026-13-01", .invalidDate)
    }

    func testRelativeDaysAndDayAfterTomorrow() throws {
        let a = try parse("Dentist in 2 days 14:00")
        XCTAssertEqual(a.title, "Dentist")
        XCTAssertEqual(a.start, date(2026, 12, 17, 14, 0))
        XCTAssertEqual(a.end, date(2026, 12, 17, 15, 0))

        let b = try parse("Dentist in a week")
        XCTAssertEqual(b.title, "Dentist")
        XCTAssertTrue(b.isAllDay)
        XCTAssertEqual(b.start, date(2026, 12, 22, 0, 0))

        let month = try parse("Dentist in a month")
        XCTAssertEqual(month.title, "Dentist")
        XCTAssertTrue(month.isAllDay)
        XCTAssertEqual(month.start, date(2027, 1, 15, 0, 0))

        let months = try parse("Dentist in 2 months 9:00")
        XCTAssertEqual(months.title, "Dentist")
        XCTAssertEqual(months.start, date(2027, 2, 15, 9, 0))

        let c = try parse("Dentist day after tomorrow 9:00")
        XCTAssertEqual(c.title, "Dentist")
        XCTAssertEqual(c.start, date(2026, 12, 17, 9, 0))

        let d = try parse("Dentist the day after tomorrow 9:00")
        XCTAssertEqual(d.title, "Dentist")
        XCTAssertEqual(d.start, date(2026, 12, 17, 9, 0))

        let e = try parse("Dentist in an hour")
        XCTAssertEqual(e.title, "Dentist")
        XCTAssertEqual(e.start, date(2026, 12, 15, 11, 0))

        let f = try parse("Dentist in half an hour")
        XCTAssertEqual(f.title, "Dentist")
        XCTAssertEqual(f.start, date(2026, 12, 15, 10, 30))

        let g = try parse("Dentist in 1.5 hours")
        XCTAssertEqual(g.start, date(2026, 12, 15, 11, 30))

        let thisFriday = try parse("Dentist this Friday 14:00")
        XCTAssertEqual(thisFriday.title, "Dentist")
        XCTAssertEqual(thisFriday.start, date(2026, 12, 18, 14, 0))
    }

    func testWordDurations() throws {
        let a = try parse("Dentist tomorrow 2pm for an hour")
        XCTAssertEqual(a.title, "Dentist")
        XCTAssertEqual(a.start, date(2026, 12, 16, 14, 0))
        XCTAssertEqual(a.end, date(2026, 12, 16, 15, 0))

        let b = try parse("Dentist tomorrow 2pm for two hours")
        XCTAssertEqual(b.end, date(2026, 12, 16, 16, 0))

        let c = try parse("Dentist tomorrow 2pm for half an hour")
        XCTAssertEqual(c.end, date(2026, 12, 16, 14, 30))

        let d = try parse("Dentist tomorrow 9am for 90 min")
        XCTAssertEqual(d.end, date(2026, 12, 16, 10, 30))
    }

    func testCalendarNameInLine() throws {
        let names = ["Work", "Personal", "Work Team"]

        let a = try parse("Dentist Fri 14:00 #Work", calendarNames: names)
        XCTAssertEqual(a.title, "Dentist")
        XCTAssertEqual(a.calendarName, "Work")
        XCTAssertEqual(a.start, date(2026, 12, 18, 14, 0))

        let b = try parse("Dentist Fri 14:00 in Personal", calendarNames: names)
        XCTAssertEqual(b.title, "Dentist")
        XCTAssertEqual(b.calendarName, "Personal")

        let c = try parse("Dentist Fri 14:00 in Work Team", calendarNames: names)
        XCTAssertEqual(c.title, "Dentist")
        XCTAssertEqual(c.calendarName, "Work Team")

        let d = try parse("#personal Dentist Fri 14:00", calendarNames: names)
        XCTAssertEqual(d.title, "Dentist")
        XCTAssertEqual(d.calendarName, "Personal")

        // A word that is not a known calendar name stays in the title.
        let e = try parse("Lunch in Paris Fri 14:00", calendarNames: names)
        XCTAssertEqual(e.title, "Lunch in Paris")
        XCTAssertNil(e.calendarName)

        // A hashtag that is not a known calendar stays in the title.
        let f = try parse("Issue #123 fix", calendarNames: names)
        XCTAssertEqual(f.title, "Issue #123 fix")
        XCTAssertNil(f.calendarName)
    }

}
