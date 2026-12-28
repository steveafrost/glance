import Foundation

/// A parsed one-line quick-add event, ready to fill an EventDraft.
public struct QuickAddResult: Equatable, Sendable {
    public let title: String
    public let isAllDay: Bool
    public let start: Date
    public let end: Date
    public let repeatPreset: RepeatPreset
    /// The exact repeat rule when it is richer than a preset.
    public let repeatRule: RepeatRuleSpec?
    /// A calendar named in the line, such as "#Work" or "in Work".
    public let calendarName: String?

    public init(title: String, isAllDay: Bool, start: Date, end: Date,
                repeatPreset: RepeatPreset = .never, repeatRule: RepeatRuleSpec? = nil,
                calendarName: String? = nil) {
        self.title = title
        self.isAllDay = isAllDay
        self.start = start
        self.end = end
        self.repeatPreset = repeatPreset
        self.repeatRule = repeatRule
        self.calendarName = calendarName
    }
}

/// Why a quick-add line cannot become an event. The message is shown inline.
public enum QuickAddError: Error, Equatable, LocalizedError {
    case emptyTitle
    case invalidTime
    case invalidDate
    case ambiguousTime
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
        case .invalidDate: "That date doesn’t look right."
        case .ambiguousTime: "Add am/pm, or use 24-hour time like 15:00."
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
    /// Supported days: today, tomorrow, the day after tomorrow, weekday names
    /// (Fri, Friday), next <weekday>, this <weekday>, month names (Dec 25,
    /// 25 December), numeric dates (2026-12-25, 12/25) and in N days/weeks.
    /// Supported times: 24-hour (14:00, 9:30), 12-hour (2pm, 2 pm, 2:30 p.m.),
    /// noon, midday, midnight, ranges (9:30-10:00, 9-10am, 9:30 to 10:00,
    /// from 9 to 10am), durations (for 30 minutes, for 1h, for an hour) and
    /// relative starts (in 30 minutes, in an hour, in 2 hours).
    /// all day, or no time at all, makes an all-day event.
    /// With a start time and no end or duration, the event lasts one hour.
    /// Bare weekday names use the first such weekday on or after now;
    /// next <weekday> uses the first one strictly after now.
    /// A calendar name can follow # or "in", when it matches a name in
    /// calendarNames.
    public static func parse(
        _ text: String, selectedDay: DayKey, now: Date, calendar: Calendar,
        calendarNames: [String] = []
    ) throws -> QuickAddResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map { Token(String($0)) }
        guard !tokens.isEmpty else { throw QuickAddError.emptyTitle }
        Self.mergeMeridiemTokens(&tokens)
        Self.mergeNoonTokens(&tokens)

        let today = DayKey(date: now, calendar: calendar)
        var chosenDay: DayKey?
        var chosenDayIsExplicitDate = false
        var relativeDay: DayKey?
        var allDayWord = false
        var startMinutes: Int?
        var endMinutes: Int?
        var durationMinutes: Double?
        var repeatSpec: RepeatRuleSpec?
        var relativeMinutes: Int?
        var calendarName: String?
        var periodDefaultMinutes: Int?

        func consumePreposition(_ word: String, before index: Int) {
            var j = index - 1
            while j >= 0, tokens[j].consumed { j -= 1 }
            if j >= 0, !tokens[j].consumed, tokens[j].clean == word { tokens[j].consumed = true }
        }

        func precedingWord(before index: Int) -> String? {
            var j = index - 1
            while j >= 0, tokens[j].consumed { j -= 1 }
            guard j >= 0, !tokens[j].consumed else { return nil }
            return tokens[j].clean
        }

        // MARK: Repeats

        func weekdayList(from start: Int) -> (days: [Int], used: Int)? {
            guard start < tokens.count, !tokens[start].consumed,
                  let first = Self.weekdayNumber(tokens[start].clean) else { return nil }
            var days = [first]
            var j = start + 1
            while j < tokens.count {
                if tokens[j].consumed { break }
                if tokens[j].clean == "and" {
                    guard j + 1 < tokens.count, !tokens[j + 1].consumed,
                          let weekday = Self.weekdayNumber(tokens[j + 1].clean) else { break }
                    if !days.contains(weekday) { days.append(weekday) }
                    j += 2
                } else if let weekday = Self.weekdayNumber(tokens[j].clean) {
                    if !days.contains(weekday) { days.append(weekday) }
                    j += 1
                } else {
                    break
                }
            }
            return (days, j - start)
        }

        func parseEveryRepeat(at index: Int) throws -> (spec: RepeatRuleSpec, used: Int) {
            guard index + 1 < tokens.count, !tokens[index + 1].consumed else {
                throw QuickAddError.unsupportedRepeat
            }
            let next = tokens[index + 1].clean
            if next == "weekday" || next == "weekdays" {
                return (RepeatRuleSpec(frequency: .weekly, weekdays: [2, 3, 4, 5, 6]), 2)
            }
            if next == "weekend" || next == "weekends" {
                return (RepeatRuleSpec(frequency: .weekly, weekdays: [1, 7]), 2)
            }
            if next == "other" {
                guard index + 2 < tokens.count, !tokens[index + 2].consumed else {
                    throw QuickAddError.unsupportedRepeat
                }
                let third = tokens[index + 2].clean
                if let weekday = Self.weekdayNumber(third) {
                    return (RepeatRuleSpec(frequency: .weekly, interval: 2, weekdays: [weekday]), 3)
                }
                if let frequency = Self.repeatUnit(third) {
                    return (RepeatRuleSpec(frequency: frequency, interval: 2), 3)
                }
                throw QuickAddError.unsupportedRepeat
            }
            if let count = Self.wordNumber(next), count >= 1, count <= 99,
               index + 2 < tokens.count, !tokens[index + 2].consumed,
               let frequency = Self.repeatUnit(tokens[index + 2].clean) {
                return (RepeatRuleSpec(frequency: frequency, interval: count), 3)
            }
            if let weekdays = weekdayList(from: index + 1) {
                return (RepeatRuleSpec(frequency: .weekly, weekdays: weekdays.days), 1 + weekdays.used)
            }
            if let frequency = Self.repeatUnit(next) {
                return (RepeatRuleSpec(frequency: frequency), 2)
            }
            throw QuickAddError.unsupportedRepeat
        }

        // 1. Repeat words.
        var i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean
            var found: (spec: RepeatRuleSpec, used: Int)?
            switch c {
            case "daily": found = (RepeatRuleSpec(frequency: .daily), 1)
            case "weekly": found = (RepeatRuleSpec(frequency: .weekly), 1)
            case "monthly": found = (RepeatRuleSpec(frequency: .monthly), 1)
            case "yearly", "annually": found = (RepeatRuleSpec(frequency: .yearly), 1)
            case "weekdays":
                found = (RepeatRuleSpec(frequency: .weekly, weekdays: [2, 3, 4, 5, 6]), 1)
            case "biweekly", "bi-weekly", "fortnightly":
                found = (RepeatRuleSpec(frequency: .weekly, interval: 2), 1)
            case "every":
                found = try parseEveryRepeat(at: i)
            default:
                break
            }
            if let found {
                if repeatSpec != nil { throw QuickAddError.unsupportedRepeat }
                repeatSpec = found.spec
                for k in 0..<found.used { tokens[i + k].consumed = true }
                i += found.used
                continue
            }
            i += 1
        }

        // MARK: Dates

        func parseDateToken(at index: Int) throws -> (day: DayKey, used: Int)? {
            let c = tokens[index].clean
            if let numeric = Self.numericDateParts(c) {
                if let year = numeric.year {
                    guard let key = Self.validDay(year: year, month: numeric.month, day: numeric.day,
                                                  calendar: calendar) else {
                        throw QuickAddError.invalidDate
                    }
                    return (key, 1)
                }
                let key = try Self.resolveDay(month: numeric.month, day: numeric.day, year: nil,
                                              today: today, selectedYear: selectedDay.year, calendar: calendar)
                return (key, 1)
            }
            if let month = Self.monthNumber(c) {
                var j = index + 1
                var used = 1
                if j < tokens.count, !tokens[j].consumed, tokens[j].clean == "the" {
                    j += 1
                    used += 1
                }
                if j < tokens.count, !tokens[j].consumed, let dayNumber = Self.dayNumber(tokens[j].clean) {
                    var total = used + 1
                    var year: Int?
                    if j + 1 < tokens.count, !tokens[j + 1].consumed,
                       let y = Self.yearNumber(tokens[j + 1].clean) {
                        year = y
                        total += 1
                    }
                    let key = try Self.resolveDay(month: month, day: dayNumber, year: year,
                                                  today: today, selectedYear: selectedDay.year, calendar: calendar)
                    return (key, total)
                }
            }
            if let dayNumber = Self.dayNumber(c), index + 1 < tokens.count {
                var j = index + 1
                var used = 1
                if !tokens[j].consumed, tokens[j].clean == "of" {
                    j += 1
                    used += 1
                }
                if j < tokens.count, !tokens[j].consumed, let month = Self.monthNumber(tokens[j].clean) {
                    var total = used + 1
                    var year: Int?
                    if j + 1 < tokens.count, !tokens[j + 1].consumed,
                       let y = Self.yearNumber(tokens[j + 1].clean) {
                        year = y
                        total += 1
                    }
                    let key = try Self.resolveDay(month: month, day: dayNumber, year: year,
                                                  today: today, selectedYear: selectedDay.year, calendar: calendar)
                    return (key, total)
                }
            }
            return nil
        }

        func relativeDayPhrase(at index: Int) -> (day: DayKey, used: Int)? {
            guard tokens[index].clean == "in", index + 1 < tokens.count,
                  !tokens[index + 1].consumed else { return nil }
            let first = tokens[index + 1].clean
            guard let count = Self.wordNumber(first), count > 0, count <= 366 else { return nil }
            let unitIndex = index + 2
            guard unitIndex < tokens.count, !tokens[unitIndex].consumed else { return nil }
            switch tokens[unitIndex].clean {
            case "day", "days": return (today.adding(days: count), 3)
            case "week", "weeks": return (today.adding(days: count * 7), 3)
            case "month", "months":
                guard let date = calendar.date(byAdding: .month, value: count,
                                               to: today.startDate(in: calendar)) else { return nil }
                return (DayKey(date: date, calendar: calendar), 3)
            case "year", "years":
                guard let date = calendar.date(byAdding: .year, value: count,
                                               to: today.startDate(in: calendar)) else { return nil }
                return (DayKey(date: date, calendar: calendar), 3)
            default: return nil
            }
        }

        // 2. Day words.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean

            if let date = try parseDateToken(at: i) {
                if relativeDay != nil { throw QuickAddError.multipleDays }
                if let existing = chosenDay, existing != date.day { throw QuickAddError.multipleDays }
                chosenDay = date.day
                chosenDayIsExplicitDate = true
                for k in 0..<date.used { tokens[i + k].consumed = true }
                consumePreposition("on", before: i)
                i += date.used
                continue
            }

            if c == "day", i + 2 < tokens.count, !tokens[i + 1].consumed, !tokens[i + 2].consumed,
               tokens[i + 1].clean == "after", tokens[i + 2].clean == "tomorrow" {
                if chosenDay != nil || relativeDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today.adding(days: 2)
                tokens[i].consumed = true
                tokens[i + 1].consumed = true
                tokens[i + 2].consumed = true
                consumePreposition("the", before: i)
                consumePreposition("on", before: i)
                i += 3
                continue
            }

            if let relative = relativeDayPhrase(at: i) {
                if chosenDay != nil || relativeDay != nil { throw QuickAddError.multipleDays }
                relativeDay = relative.day
                for k in 0..<relative.used { tokens[i + k].consumed = true }
                i += relative.used
                continue
            }

            if c == "today" || c == "tomorrow" {
                if chosenDay != nil || relativeDay != nil { throw QuickAddError.multipleDays }
                chosenDay = c == "today" ? today : today.adding(days: 1)
                tokens[i].consumed = true
                consumePreposition("on", before: i)
                i += 1
                continue
            }

            if c == "tonight" {
                if chosenDay != nil || relativeDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today
                periodDefaultMinutes = 19 * 60
                tokens[i].consumed = true
                i += 1
                continue
            }

            if c == "this", i + 1 < tokens.count, !tokens[i + 1].consumed,
               let period = Self.periodMinutes(tokens[i + 1].clean) {
                periodDefaultMinutes = period
                tokens[i].consumed = true
                tokens[i + 1].consumed = true
                i += 2
                continue
            }

            if let period = Self.periodMinutes(c), chosenDay != nil || relativeDay != nil {
                periodDefaultMinutes = period
                tokens[i].consumed = true
                i += 1
                continue
            }

            if (c == "next" || c == "this"), i + 1 < tokens.count, !tokens[i + 1].consumed,
               let weekday = Self.weekdayNumber(tokens[i + 1].clean) {
                if chosenDay != nil || relativeDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today.adding(days: Self.weekdayDelta(from: today, to: weekday,
                                                                 strictlyAfter: c == "next"))
                tokens[i].consumed = true
                tokens[i + 1].consumed = true
                consumePreposition("on", before: i)
                i += 2
                continue
            }

            if let weekday = Self.weekdayNumber(c) {
                if let existing = chosenDay {
                    guard chosenDayIsExplicitDate, existing.weekday == weekday else {
                        throw QuickAddError.multipleDays
                    }
                    tokens[i].consumed = true
                    consumePreposition("on", before: i)
                    i += 1
                    continue
                }
                if relativeDay != nil { throw QuickAddError.multipleDays }
                chosenDay = today.adding(days: Self.weekdayDelta(from: today, to: weekday, strictlyAfter: false))
                tokens[i].consumed = true
                consumePreposition("on", before: i)
                i += 1
                continue
            }

            i += 1
        }

        // Start a weekday repeat on the next matching selected day.
        if chosenDay == nil, relativeDay == nil, let spec = repeatSpec,
           spec.frequency == .weekly, !spec.weekdays.isEmpty {
            var day = selectedDay
            for _ in 0..<7 {
                if spec.weekdays.contains(day.weekday) {
                    chosenDay = day
                    break
                }
                day = day.adding(days: 1)
            }
        }

        // 3. All-day words.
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

        // 4. Relative times: in 30 minutes, in an hour, in half an hour.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed || tokens[i].clean != "in" { i += 1; continue }
            if let duration = Self.parseDurationAt(tokens, start: i + 1) {
                let minutes = duration.minutes
                guard minutes.isFinite, minutes >= 1, minutes.rounded() == minutes else {
                    throw QuickAddError.invalidRelativeTime
                }
                if relativeMinutes != nil { throw QuickAddError.relativeConflict }
                relativeMinutes = Int(minutes)
                for k in 0..<(1 + duration.used) { tokens[i + k].consumed = true }
                i += 1 + duration.used
                continue
            }
            i += 1
        }

        // 5. Durations: for 30 minutes, for 30m, for 1h, for an hour, for half an hour.
        i = 0
        while i < tokens.count {
            if tokens[i].consumed || tokens[i].clean != "for" { i += 1; continue }
            if let duration = Self.parseDurationAt(tokens, start: i + 1) {
                if durationMinutes != nil { throw QuickAddError.invalidDuration }
                guard duration.minutes.isFinite, duration.minutes > 0 else {
                    throw QuickAddError.invalidDuration
                }
                durationMinutes = duration.minutes
                for k in 0..<(1 + duration.used) { tokens[i + k].consumed = true }
                i += 1 + duration.used
                continue
            }
            i += 1
        }

        // MARK: Times and ranges

        func isTimeishOrInvalid(_ clean: String) -> Bool {
            if Self.bareHour(clean) != nil { return true }
            switch Self.parseTime(clean) {
            case .none: return false
            case .valid, .invalid: return true
            }
        }

        func rangeTail(after index: Int) -> (separator: Int, end: Int)? {
            var j = index + 1
            while j < tokens.count, tokens[j].consumed { j += 1 }
            guard j < tokens.count else { return nil }
            let separator = tokens[j].clean
            guard separator == "-" || separator == "–" || separator == "—" ||
                    separator == "to" || separator == "until" else { return nil }
            var k = j + 1
            while k < tokens.count, tokens[k].consumed { k += 1 }
            guard k < tokens.count, !tokens[k].consumed,
                  isTimeishOrInvalid(tokens[k].clean) else { return nil }
            return (j, k)
        }

        func resolveRange(left: String, right: String, period: Int?) throws -> (start: Int, end: Int) {
            let leftParse = Self.parseTime(left)
            let rightParse = Self.parseTime(right)
            switch (leftParse, rightParse) {
            case (.invalid, _), (_, .invalid):
                throw QuickAddError.invalidTime
            case (.valid(let start), .valid(let end)):
                if end <= start { throw QuickAddError.endBeforeStart }
                return (start, end)
            case (.valid(let start), .none):
                guard let hour = Self.bareHour(right) else { throw QuickAddError.invalidTime }
                guard let end = Self.inferEnd(hour: hour, start: start) else {
                    throw QuickAddError.endBeforeStart
                }
                return (start, end)
            case (.none, .valid(let end)):
                guard let hour = Self.bareHour(left) else { throw QuickAddError.invalidTime }
                guard let start = Self.inferStart(hour: hour, end: end) else {
                    throw QuickAddError.endBeforeStart
                }
                return (start, end)
            case (.none, .none):
                guard let leftHour = Self.bareHour(left), let rightHour = Self.bareHour(right),
                      let period else { throw QuickAddError.ambiguousTime }
                let start = Self.periodHour(leftHour, period: period)
                let end = Self.periodHour(rightHour, period: period)
                if end <= start { throw QuickAddError.endBeforeStart }
                return (start, end)
            }
        }

        i = 0
        while i < tokens.count {
            if tokens[i].consumed { i += 1; continue }
            let c = tokens[i].clean

            if let (left, right) = Self.joinedRange(c) {
                let range = try resolveRange(left: left, right: right, period: periodDefaultMinutes)
                if startMinutes != nil { throw QuickAddError.multipleTimes }
                startMinutes = range.start
                endMinutes = range.end
                tokens[i].consumed = true
                consumePreposition("at", before: i)
                consumePreposition("from", before: i)
                i += 1
                continue
            }

            let parsed = Self.parseTime(c)
            switch parsed {
            case .invalid:
                throw QuickAddError.invalidTime
            case .valid(let start):
                if let tail = rangeTail(after: i) {
                    let range = try resolveRange(left: c, right: tokens[tail.end].clean,
                                                 period: periodDefaultMinutes)
                    if startMinutes != nil { throw QuickAddError.multipleTimes }
                    startMinutes = range.start
                    endMinutes = range.end
                    tokens[i].consumed = true
                    tokens[tail.separator].consumed = true
                    tokens[tail.end].consumed = true
                    consumePreposition("at", before: i)
                    consumePreposition("from", before: i)
                    i = tail.end + 1
                    continue
                }
                if startMinutes != nil { throw QuickAddError.multipleTimes }
                startMinutes = start
                tokens[i].consumed = true
                consumePreposition("at", before: i)
                consumePreposition("from", before: i)
            case .none:
                if let hour = Self.bareHour(c) {
                    if let tail = rangeTail(after: i) {
                        let range = try resolveRange(left: c, right: tokens[tail.end].clean,
                                                     period: periodDefaultMinutes)
                        if startMinutes != nil { throw QuickAddError.multipleTimes }
                        startMinutes = range.start
                        endMinutes = range.end
                        tokens[i].consumed = true
                        tokens[tail.separator].consumed = true
                        tokens[tail.end].consumed = true
                        consumePreposition("at", before: i)
                        consumePreposition("from", before: i)
                        i = tail.end + 1
                        continue
                    }
                    let previous = precedingWord(before: i)
                    if previous == "at" || previous == "from" {
                        if hour == 12 {
                            if startMinutes != nil { throw QuickAddError.multipleTimes }
                            startMinutes = 12 * 60
                            tokens[i].consumed = true
                            consumePreposition("at", before: i)
                            consumePreposition("from", before: i)
                        } else if hour >= 13 && hour <= 23 {
                            if startMinutes != nil { throw QuickAddError.multipleTimes }
                            startMinutes = hour * 60
                            tokens[i].consumed = true
                            consumePreposition("at", before: i)
                            consumePreposition("from", before: i)
                        } else if hour >= 1 && hour <= 11 {
                            if let period = periodDefaultMinutes {
                                if startMinutes != nil { throw QuickAddError.multipleTimes }
                                startMinutes = Self.periodHour(hour, period: period)
                                tokens[i].consumed = true
                                consumePreposition("at", before: i)
                                consumePreposition("from", before: i)
                            } else {
                                throw QuickAddError.ambiguousTime
                            }
                        } else {
                            throw QuickAddError.invalidTime
                        }
                    }
                } else if let previous = precedingWord(before: i), previous == "at" || previous == "from",
                          c.count <= 2, c.allSatisfy(\.isNumber) {
                    throw QuickAddError.invalidTime
                }
            }
            i += 1
        }

        // MARK: Calendar name

        if !calendarNames.isEmpty {
            let names = calendarNames
                .map { (name: $0, lower: $0.lowercased()) }
                .sorted { $0.lower.split(separator: " ").count > $1.lower.split(separator: " ").count }

            for index in tokens.indices where !tokens[index].consumed {
                let c = tokens[index].clean
                guard c.hasPrefix("#"), c.count > 1 else { continue }
                let candidate = String(c.dropFirst())
                if let match = names.first(where: { $0.lower == candidate }) {
                    calendarName = match.name
                    tokens[index].consumed = true
                }
            }

            if calendarName == nil {
                let inIndices = tokens.indices.filter { !tokens[$0].consumed && tokens[$0].clean == "in" }
                outer: for index in inIndices {
                    for match in names {
                        let parts = match.lower.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                        guard !parts.isEmpty, index + parts.count < tokens.count else { continue }
                        var matches = true
                        for (offset, part) in parts.enumerated() {
                            let j = index + 1 + offset
                            if tokens[j].consumed || tokens[j].clean != part {
                                matches = false
                                break
                            }
                        }
                        if matches {
                            calendarName = match.name
                            tokens[index].consumed = true
                            for offset in 0..<parts.count { tokens[index + 1 + offset].consumed = true }
                            break outer
                        }
                    }
                }
            }
        }

        // MARK: Validation and result

        if startMinutes == nil, !allDayWord, let periodDefaultMinutes {
            startMinutes = periodDefaultMinutes
        }
        if allDayWord && (startMinutes != nil || endMinutes != nil || durationMinutes != nil || relativeMinutes != nil) {
            throw QuickAddError.allDayWithTime
        }
        if relativeMinutes != nil && (chosenDay != nil || relativeDay != nil || startMinutes != nil || endMinutes != nil) {
            throw QuickAddError.relativeConflict
        }
        if endMinutes != nil && durationMinutes != nil { throw QuickAddError.multipleEnds }
        if durationMinutes != nil && startMinutes == nil && relativeMinutes == nil {
            throw QuickAddError.durationWithoutStart
        }

        let title = tokens.filter { !$0.consumed }.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—,;:")))
        guard !title.isEmpty else { throw QuickAddError.emptyTitle }

        let repeatPreset = repeatSpec.map { RepeatPreset(spec: $0) } ?? .never
        let repeatRule = repeatPreset == .custom ? repeatSpec : nil
        let day = relativeDay ?? chosenDay ?? selectedDay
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
            return QuickAddResult(title: title, isAllDay: false, start: start, end: end,
                                  repeatPreset: repeatPreset, repeatRule: repeatRule, calendarName: calendarName)
        }

        guard let startMinutes else {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart)
                ?? dayStart.addingTimeInterval(86_400)
            return QuickAddResult(title: title, isAllDay: true, start: dayStart,
                                  end: nextDay.addingTimeInterval(-1), repeatPreset: repeatPreset,
                                  repeatRule: repeatRule, calendarName: calendarName)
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
        return QuickAddResult(title: title, isAllDay: false, start: start, end: end,
                              repeatPreset: repeatPreset, repeatRule: repeatRule, calendarName: calendarName)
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

    private enum TimeParse: Equatable {
        case valid(Int)
        case invalid
        case none
    }

    /// Join a separate am/pm token with the time before it, so "2 pm" and
    /// "9:30 a.m." parse like "2pm" and "9:30am".
    private static func mergeMeridiemTokens(_ tokens: inout [Token]) {
        var i = 1
        while i < tokens.count {
            if let suffix = meridiemSuffix(tokens[i].clean), isTimeStem(tokens[i - 1].clean) {
                tokens[i - 1] = Token(tokens[i - 1].clean + suffix)
                tokens.remove(at: i)
                continue
            }
            i += 1
        }
    }

    private static func meridiemSuffix(_ clean: String) -> String? {
        switch clean.replacingOccurrences(of: ".", with: "") {
        case "am": return "am"
        case "pm": return "pm"
        default: return nil
        }
    }

    /// "12 noon" and "12 midnight" mean noon and midnight.
    private static func mergeNoonTokens(_ tokens: inout [Token]) {
        var i = 1
        while i < tokens.count {
            if tokens[i - 1].clean == "12",
               tokens[i].clean == "noon" || tokens[i].clean == "midday" || tokens[i].clean == "midnight" {
                tokens[i - 1] = Token(tokens[i].clean)
                tokens.remove(at: i)
                continue
            }
            i += 1
        }
    }

    private static func periodMinutes(_ clean: String) -> Int? {
        switch clean {
        case "morning": return 9 * 60
        case "afternoon": return 14 * 60
        case "evening": return 19 * 60
        case "night": return 20 * 60
        default: return nil
        }
    }

    private static func isTimeStem(_ clean: String) -> Bool {
        guard clean.contains(where: \.isNumber) else { return false }
        return clean.allSatisfy { $0.isNumber || $0 == ":" || $0 == "-" || $0 == "–" || $0 == "—" }
    }

    private static func parseTime(_ clean: String) -> TimeParse {
        let normalized = clean.replacingOccurrences(of: ".", with: "")
        if normalized == "noon" || normalized == "midday" { return .valid(12 * 60) }
        if normalized == "midnight" { return .valid(0) }

        var body = normalized
        var suffix: String?
        if body.hasSuffix("am") {
            suffix = "am"
            body = String(body.dropLast(2))
        } else if body.hasSuffix("pm") {
            suffix = "pm"
            body = String(body.dropLast(2))
        }

        let hasColon = body.contains(":")
        if !hasColon && suffix == nil { return .none }

        var hourPart = body
        var minutePart: String?
        if hasColon {
            let parts = body.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return .none }
            hourPart = String(parts[0])
            minutePart = String(parts[1])
        }
        guard !hourPart.isEmpty, hourPart.allSatisfy(\.isNumber), hourPart.count <= 2,
              let hour = Int(hourPart) else { return .none }
        var minute = 0
        if let minutePart {
            guard minutePart.count == 2, minutePart.allSatisfy(\.isNumber),
                  let value = Int(minutePart), (0...59).contains(value) else { return .invalid }
            minute = value
        }
        if let suffix {
            guard (1...12).contains(hour) else { return .invalid }
            let hour24 = (hour % 12) + (suffix == "pm" ? 12 : 0)
            return .valid(hour24 * 60 + minute)
        }
        guard (0...23).contains(hour) else { return .invalid }
        return .valid(hour * 60 + minute)
    }

    /// An hour without am/pm or a colon, e.g. the "9" in "9-10am".
    private static func bareHour(_ clean: String) -> Int? {
        guard !clean.isEmpty, clean.count <= 2, clean.allSatisfy(\.isNumber),
              let hour = Int(clean), (0...23).contains(hour) else { return nil }
        return hour
    }

    private static func joinedRange(_ clean: String) -> (String, String)? {
        for separator: Character in ["-", "–", "—"] {
            guard let index = clean.firstIndex(of: separator) else { continue }
            let left = String(clean[..<index])
            let right = String(clean[clean.index(after: index)...])
            guard !left.isEmpty, !right.isEmpty else { continue }
            guard isTimeToken(left), isTimeToken(right) else { continue }
            return (left, right)
        }
        return nil
    }

    private static func isTimeToken(_ clean: String) -> Bool {
        if bareHour(clean) != nil { return true }
        switch parseTime(clean) {
        case .none: return false
        case .valid, .invalid: return true
        }
    }

    /// Infer a range start from a bare hour and a known end time.
    private static func inferStart(hour: Int, end: Int) -> Int? {
        let candidates = hourCandidates(hour)
        let valid = candidates.filter { $0 <= end && end - $0 <= 12 * 60 }
        return valid.max()
    }

    /// Infer a range end from a bare hour and a known start time.
    private static func inferEnd(hour: Int, start: Int) -> Int? {
        let candidates = hourCandidates(hour)
        let valid = candidates.filter { $0 > start && $0 - start <= 12 * 60 }
        return valid.min()
    }

    private static func hourCandidates(_ hour: Int) -> [Int] {
        if hour == 0 { return [0] }
        if hour == 12 { return [12 * 60] }
        if hour >= 13 { return [hour * 60] }
        return [hour * 60, (hour + 12) * 60]
    }

    /// A bare hour with a period word: morning hours stay AM; afternoon,
    /// evening, night and tonight hours are PM.
    private static func periodHour(_ hour: Int, period: Int) -> Int {
        if hour == 0 || hour == 12 || hour >= 13 { return hour * 60 }
        return period >= 12 * 60 ? (hour + 12) * 60 : hour * 60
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

    private static func monthNumber(_ clean: String) -> Int? {
        switch clean {
        case "jan", "january": return 1
        case "feb", "february": return 2
        case "mar", "march": return 3
        case "apr", "april": return 4
        case "may": return 5
        case "jun", "june": return 6
        case "jul", "july": return 7
        case "aug", "august": return 8
        case "sep", "sept", "september": return 9
        case "oct", "october": return 10
        case "nov", "november": return 11
        case "dec", "december": return 12
        default: return nil
        }
    }

    private static func dayNumber(_ clean: String) -> Int? {
        var body = clean
        for suffix in ["st", "nd", "rd", "th"] where body.hasSuffix(suffix) {
            body = String(body.dropLast(suffix.count))
            break
        }
        guard !body.isEmpty, body.count <= 2, body.allSatisfy(\.isNumber), let value = Int(body) else {
            return nil
        }
        return value
    }

    private static func yearNumber(_ clean: String) -> Int? {
        guard clean.count == 4, clean.allSatisfy(\.isNumber), let year = Int(clean),
              (1900...2999).contains(year) else { return nil }
        return year
    }

    /// Split ISO dates (2026-12-25) and slash dates (12/25, 25/12/2026).
    private static func numericDateParts(_ clean: String) -> (year: Int?, month: Int, day: Int)? {
        if clean.contains("-") {
            let parts = clean.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, parts[0].count == 4,
                  parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
                  let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
                return nil
            }
            return (year, month, day)
        }
        if clean.contains("/") {
            let parts = clean.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 || parts.count == 3,
                  parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
            let numbers = parts.compactMap(Int.init)
            guard numbers.count == parts.count else { return nil }
            if numbers.count == 3 {
                if numbers[0] >= 1000 { return (numbers[0], numbers[1], numbers[2]) }
                var month = numbers[0]
                var day = numbers[1]
                var year = numbers[2]
                if month > 12 && day <= 12 { swap(&month, &day) }
                if year < 100 { year += 2000 }
                return (year, month, day)
            }
            var month = numbers[0]
            var day = numbers[1]
            if month > 12 && day <= 12 { swap(&month, &day) }
            return (nil, month, day)
        }
        return nil
    }

    private static func validDay(year: Int, month: Int, day: Int, calendar: Calendar) -> DayKey? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let comps = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: comps) else { return nil }
        let got = calendar.dateComponents([.year, .month, .day], from: date)
        guard got.year == year, got.month == month, got.day == day else { return nil }
        return DayKey(year: year, month: month, day: day)
    }

    private static func resolveDay(month: Int, day: Int, year: Int?, today: DayKey,
                                   selectedYear: Int, calendar: Calendar) throws -> DayKey {
        if let year {
            guard let key = validDay(year: year, month: month, day: day, calendar: calendar) else {
                throw QuickAddError.invalidDate
            }
            return key
        }
        var candidateYear = selectedYear
        for _ in 0..<12 {
            if let key = validDay(year: candidateYear, month: month, day: day, calendar: calendar),
               key >= today {
                return key
            }
            candidateYear += 1
        }
        throw QuickAddError.invalidDate
    }

    private static func parseNumber(_ clean: String) -> Double? {
        guard !clean.isEmpty, clean.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return Double(clean)
    }

    private static func wordNumber(_ clean: String) -> Int? {
        switch clean {
        case "a", "an", "one": return 1
        case "two": return 2
        case "three": return 3
        case "four": return 4
        case "five": return 5
        case "six": return 6
        case "seven": return 7
        case "eight": return 8
        case "nine": return 9
        case "ten": return 10
        case "eleven": return 11
        case "twelve": return 12
        default: return parseNumber(clean).flatMap { $0.rounded() == $0 ? Int($0) : nil }
        }
    }

    private static func quantityNumber(_ clean: String) -> Double? {
        if let number = parseNumber(clean) { return number }
        if let word = wordNumber(clean) { return Double(word) }
        return nil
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

    private static func repeatUnit(_ clean: String) -> RepeatFrequency? {
        switch clean {
        case "day", "days": return .daily
        case "week", "weeks": return .weekly
        case "month", "months": return .monthly
        case "year", "years": return .yearly
        default: return nil
        }
    }

    /// A duration starting at tokens[start]: 30m, 1.5h, 30 minutes, an hour,
    /// half an hour. Returns minutes and the number of tokens used.
    private static func parseDurationAt(_ tokens: [Token], start: Int) -> (minutes: Double, used: Int)? {
        guard start < tokens.count, !tokens[start].consumed else { return nil }
        let first = tokens[start].clean
        if first == "half" {
            var j = start + 1
            var used = 1
            if j < tokens.count, !tokens[j].consumed, tokens[j].clean == "a" || tokens[j].clean == "an" {
                j += 1
                used += 1
            }
            guard j < tokens.count, !tokens[j].consumed,
                  let multiplier = unitMinutes(tokens[j].clean) else { return nil }
            return (0.5 * multiplier, used + 1)
        }
        if let (number, unit) = splitNumberUnit(first), let multiplier = unitMinutes(unit) {
            return (number * multiplier, 1)
        }
        if let number = quantityNumber(first) {
            guard start + 1 < tokens.count, !tokens[start + 1].consumed,
                  let multiplier = unitMinutes(tokens[start + 1].clean) else { return nil }
            return (number * multiplier, 2)
        }
        return nil
    }
}
