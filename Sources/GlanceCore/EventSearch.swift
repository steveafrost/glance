import Foundation

/// Search matching, sorting and window rules for the popover search field.
public enum EventSearch {
    public static let limit = 50

    public struct Result: Equatable, Sendable {
        public var events: [EventSnapshot]
        public var totalCount: Int
        public var hasMore: Bool { totalCount > events.count }

        public init(events: [EventSnapshot], totalCount: Int) {
            self.events = events
            self.totalCount = totalCount
        }
    }

    /// Case-, diacritic- and width-insensitive text with whitespace collapsed.
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: Locale(identifier: "en_US_POSIX"))
        return folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Query words after normalization. A blank query returns no terms.
    public static func terms(in query: String) -> [String] {
        let normalized = normalize(query)
        guard !normalized.isEmpty else { return [] }
        return normalized.split(separator: " ").map(String.init)
    }

    public static func isBlank(_ query: String) -> Bool {
        terms(in: query).isEmpty
    }

    public static func matches(_ event: EventSnapshot, terms: [String]) -> Bool {
        guard !terms.isEmpty else { return false }
        let haystack = [event.title, event.location ?? "", event.notes ?? ""]
            .map(normalize)
            .joined(separator: " ")
        return terms.allSatisfy { haystack.contains($0) }
    }

    /// Half-open date window from the start of the day one year before today
    /// to the start of the day after the day one year after today.
    public static func window(now: Date, calendar: Calendar) -> Range<Date> {
        let today = calendar.startOfDay(for: now)
        let lower = calendar.date(byAdding: .year, value: -1, to: today) ?? today
        let upperDay = calendar.date(byAdding: .year, value: 1, to: today) ?? today
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
        return lower..<upper
    }

    public static func isInWindow(_ event: EventSnapshot, window: Range<Date>) -> Bool {
        event.end > window.lowerBound && event.start < window.upperBound
    }

    public static func filter(events: [EventSnapshot], query: String) -> [EventSnapshot] {
        let queryTerms = terms(in: query)
        guard !queryTerms.isEmpty else { return [] }
        let matching = events.filter { event in
            !event.isDeclined && matches(event, terms: queryTerms)
        }
        return Array(sorted(matching).prefix(limit))
    }

    public static func result(events: [EventSnapshot], query: String) -> Result {
        let queryTerms = terms(in: query)
        guard !queryTerms.isEmpty else { return Result(events: [], totalCount: 0) }
        let matching = sorted(events.filter { event in
            !event.isDeclined && matches(event, terms: queryTerms)
        })
        return Result(events: Array(matching.prefix(limit)), totalCount: matching.count)
    }

    public static func filter(events: [EventSnapshot], query: String, now: Date, calendar: Calendar) -> [EventSnapshot] {
        let range = window(now: now, calendar: calendar)
        return filter(events: events.filter { isInWindow($0, window: range) }, query: query)
    }

    public static func result(events: [EventSnapshot], query: String, now: Date, calendar: Calendar) -> Result {
        let range = window(now: now, calendar: calendar)
        return result(events: events.filter { isInWindow($0, window: range) }, query: query)
    }

    private static func sorted(_ events: [EventSnapshot]) -> [EventSnapshot] {
        events.sorted { a, b in
            if a.start != b.start { return a.start < b.start }
            if a.end != b.end { return a.end < b.end }
            let titleOrder = a.title.localizedStandardCompare(b.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return a.id < b.id
        }
    }
}
