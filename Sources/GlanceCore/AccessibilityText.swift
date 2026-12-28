import Foundation

/// Spoken text for VoiceOver. Pure functions, fixed calendar and locale.
public enum AccessibilityText {
    public static let quickAddLabel = "Quick add event"
    public static let quickAddHelp = "Type an event, then press Return. Examples: Dentist Fri 14:00, Standup weekdays 9:00 #Work, Lunch Dec 25 at noon"
    public static let searchLabel = "Search events"
    public static let searchHelp = "Type a few letters to search all calendars, one year back and forward."
    public static let gridLabel = "Month"
    public static let settingsWindowTitle = "Glance Settings"
    public static let settingsOpenAtLogin = "Open at login"
    public static let settingsShowOrHideCalendar = "Show or hide calendar"
    public static let settingsHotKeyHelp = "Press Return to record a shortcut."
    public static let settingsClearShortcut = "Clear shortcut"
    public static let settingsIcon = "Icon"
    public static let settingsClock = "Clock"
    public static let settingsClockPattern = "Clock pattern"
    public static let settingsMeetingLead = "Meeting lead time"
    public static let settingsAlwaysTopRight = "Open at the top right of the screen"
    public static let settingsAgendaLength = "Agenda length"
    public static let settingsShowEmptyDays = "Show days without events"
    public static let settingsMatchSystem = "Match macOS appearance"
    public static let settingsSystemColours = "Use system colours"
    public static let settingsWeekStarts = "Week starts on"
    public static let settingsShowWeekNumbers = "Show week numbers"
    public static let settingsShowEventDots = "Show event dots"
    public static let settingsWindowClose = "Close"
    public static let settingsWindowMinimize = "Minimize"
    public static let settingsWindowZoom = "Zoom"

    public static func settingsTabTitle(_ title: String, selected: Bool) -> String {
        return selected ? title + ", selected" : title
    }

    public static func settingsPopupLabel(_ field: String, value: String) -> String {
        return value.isEmpty ? field : field + ", " + value
    }

    public static func settingsSwitchValue(isOn: Bool) -> String {
        return isOn ? "On" : "Off"
    }

    public static func monthHeading(_ month: MonthKey, calendar: Calendar, locale: Locale) -> String {
        let f = formatter("MMMMyyyy", calendar: calendar, locale: locale)
        return f.string(from: month.firstDay.startDate(in: calendar))
    }

    public static func dayCell(day: DayKey, eventCount: Int, isToday: Bool, isSelected: Bool,
                               calendar: Calendar, locale: Locale) -> String {
        var parts = [fullDate(day, calendar: calendar, locale: locale), eventCountText(eventCount)]
        var states: [String] = []
        if isToday { states.append("today") }
        if isSelected { states.append("selected") }
        if !states.isEmpty { parts.append(states.joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }

    public static func agendaRow(event: EventSnapshot, day: DayKey,
                                 calendar: Calendar, locale: Locale) -> String {
        var parts = [Agenda.timeText(for: event, on: day, calendar: calendar, locale: locale), event.title]
        let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let locationLink = MeetingLinkParser.firstLink(in: location)
        if !location.isEmpty && locationLink == nil {
            parts.append(location)
        }
        if let url = event.meetingURL, let link = MeetingLinkParser.classify(url) {
            parts.append("Meeting link: \(link.provider.displayName)")
        } else if let locationLink {
            parts.append("Meeting link: \(locationLink.provider.displayName)")
        }
        return parts.joined(separator: ", ")
    }

    public static func upNext(event: EventSnapshot?, now: Date, calendar: Calendar, locale: Locale) -> String {
        guard let event else { return "Nothing coming up" }
        let time: String
        if event.start <= now && event.end > now {
            time = "Now"
        } else {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.locale = locale
            f.dateStyle = .none
            f.timeStyle = .short
            time = f.string(from: event.start)
        }
        return "\(time), \(event.title)"
    }

    public static func searchResult(event: EventSnapshot, calendar: Calendar, locale: Locale,
                                    countMessage: String? = nil, isSelected: Bool = false) -> String {
        let day = DayKey(date: event.start, calendar: calendar)
        var parts = [fullDate(day, calendar: calendar, locale: locale),
                     Agenda.timeText(for: event, on: day, calendar: calendar, locale: locale),
                     event.title]
        if let countMessage, !countMessage.isEmpty { parts.append(countMessage) }
        if isSelected { parts.append("selected") }
        return parts.joined(separator: ", ")
    }

    public static func searchCount(totalCount: Int, hasMore: Bool) -> String {
        if totalCount == 0 { return "No events match" }
        let base = totalCount == 1 ? "1 event matches" : "\(totalCount) events match"
        return hasMore ? base + ", More matches" : base
    }

    public static func joinButton(providerName: String?, title: String) -> String {
        if let providerName, !providerName.isEmpty {
            return "Join \(providerName) meeting for \(title)"
        }
        return "Join meeting for \(title)"
    }

    private static func eventCountText(_ count: Int) -> String {
        if count == 0 { return "No events" }
        return count == 1 ? "1 event" : "\(count) events"
    }

    private static func fullDate(_ day: DayKey, calendar: Calendar, locale: Locale) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.dateStyle = .full
        f.timeStyle = .none
        return f.string(from: day.startDate(in: calendar))
    }

    private static func formatter(_ template: String, calendar: Calendar, locale: Locale) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
}
