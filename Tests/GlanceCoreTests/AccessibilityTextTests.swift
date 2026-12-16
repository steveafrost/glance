import XCTest
@testable import GlanceCore

final class AccessibilityTextTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    func testDayCellIncludesFullDateCountAndStates() {
        let day = DayKey(year: 2026, month: 3, day: 9)
        let text = AccessibilityText.dayCell(day: day, eventCount: 3, isToday: true, isSelected: true,
                                             calendar: calendar, locale: locale)
        XCTAssertEqual(text, "Monday, March 9, 2026, 3 events, today, selected")
    }

    func testDayCellHandlesNoEventsAndPlainDay() {
        let day = DayKey(year: 2026, month: 3, day: 9)
        let text = AccessibilityText.dayCell(day: day, eventCount: 0, isToday: false, isSelected: false,
                                             calendar: calendar, locale: locale)
        XCTAssertEqual(text, "Monday, March 9, 2026, No events")
    }

    func testDayCellSingularEvent() {
        let day = DayKey(year: 2026, month: 3, day: 9)
        let text = AccessibilityText.dayCell(day: day, eventCount: 1, isToday: false, isSelected: true,
                                             calendar: calendar, locale: locale)
        XCTAssertEqual(text, "Monday, March 9, 2026, 1 event, selected")
    }

    func testMonthHeading() {
        XCTAssertEqual(AccessibilityText.monthHeading(MonthKey(year: 2026, month: 3), calendar: calendar, locale: locale),
                       "March 2026")
    }

    func testAgendaRowIncludesTimeTitleLocationAndMeetingLink() {
        let day = DayKey(year: 2026, month: 3, day: 9)
        let event = EventSnapshot(eventIdentifier: "standup", title: "Standup",
                                  start: date(2026, 3, 9, 9, 0), end: date(2026, 3, 9, 10, 0),
                                  location: "Room 2",
                                  meetingURL: URL(string: "https://meet.google.com/abc-defg-hij"))
        let text = AccessibilityText.agendaRow(event: event, day: day, calendar: calendar, locale: locale)
        XCTAssertEqual(normalize(text), "9:00 AM – 10:00 AM, Standup, Room 2, Meeting link: Google Meet")
    }

    func testAgendaRowAllDayAndNoExtras() {
        let day = DayKey(year: 2026, month: 3, day: 9)
        let event = EventSnapshot(eventIdentifier: "offsite", title: "Offsite",
                                  start: day.startDate(in: calendar),
                                  end: day.adding(days: 1).startDate(in: calendar), isAllDay: true)
        let text = AccessibilityText.agendaRow(event: event, day: day, calendar: calendar, locale: locale)
        XCTAssertEqual(text, "All day, Offsite")
    }

    func testUpNextNowAndScheduledAndEmpty() {
        let now = date(2026, 3, 9, 10, 30)
        let running = EventSnapshot(eventIdentifier: "running", title: "Write release notes",
                                    start: date(2026, 3, 9, 10, 0), end: date(2026, 3, 9, 12, 0))
        XCTAssertEqual(AccessibilityText.upNext(event: running, now: now, calendar: calendar, locale: locale),
                       "Now, Write release notes")
        let later = EventSnapshot(eventIdentifier: "later", title: "Standup",
                                  start: date(2026, 3, 9, 11, 0), end: date(2026, 3, 9, 11, 30))
        XCTAssertEqual(normalize(AccessibilityText.upNext(event: later, now: now, calendar: calendar, locale: locale)),
                       "11:00 AM, Standup")
        XCTAssertEqual(AccessibilityText.upNext(event: nil, now: now, calendar: calendar, locale: locale),
                       "Nothing coming up")
    }

    func testSearchResultIncludesDayTimeTitleCountAndSelected() {
        let event = EventSnapshot(eventIdentifier: "lunch", title: "Lunch with Priya",
                                  start: date(2026, 3, 2, 13, 30), end: date(2026, 3, 2, 14, 30))
        let text = AccessibilityText.searchResult(event: event, calendar: calendar, locale: locale,
                                                  countMessage: "2 events match", isSelected: true)
        XCTAssertEqual(normalize(text), "Monday, March 2, 2026, 1:30 PM – 2:30 PM, Lunch with Priya, 2 events match, selected")
    }

    func testSearchResultAllDay() {
        let start = date(2026, 3, 2)
        let event = EventSnapshot(eventIdentifier: "holiday", title: "Holiday", start: start,
                                  end: date(2026, 3, 3), isAllDay: true)
        let text = AccessibilityText.searchResult(event: event, calendar: calendar, locale: locale,
                                                  countMessage: "1 event matches")
        XCTAssertEqual(text, "Monday, March 2, 2026, All day, Holiday, 1 event matches")
    }

    func testSearchCountMessages() {
        XCTAssertEqual(AccessibilityText.searchCount(totalCount: 0, hasMore: false), "No events match")
        XCTAssertEqual(AccessibilityText.searchCount(totalCount: 1, hasMore: false), "1 event matches")
        XCTAssertEqual(AccessibilityText.searchCount(totalCount: 3, hasMore: false), "3 events match")
        XCTAssertEqual(AccessibilityText.searchCount(totalCount: 55, hasMore: true), "55 events match, More matches")
    }

    func testQuickAddLabelAndHelp() {
        XCTAssertEqual(AccessibilityText.quickAddLabel, "Quick add event")
        XCTAssertTrue(AccessibilityText.quickAddHelp.contains("Dentist Fri 14:00"))
        XCTAssertEqual(AccessibilityText.searchLabel, "Search events")
        XCTAssertFalse(AccessibilityText.searchHelp.isEmpty)
    }

    func testJoinButtonNamesTheEvent() {
        XCTAssertEqual(AccessibilityText.joinButton(providerName: "Zoom", title: "Standup"),
                       "Join Zoom meeting for Standup")
        XCTAssertEqual(AccessibilityText.joinButton(providerName: nil, title: "Standup"),
                       "Join meeting for Standup")
    }

    func testSettingsTabTitleReportsSelection() {
        XCTAssertEqual(AccessibilityText.settingsTabTitle("General", selected: true), "General, selected")
        XCTAssertEqual(AccessibilityText.settingsTabTitle("Appearance", selected: false), "Appearance")
    }

    func testSettingsPopupLabelIncludesCurrentValue() {
        XCTAssertEqual(AccessibilityText.settingsPopupLabel("Icon", value: "Outline"), "Icon, Outline")
        XCTAssertEqual(AccessibilityText.settingsPopupLabel("Icon", value: ""), "Icon")
    }

    func testSettingsSwitchValueReadsOnAndOff() {
        XCTAssertEqual(AccessibilityText.settingsSwitchValue(isOn: true), "On")
        XCTAssertEqual(AccessibilityText.settingsSwitchValue(isOn: false), "Off")
    }

    func testSettingsLabelsAreNotEmpty() {
        XCTAssertEqual(AccessibilityText.settingsWindowTitle, "Glance Settings")
        XCTAssertFalse(AccessibilityText.settingsClockPattern.isEmpty)
        XCTAssertFalse(AccessibilityText.settingsWindowTitle.isEmpty)
        XCTAssertEqual(AccessibilityText.settingsWindowClose, "Close")
        XCTAssertEqual(AccessibilityText.settingsWindowMinimize, "Minimize")
        XCTAssertEqual(AccessibilityText.settingsWindowZoom, "Zoom")
    }
}
