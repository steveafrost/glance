import Foundation

/// Picks the next event for the popover's Up next row.
public enum UpNext {
    /// How far ahead the row looks from now.
    public static let horizon: TimeInterval = 7 * 24 * 60 * 60

    /// The earliest timed event that has not ended yet and starts within 7 days.
    ///
    /// All-day events and declined events are skipped. An event that has
    /// already started and has not ended is included. Events starting exactly
    /// at the 7-day cut-off are included.
    public static func pick(events: [EventSnapshot], now: Date) -> EventSnapshot? {
        let cutoff = now.addingTimeInterval(horizon)
        return events
            .filter { event in
                !event.isAllDay && !event.isDeclined && event.end > now && event.start <= cutoff
            }
            .min { a, b in
                if a.start != b.start { return a.start < b.start }
                if a.end != b.end { return a.end < b.end }
                return a.id < b.id
            }
    }
}
