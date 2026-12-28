import XCTest
@testable import GlanceCore

final class EventPresetTests: XCTestCase {
    func testRepeatChoicesAreTheFivePresets() {
        XCTAssertEqual(RepeatPreset.choices, [.never, .daily, .weekly, .monthly, .yearly])
        XCTAssertNil(RepeatPreset.never.rule)
        XCTAssertEqual(RepeatPreset.daily.rule, RepeatRuleSpec(frequency: .daily, interval: 1))
        XCTAssertEqual(RepeatPreset.weekly.rule, RepeatRuleSpec(frequency: .weekly, interval: 1))
        XCTAssertEqual(RepeatPreset.monthly.rule, RepeatRuleSpec(frequency: .monthly, interval: 1))
        XCTAssertEqual(RepeatPreset.yearly.rule, RepeatRuleSpec(frequency: .yearly, interval: 1))
    }

    func testRepeatPresetMatchesSimpleRulesOnly() {
        XCTAssertEqual(RepeatPreset(frequency: .daily, interval: 1), .daily)
        XCTAssertEqual(RepeatPreset(frequency: .weekly, interval: 1), .weekly)
        XCTAssertEqual(RepeatPreset(frequency: .monthly, interval: 1), .monthly)
        XCTAssertEqual(RepeatPreset(frequency: .yearly, interval: 1), .yearly)
        XCTAssertEqual(RepeatPreset(frequency: .weekly, interval: 2), .custom)
    }

    func testRepeatTitles() {
        XCTAssertEqual(RepeatPreset.never.title, "Never")
        XCTAssertEqual(RepeatPreset.yearly.title, "Every Year")
        XCTAssertEqual(RepeatPreset.custom.title, "Custom (unchanged)")
    }

    func testAlertChoicesAndOffsets() {
        XCTAssertEqual(AlertPreset.choices, [.none, .atTime, .minutes5, .minutes10, .minutes15, .minutes30, .minutes60, .dayBefore])
        XCTAssertNil(AlertPreset.none.relativeOffset)
        XCTAssertEqual(AlertPreset.atTime.relativeOffset, 0)
        XCTAssertEqual(AlertPreset.minutes5.relativeOffset, -300)
        XCTAssertEqual(AlertPreset.minutes10.relativeOffset, -600)
        XCTAssertEqual(AlertPreset.minutes15.relativeOffset, -900)
        XCTAssertEqual(AlertPreset.minutes30.relativeOffset, -1800)
        XCTAssertEqual(AlertPreset.minutes60.relativeOffset, -3600)
        XCTAssertEqual(AlertPreset.dayBefore.relativeOffset, -86400)
    }

    func testAlertPresetMatchesRelativeOffsetsOnly() {
        XCTAssertEqual(AlertPreset(offset: 0), AlertPreset.atTime)
        XCTAssertEqual(AlertPreset(offset: -300), AlertPreset.minutes5)
        XCTAssertEqual(AlertPreset(offset: -600), AlertPreset.minutes10)
        XCTAssertEqual(AlertPreset(offset: -900), AlertPreset.minutes15)
        XCTAssertEqual(AlertPreset(offset: -1800), AlertPreset.minutes30)
        XCTAssertEqual(AlertPreset(offset: -3600), AlertPreset.minutes60)
        XCTAssertEqual(AlertPreset(offset: -86400), AlertPreset.dayBefore)
        XCTAssertNil(AlertPreset(offset: -42))
    }

    func testEventDraftPresetsDefaultToNone() {
        let d = EventDraft(start: Date(), end: Date(), calendarID: "c")
        XCTAssertEqual(d.repeatPreset, .never)
        XCTAssertEqual(d.alertPreset, .none)
        XCTAssertNil(d.customRepeatRule)
    }

    func testRepeatRuleSpecNormalizesWeekdaysAndSummaries() {
        let rule = RepeatRuleSpec(frequency: .weekly, interval: 1, weekdays: [4, 2, 4])
        XCTAssertEqual(rule.weekdays, [2, 4])
        XCTAssertEqual(rule.summary, "Every Mon, Wed")
        XCTAssertFalse(rule.isSimple)

        XCTAssertEqual(RepeatRuleSpec(frequency: .weekly, weekdays: [2, 3, 4, 5, 6]).summary, "Every Weekday")
        XCTAssertEqual(RepeatRuleSpec(frequency: .weekly, weekdays: [1, 7]).summary, "Every Weekend")
        XCTAssertEqual(RepeatRuleSpec(frequency: .weekly, interval: 2).summary, "Every 2 Weeks")
        XCTAssertEqual(RepeatRuleSpec(frequency: .weekly, interval: 2, weekdays: [2, 4]).summary,
                       "Every 2 Weeks on Mon, Wed")
        XCTAssertEqual(RepeatRuleSpec(frequency: .daily, interval: 1).summary, "Every Day")
        XCTAssertEqual(RepeatRuleSpec(frequency: .daily, interval: 3).summary, "Every 3 Days")
    }

    func testRepeatPresetFromSpec() {
        XCTAssertEqual(RepeatPreset(spec: RepeatRuleSpec(frequency: .daily)), .daily)
        XCTAssertEqual(RepeatPreset(spec: RepeatRuleSpec(frequency: .yearly)), .yearly)
        XCTAssertEqual(RepeatPreset(spec: RepeatRuleSpec(frequency: .weekly, weekdays: [2])), .custom)
        XCTAssertEqual(RepeatPreset(spec: RepeatRuleSpec(frequency: .weekly, interval: 2)), .custom)
    }
}
