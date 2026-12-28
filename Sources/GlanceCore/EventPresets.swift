import Foundation

/// The repeat frequencies Glance can show in the editor.
public enum RepeatFrequency: String, Sendable, Equatable {
    case daily, weekly, monthly, yearly
}

/// A repeat rule: a frequency, an interval and optional weekdays.
///
/// Weekdays use the Calendar weekday numbers: 1 = Sunday ... 7 = Saturday.
/// A weekly rule with weekdays repeats on those days; an empty list repeats
/// on the start date's weekday.
public struct RepeatRuleSpec: Equatable, Sendable {
    public var frequency: RepeatFrequency
    public var interval: Int
    public var weekdays: [Int]

    public init(frequency: RepeatFrequency, interval: Int = 1, weekdays: [Int] = []) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
    }

    /// Whether a RepeatPreset can show this rule without losing information.
    public var isSimple: Bool {
        interval == 1 && weekdays.isEmpty
    }

    /// A short label for the editor, such as "Every 2 Weeks" or "Every Mon, Wed".
    public var summary: String {
        if frequency == .weekly && !weekdays.isEmpty {
            if weekdays == [2, 3, 4, 5, 6] {
                return interval == 1 ? "Every Weekday" : "Every \(interval) Weeks on Weekdays"
            }
            if weekdays == [1, 7] {
                return interval == 1 ? "Every Weekend" : "Every \(interval) Weeks on Weekends"
            }
            let days = weekdays.map(Self.weekdayName).joined(separator: ", ")
            return interval == 1 ? "Every \(days)" : "Every \(interval) Weeks on \(days)"
        }
        let unit: String
        switch frequency {
        case .daily: unit = interval == 1 ? "Day" : "Days"
        case .weekly: unit = interval == 1 ? "Week" : "Weeks"
        case .monthly: unit = interval == 1 ? "Month" : "Months"
        case .yearly: unit = interval == 1 ? "Year" : "Years"
        }
        return interval == 1 ? "Every \(unit)" : "Every \(interval) \(unit)"
    }

    private static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: "Sun"
        case 2: "Mon"
        case 3: "Tue"
        case 4: "Wed"
        case 5: "Thu"
        case 6: "Fri"
        case 7: "Sat"
        default: ""
        }
    }
}

/// Repeat choices in the event editor.
///
/// A custom value keeps an existing rule that does not match a preset. The editor
/// shows it only for an event with such a rule, so a save does not replace it.
public enum RepeatPreset: String, Sendable, Equatable {
    case never
    case daily
    case weekly
    case monthly
    case yearly
    case custom

    /// Presets the user can choose, in menu order.
    public static let choices: [RepeatPreset] = [.never, .daily, .weekly, .monthly, .yearly]

    public var title: String {
        switch self {
        case .never: "Never"
        case .daily: "Every Day"
        case .weekly: "Every Week"
        case .monthly: "Every Month"
        case .yearly: "Every Year"
        case .custom: "Custom (unchanged)"
        }
    }

    /// The rule to save, or nil when there is no simple rule.
    public var rule: RepeatRuleSpec? {
        switch self {
        case .never, .custom: nil
        case .daily: RepeatRuleSpec(frequency: .daily)
        case .weekly: RepeatRuleSpec(frequency: .weekly)
        case .monthly: RepeatRuleSpec(frequency: .monthly)
        case .yearly: RepeatRuleSpec(frequency: .yearly)
        }
    }

    /// Match a simple rule. Any other rule is custom.
    public init(spec: RepeatRuleSpec) {
        guard spec.isSimple else {
            self = .custom
            return
        }
        switch spec.frequency {
        case .daily: self = .daily
        case .weekly: self = .weekly
        case .monthly: self = .monthly
        case .yearly: self = .yearly
        }
    }

    /// Match a simple rule. Any interval other than one is custom.
    public init(frequency: RepeatFrequency, interval: Int) {
        self.init(spec: RepeatRuleSpec(frequency: frequency, interval: interval))
    }
}

/// Alert choices in the event editor.
///
/// A custom value keeps an existing alarm that does not match a preset, such as
/// an absolute date or a different offset, until the user picks another preset.
public enum AlertPreset: String, Sendable, Equatable {
    case none
    case atTime
    case minutes5
    case minutes10
    case minutes15
    case minutes30
    case minutes60
    case dayBefore
    case custom

    /// Presets the user can choose, in menu order.
    public static let choices: [AlertPreset] = [
        .none, .atTime, .minutes5, .minutes10, .minutes15, .minutes30, .minutes60, .dayBefore,
    ]

    public var title: String {
        switch self {
        case .none: "None"
        case .atTime: "At Time of Event"
        case .minutes5: "5 Minutes Before"
        case .minutes10: "10 Minutes Before"
        case .minutes15: "15 Minutes Before"
        case .minutes30: "30 Minutes Before"
        case .minutes60: "1 Hour Before"
        case .dayBefore: "1 Day Before"
        case .custom: "Custom (unchanged)"
        }
    }

    /// Seconds before the event start. Zero means at the start; nil is no alarm.
    public var relativeOffset: TimeInterval? {
        switch self {
        case .none, .custom: nil
        case .atTime: 0
        case .minutes5: -300
        case .minutes10: -600
        case .minutes15: -900
        case .minutes30: -1800
        case .minutes60: -3600
        case .dayBefore: -86400
        }
    }

    /// Match a relative offset. Any other offset is custom.
    public init?(offset: TimeInterval) {
        switch offset {
        case 0: self = .atTime
        case -300: self = .minutes5
        case -600: self = .minutes10
        case -900: self = .minutes15
        case -1800: self = .minutes30
        case -3600: self = .minutes60
        case -86400: self = .dayBefore
        default: return nil
        }
    }
}
