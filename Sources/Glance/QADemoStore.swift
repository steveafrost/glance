import Foundation
import GlanceCore

/// QA only (--qa-demo-data): a writable in-memory store for the invented demo
/// events. Normal runs use EventKit through EventRepository and never touch it.
@MainActor
final class QADemoStore {
    struct Record {
        var snapshot: EventSnapshot
        var repeatPreset: RepeatPreset
        var alertPreset: AlertPreset
        var customRepeatRule: RepeatRuleSpec? = nil
    }

    private var records: [String: Record] = [:]
    private var nextID = 1
    private let calendar: Calendar
    private let calendarByID: [String: CalendarInfo]

    init(calendar: Calendar) {
        self.calendar = calendar
        var byID: [String: CalendarInfo] = [:]
        for info in DemoData.calendars { byID[info.id] = info }
        self.calendarByID = byID
        let month = MonthKey(year: DemoData.year, month: DemoData.month)
        let events = DemoData.events(in: month, calendarIDs: nil, calendar: calendar).values.flatMap { $0 }
        for e in events.sorted(by: { $0.start < $1.start }) {
            records[e.eventIdentifier] = Record(snapshot: e, repeatPreset: .never, alertPreset: .none)
        }
    }

    func events(in month: MonthKey, calendarIDs: Set<String>?, calendar: Calendar) -> [DayKey: [EventSnapshot]] {
        var out: [DayKey: [EventSnapshot]] = [:]
        for record in records.values {
            let e = record.snapshot
            if let ids = calendarIDs, !ids.contains(e.calendarID) { continue }
            let day = DayKey(date: e.start, calendar: calendar)
            if day.monthKey != month { continue }
            out[day, default: []].append(e)
        }
        for key in out.keys {
            out[key]?.sort { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.start != b.start { return a.start < b.start }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
        return out
    }

    func events(from: Date, to: Date, calendarIDs: Set<String>?, calendar: Calendar) -> [EventSnapshot] {
        var list: [EventSnapshot] = []
        for record in records.values {
            let e = record.snapshot
            if let ids = calendarIDs, !ids.contains(e.calendarID) { continue }
            if e.end > from && e.start < to { list.append(e) }
        }
        return list.sorted { $0.start < $1.start }
    }

    func defaultCalendarID() -> String? { DemoData.workID }

    func draft(for event: EventSnapshot) -> EventDraft? {
        guard let record = records[event.eventIdentifier] else { return nil }
        let e = record.snapshot
        let url = e.url ?? e.meetingURL
        return EventDraft(eventIdentifier: e.eventIdentifier, occurrenceStart: e.occurrenceStart,
                          isRecurring: e.isRecurring, title: e.title, isAllDay: e.isAllDay,
                          start: e.start, end: e.end, calendarID: e.calendarID,
                          location: e.location ?? "", urlText: url?.absoluteString ?? "",
                          notes: e.notes ?? "", repeatPreset: record.repeatPreset,
                          alertPreset: record.alertPreset, customRepeatRule: record.customRepeatRule)
    }

    func save(_ draft: EventDraft, futureEvents: Bool, calendar: Calendar) throws {
        let dates = draft.normalizedDates(calendar: calendar)
        let calendarID = draft.calendarID ?? DemoData.workID
        guard let info = calendarByID[calendarID] else { throw EventDraft.ValidationError.noCalendar }
        let loc = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        func snapshot(id: String, occurrenceStart: Date, meetingURL: URL?) -> EventSnapshot {
            EventSnapshot(eventIdentifier: id, occurrenceStart: occurrenceStart, title: draft.trimmedTitle,
                          start: dates.start, end: dates.end, isAllDay: draft.isAllDay,
                          calendarID: calendarID, calendarTitle: info.title, color: info.color,
                          location: loc.isEmpty ? nil : loc, url: draft.url, notes: notes.isEmpty ? nil : notes,
                          meetingURL: meetingURL, isRecurring: draft.repeatPreset != .never, isEditable: true)
        }
        if let id = draft.eventIdentifier, var record = records[id] {
            let occurrence = draft.occurrenceStart ?? record.snapshot.occurrenceStart
            record.snapshot = snapshot(id: id, occurrenceStart: occurrence, meetingURL: record.snapshot.meetingURL)
            record.repeatPreset = draft.repeatPreset
            record.alertPreset = draft.alertPreset
            record.customRepeatRule = draft.customRepeatRule
            records[id] = record
        } else {
            let id = "demo-qa-\(nextID)"
            nextID += 1
            let snap = snapshot(id: id, occurrenceStart: draft.start,
                                meetingURL: draft.url.flatMap { MeetingLinkParser.classify($0) != nil ? $0 : nil })
            records[id] = Record(snapshot: snap, repeatPreset: draft.repeatPreset, alertPreset: draft.alertPreset,
                                 customRepeatRule: draft.customRepeatRule)
        }
    }

    func delete(eventIdentifier: String, occurrenceStart: Date, futureEvents: Bool, calendar: Calendar) throws {
        records.removeValue(forKey: eventIdentifier)
    }

    func qaRecordLines() -> [String] {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return records.values.sorted { a, b in
            if a.snapshot.start != b.snapshot.start { return a.snapshot.start < b.snapshot.start }
            return a.snapshot.eventIdentifier < b.snapshot.eventIdentifier
        }.map { record in
            let e = record.snapshot
            return "id=\(e.eventIdentifier)|title=\(e.title)|start=\(f.string(from: e.start))|end=\(f.string(from: e.end))|repeat=\(record.repeatPreset.rawValue)|alert=\(record.alertPreset.rawValue)|calendar=\(e.calendarTitle)"
        }
    }
}
