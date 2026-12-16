import Foundation

/// A parsed one-line quick-add event, ready to fill an EventDraft.
public struct QuickAddResult: Equatable, Sendable {
    public let title: String
    public let isAllDay: Bool
    public let start: Date
    public let end: Date
    public let repeatPreset: RepeatPreset

    public init(title: String, isAllDay: Bool, start: Date, end: Date, repeatPreset: RepeatPreset = .never) {
        self.title = title
        self.isAllDay = isAllDay
        self.start = start
        self.end = end
        self.repeatPreset = repeatPreset
    }
}

/// Why a quick-add line cannot become an event. The message is shown inline.
public enum QuickAddError: Error, Equatable, LocalizedError {
    case emptyTitle
    case invalidTime
    case endBeforeStart
    case allDayWithTime
    case durationWithoutStart
    case multipleEnds
    case multipleDays
    case multipleTimes
    case invalidDuration
    case unsupportedRepeat
    case relativeConflict
    case invalidRelativeTime

    public var errorDescription: String? {
        switch self {
        case .emptyTitle: "Add a title."
        case .invalidTime: "That time doesn’t look right."
        case .endBeforeStart: "The end time must be after the start time."
        case .allDayWithTime: "Use all day or a time, not both."
        case .durationWithoutStart: "Add a start time for a duration."
        case .multipleEnds: "Use an end time or a duration, not both."
        case .multipleDays: "Use one day."
        case .multipleTimes: "Use one time or a start-end range."
        case .invalidDuration: "Use a positive duration."
        case .unsupportedRepeat: "That repeat isn’t supported."
        case .relativeConflict: "Use in N minutes alone, not with a day or clock time."
        case .invalidRelativeTime: "Use a positive number of minutes or hours."
        }
    }
}

public enum QuickAddParser {
    /// Parse text using selectedDay when it names no day.
    ///
    /// Supported days: today, tomorrow, weekday names (Fri, Friday), and
    /// next <weekday>.
    /// Supported times: 24-hour (14:00, 9:30), 12-hour (2pm, 2:30pm),
    /// ranges (9:30-10:00, 9:30 to 10:00), and durations (for 30 minutes,
    /// for 1h).
    /// all day, or no time at all, makes an all-day event.
    /// With a start time and no end or duration, the event lasts one hour.
    /// Bare weekday names use the first such weekday on or after now;
    /// next <weekday> uses the first one strictly after now.
    public static func parse(
        _ text: String, selectedDay: DayKey, now: Date, calendar: Calendar
    ) throws -> QuickAddResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map { Token(String($0)) }
        guard !tokens.isEmpty else { throw QuickAddError.emptyTitle }

        let today = DayKey(date: now, calendar: calendar)
        var chosenDay: DayKey?
        var allDayWord = false
        var startMinutes: Int?
        var endMinutes: Int?
        var durationMinutes: Double?
        var repeatPreset: RepeatPreset = .never
        var relativeMinutes: Int?

        func consumePreposition(_ word: String, before index: Int) {
            var j = index - 1
            while j >= 0, tokens[j].consumed { j -= 1 }
            if j >= 0, !tokens[j].consumed, tokens[j].clean == word { tokens[j].consumed = true }
        }

        // 1. Repeat words.
        var i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean
            var preset: RepeatPreset?
            var used = 0
            switch c {
            case "daily": preset = .daily; used = 1
            case "weekly": preset = .weekly; used = 1
            case "monthly": preset = .monthly; used = 1
            case "yearly", "annually": preset = .yearly; used = 1
            case "weekdays", "weekday": throw QuickAddError.unsupportedRepeat
            case "every":
                guard i + 1 < tokens.count, !tokens[i + 1].consumed else { throw QuickAddError.unsupportedRepeat }
                switch tokens[i + 1].clean {
                case "day": preset = .daily; used = 2
                case "week": preset = .weekly; used = 2
                case "month": preset = .monthly; used = 2
                case "year": preset = .yearly; used = 2
                default: throw QuickAddError.unsupportedRepeat
                }
            default: break
            }
            if let preset {
                if repeatPreset != .never { throw QuickAddError.unsupportedRepeat }
                repeatPreset = preset
                for k in 0..<used { tokens[i + k].consumed = true }
                i += used
                continue
            }
            i += 1
        }

        // 2. Day words.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean
            if c == "today" || c == "tomorrow" {
                if chosenDay != nil { throw QuickAddError.multipleDays }
                chosenDay = c == "today" ? today : today.adding(days: 1)
                tokens[i].consumed = true
                consumePreposition("on", before: i)
            } else if c == "next", i + 1 < tokens.count, !tokens[i + 1].consumed,
                      let weekday = Self.weekdayNumber(tokens[i + 1].clean) {
                if chosenDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today.adding(days: Self.weekdayDelta(from: today, to: weekday, strictlyAfter: true))
                tokens[i].consumed = true
                tokens[i + 1].consumed = true
                consumePreposition("on", before: i)
                i += 1
            } else if let weekday = Self.weekdayNumber(c) {
                if chosenDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today.adding(days: Self.weekdayDelta(from: today, to: weekday, strictlyAfter: false))
                tokens[i].consumed = true
                consumePreposition("on", before: i)
            }
            i += 1
        }

        // 2. All-day words.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean
            if c == "all-day" || c == "allday" {
                allDayWord = true
                tokens[i].consumed = true
            } else if c == "all", i + 1 < tokens.count, !tokens[i + 1].consumed,
                      tokens[i + 1].clean == "day" {
                allDayWord = true
                tokens[i].consumed = true
                tokens[i + 1].consumed = true
                i += 1
            }
            i += 1
        }

        // 3. Relative times: in 30 minutes, in 2 hours.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed || tokens[i].clean != "in" { i += 1; continue }
            var value: Int?
            var used = 0
            if i + 2 < tokens.count, !tokens[i + 1].consumed, !tokens[i + 2].consumed {
                let first = tokens[i + 1].clean
                if first.allSatisfy({ $0.isNumber || $0 == "." }), let number = Double(first),
                   let multiplier = Self.unitMinutes(tokens[i + 2].clean) {
                    guard number > 0, number.rounded() == number else { throw QuickAddError.invalidRelativeTime }
                    let minutes = number * multiplier
                    guard minutes >= 1, minutes.rounded() == minutes else { throw QuickAddError.invalidRelativeTime }
                    value = Int(minutes)
                    used = 3
                }
            }
            if value == nil, i + 1 < tokens.count, !tokens[i + 1].consumed,
               let (number, unit) = Self.splitNumberUnit(tokens[i + 1].clean),
               let multiplier = Self.unitMinutes(unit) {
                guard number > 0, number.rounded() == number else { throw QuickAddError.invalidRelativeTime }
                let minutes = number * multiplier
                guard minutes >= 1, minutes.rounded() == minutes else { throw QuickAddError.invalidRelativeTime }
                value = Int(minutes)
                used = 2
            }
            if let value {
                if relativeMinutes != nil { throw QuickAddError.relativeConflict }
                relativeMinutes = value
                for k in 0..<used { tokens[i + k].consumed = true }
                i += used
                continue
            }
            i += 1
        }

        // 4. Durations: for 30 minutes, for 30m, for 1h.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed || tokens[i].clean != "for" { i += 1; continue }
            var value: Double?
            var used = 0
            if i + 1 < tokens.count, !tokens[i + 1].consumed {
                let first = tokens[i + 1].clean
                if let (number, unit) = Self.splitNumberUnit(first), let multiplier = Self.unitMinutes(unit) {
                    value = number * multiplier
                    used = 2
                } else if let number = Self.parseNumber(first), i + 2 < tokens.count, !tokens[i + 2].consumed,
                          let multiplier = Self.unitMinutes(tokens[i + 2].clean) {
                    value = number * multiplier
                    used = 3
                }
            }
            if let value {
                if durationMinutes != nil { throw QuickAddError.invalidDuration }
                guard value.isFinite, value > 0 else { throw QuickAddError.invalidDuration }
                durationMinutes = value
                for k in 0..<used { tokens[i + k].consumed = true }
                i += used
                continue
            }
            i += 1
        }

        // 4. Times and ranges.
        func rangeEnd(after index: Int) throws -> (separator: Int, end: Int, minutes: Int)? {
            var j = index + 1
            while j < tokens.count, tokens[j].consumed { j += 1 }
            guard j < tokens.count else { return nil }
            let separator = tokens[j].clean
            guard separator == "-" || separator == "–" || separator == "—" || separator == "to" else { return nil }
            var k = j + 1
            while k < tokens.count, tokens[k].consumed { k += 1 }
            guard k < tokens.count else { return nil }
            switch Self.parseTime(tokens[k].clean) {
            case .valid(let minutes): return (j, k, minutes)
            case .invalid: throw QuickAddError.invalidTime
            case .none: return nil
            }
        }

        i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean
            if let (left, right) = Self.joinedRange(c) {
                guard case .valid(let start) = Self.parseTime(left),
                      case .valid(let end) = Self.parseTime(right) else {
                    throw QuickAddError.invalidTime
                }
                if startMinutes != nil { throw QuickAddError.multipleTimes }
                startMinutes = start
                endMinutes = end
                tokens[i].consumed = true
                consumePreposition("at", before: i)
                i += 1
                continue
            }
            switch Self.parseTime(c) {
            case .invalid:
                throw QuickAddError.invalidTime
            case .valid(let start):
                if let range = try rangeEnd(after: i) {
                    if startMinutes != nil { throw QuickAddError.multipleTimes }
                    startMinutes = start
                    endMinutes = range.minutes
                    tokens[i].consumed = true
                    tokens[range.separator].consumed = true
                    tokens[range.end].consumed = true
                    consumePreposition("at", before: i)
                    i = range.end + 1
                    continue
                }
                if startMinutes != nil { throw QuickAddError.multipleTimes }
                startMinutes = start
                tokens[i].consumed = true
                consumePreposition("at", before: i)
            case .none:
                break
            }
            i += 1
        }

        // Validation and result.
        if allDayWord && (startMinutes != nil || endMinutes != nil || durationMinutes != nil || relativeMinutes != nil) {
            throw QuickAddError.allDayWithTime
        }
        if relativeMinutes != nil && (chosenDay != nil || startMinutes != nil || endMinutes != nil) {
            throw QuickAddError.relativeConflict
        }
        if endMinutes != nil && durationMinutes != nil { throw QuickAddError.multipleEnds }
        if durationMinutes != nil && startMinutes == nil && relativeMinutes == nil { throw QuickAddError.durationWithoutStart }

        let title = tokens.filter { !$0.consumed }.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—,;:")))
        guard !title.isEmpty else { throw QuickAddError.emptyTitle }

        let day = chosenDay ?? selectedDay
        let dayStart = day.startDate(in: calendar)

        func timeOnDay(_ minutes: Int) -> Date {
            let comps = DateComponents(year: day.year, month: day.month, day: day.day,
                                       hour: minutes / 60, minute: minutes % 60)
            return calendar.date(from: comps) ?? dayStart.addingTimeInterval(Double(minutes * 60))
        }

        if let relativeMinutes {
            let raw = now.addingTimeInterval(Double(relativeMinutes) * 60)
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: raw)
            let start = calendar.date(from: comps) ?? raw
            let end = durationMinutes.map { start.addingTimeInterval($0 * 60) } ?? start.addingTimeInterval(3_600)
            return QuickAddResult(title: title, isAllDay: false, start: start, end: end, repeatPreset: repeatPreset)
        }

        guard let startMinutes else {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
                ?? dayStart.addingTimeInterval(86_400)
            return QuickAddResult(title: title, isAllDay: true, start: dayStart,
                                  end: nextDay.addingTimeInterval(-1), repeatPreset: repeatPreset)
        }

        let start = timeOnDay(startMinutes)
        let end: Date
        if let endMinutes {
            if endMinutes <= startMinutes { throw QuickAddError.endBeforeStart }
            end = timeOnDay(endMinutes)
        } else if let durationMinutes {
            end = start.addingTimeInterval(durationMinutes * 60)
        } else {
            end = start.addingTimeInterval(3_600)
        }
        return QuickAddResult(title: title, isAllDay: false, start: start, end: end, repeatPreset: repeatPreset)
    }

    // MARK: Lexing helpers

    private struct Token {
        let text: String
        let clean: String
        var consumed = false

        init(_ text: String) {
            self.text = text
            self.clean = text
                .trimmingCharacters(in: CharacterSet(charactersIn: ",.;!?()[]"))
                .lowercased()
        }
    }

    private enum TimeParse {
        case valid(Int)
        case invalid
        case none
    }

    private static func parseTime(_ clean: String) -> TimeParse {
        if clean == "noon" { return .valid(12 * 60) }
        if clean == "midnight" { return .valid(0) }
        if clean.contains(":") {
            let parts = clean.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return .none }
            let hourPart = String(parts[0])
            var minutePart = String(parts[1])
            var suffix: String?
            if minutePart.hasSuffix("am") {
                suffix = "am"
                minutePart = String(minutePart.dropLast(2))
            } else if minutePart.hasSuffix("pm") {
                suffix = "pm"
                minutePart = String(minutePart.dropLast(2))
            }
            guard !hourPart.isEmpty, !minutePart.isEmpty,
                  hourPart.allSatisfy(\.isNumber), minutePart.allSatisfy(\.isNumber) else { return .none }
            guard hourPart.count <= 2, minutePart.count == 2,
                  let hour = Int(hourPart), let minute = Int(minutePart) else { return .invalid }
            if let suffix {
                guard (1...12).contains(hour), (0...59).contains(minute) else { return .invalid }
                let hour24 = (hour % 12) + (suffix == "pm" ? 12 : 0)
                return .valid(hour24 * 60 + minute)
            }
            guard (0...23).contains(hour), (0...59).contains(minute) else { return .invalid }
            return .valid(hour * 60 + minute)
        }
        var body = clean
        var suffix: String?
        if body.hasSuffix("am") {
            suffix = "am"
            body = String(body.dropLast(2))
        } else if body.hasSuffix("pm") {
            suffix = "pm"
            body = String(body.dropLast(2))
        }
        if let suffix {
            guard !body.isEmpty, body.allSatisfy(\.isNumber) else { return .none }
            guard body.count <= 2, let hour = Int(body), (1...12).contains(hour) else { return .invalid }
            let hour24 = (hour % 12) + (suffix == "pm" ? 12 : 0)
            return .valid(hour24 * 60)
        }
        return .none
    }

    private static func joinedRange(_ clean: String) -> (String, String)? {
        for separator: Character in ["-", "–", "—"] {
            guard let index = clean.firstIndex(of: separator) else { continue }
            let left = String(clean[..<index])
            let right = String(clean[clean.index(after: index)...])
            guard !left.isEmpty, !right.isEmpty else { continue }
            let leftParse = parseTime(left)
            let rightParse = parseTime(right)
            if case .none = leftParse, case .none = rightParse { continue }
            return (left, right)
        }
        return nil
    }

    private static func weekdayNumber(_ clean: String) -> Int? {
        switch clean {
        case "sun", "sunday": return 1
        case "mon", "monday": return 2
        case "tue", "tues", "tuesday": return 3
        case "wed", "wednesday": return 4
        case "thu", "thur", "thurs", "thursday": return 5
        case "fri", "friday": return 6
        case "sat", "saturday": return 7
        default: return nil
        }
    }

    /// Days to add to today to reach weekday (1 = Sunday ... 7 = Saturday).
    private static func weekdayDelta(from today: DayKey, to weekday: Int, strictlyAfter: Bool) -> Int {
        var delta = (weekday - today.weekday + 7) % 7
        if strictlyAfter && delta == 0 { delta = 7 }
        return delta
    }

    private static func parseNumber(_ clean: String) -> Double? {
        guard !clean.isEmpty, clean.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return Double(clean)
    }

    private static func splitNumberUnit(_ clean: String) -> (Double, String)? {
        var index = clean.startIndex
        while index < clean.endIndex, clean[index].isNumber || clean[index] == "." {
            index = clean.index(after: index)
        }
        guard index > clean.startIndex, index < clean.endIndex else { return nil }
        let number = String(clean[..<index])
        let unit = String(clean[index...])
        guard let value = Double(number) else { return nil }
        return (value, unit)
    }

    private static func unitMinutes(_ unit: String) -> Double? {
        switch unit.lowercased() {
        case "m", "min", "mins", "minute", "minutes": return 1
        case "h", "hr", "hrs", "hour", "hours": return 60
        default: return nil
        }
    }
}
