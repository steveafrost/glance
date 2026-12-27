import AppKit
import GlanceCore
import SwiftUI

/// Keeps the document pinned to the top while the window resizes.
final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, calendars
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .calendars: "Calendars"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .calendars: "calendar"
        }
    }
}

/// Settings: SwiftUI tabs in an AppKit window with Settings-style toolbar
/// tabs. The window takes each tab's natural height and animates between
/// them; a tab only scrolls when it can't fit on screen.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    static let contentWidth: CGFloat = 520
    private let state: SettingsState
    private let host: NSHostingView<SettingsView>
    private let scroll: NSScrollView
    private var focusMonitor: Any?
    private var focusedAX: AnyObject?

    init(model: CalendarModel) {
        state = SettingsState(model: model)
        let host = NSHostingView(rootView: SettingsView(state: state))
        host.sizingOptions = []
        // An AppKit scroll view so a too-tall tab gets a real, always-visible
        // scroller (SwiftUI's overlay scrollers hide until you scroll).
        let scroll = NSScrollView()
        scroll.contentView = FlippedClipView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .legacy
        scroll.automaticallyAdjustsContentInsets = true
        scroll.documentView = host
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 400),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        window.contentView = scroll
        self.host = host
        self.scroll = scroll
        // The title bar blends into the mantle background: no grey band.
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        super.init(window: window)
        labelStandardButtons()
        window.delegate = self
        focusMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, window.isVisible,
                  event.windowNumber == window.windowNumber else { return event }
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            if event.keyCode == 48 {
                window.makeFirstResponder(nil)
                self.state.moveFocus(backwards: event.modifierFlags.contains(.shift))
                return nil
            }
            guard !(window.firstResponder is NSTextView) else { return event }
            switch event.keyCode {
            case 36, 49:
                if self.activateFocusedControl() { return nil }
            case 126, 124:
                if self.adjustFocusedControl(by: 1) { return nil }
            case 125, 123:
                if self.adjustFocusedControl(by: -1) { return nil }
            default:
                break
            }
            return event
        }

        let toolbar = NSToolbar(identifier: "GlanceSettings")
        toolbar.delegate = self
        // Each tab is a view-based item so the selected one can take the accent.
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifiers = Set(SettingsTab.allCases.map { NSToolbarItem.Identifier($0.rawValue) })
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        select(.general, animate: false)

        state.onThemeChange = { [weak self] in self?.applyTheme() }
        state.onContentHeight = { [weak self] _ in self?.fitWindow(animate: true) }
        state.onFocusChange = { [weak self] focus in self?.focusDidChange(focus) }
        applyTheme()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var currentTabName: String { state.tab.rawValue }

    private func focusDidChange(_ focus: SettingsFocus?) {
        if Thread.isMainThread {
            applyAccessibilityFocus(focus)
        } else {
            DispatchQueue.main.async { [weak self] in self?.applyAccessibilityFocus(focus) }
        }
    }

    private func applyAccessibilityFocus(_ focus: SettingsFocus?) {
        if let old = focusedAX, old.isAccessibilityFocused?() == true {
            old.setAccessibilityFocused?(false)
        }
        focusedAX = nil
        guard let focus, let element = accessibilityElement(for: focus) else { return }
        element.setAccessibilityFocused?(true)
        if element.isAccessibilityFocused?() == true { focusedAX = element }
    }

    private func accessibilityElement(for focus: SettingsFocus) -> AnyObject? {
        guard let window else { return nil }
        let shortWeekdays = Calendar.autoupdatingCurrent.shortWeekdaySymbols
        func matches(_ obj: AnyObject) -> Bool {
            let role = (obj.accessibilityRole?() ?? NSAccessibility.Role(rawValue: "")).rawValue
            let label = obj.accessibilityLabel?() ?? ""
            switch focus {
            case .tab(let raw):
                guard let title = SettingsTab(rawValue: raw)?.title, role == "AXButton" else { return false }
                return label == title || label == title + ", selected"
            case .openAtLogin: return label == AccessibilityText.settingsOpenAtLogin
            case .openLoginItems: return label == "Open Login Items"
            case .hotKey: return label == AccessibilityText.settingsShowOrHideCalendar
            case .clearHotKey: return label == AccessibilityText.settingsClearShortcut
            case .icon: return label.hasPrefix(AccessibilityText.settingsIcon + ", ")
            case .clock: return label.hasPrefix(AccessibilityText.settingsClock + ", ")
            case .clockPattern: return label == AccessibilityText.settingsClockPattern
            case .meetingLead: return label == AccessibilityText.settingsMeetingLead
            case .alwaysTopRight: return label == AccessibilityText.settingsAlwaysTopRight
            case .agendaLength: return label == AccessibilityText.settingsAgendaLength
            case .showEmptyDays: return label == AccessibilityText.settingsShowEmptyDays
            case .flavor(let name): return label == "Catppuccin " + name
            case .matchSystem: return label == AccessibilityText.settingsMatchSystem
            case .systemColors: return label == AccessibilityText.settingsSystemColours
            case .weekStarts: return label.hasPrefix(AccessibilityText.settingsWeekStarts + ", ")
            case .day(let wd):
                return wd >= 1 && wd <= shortWeekdays.count && label == shortWeekdays[wd - 1]
            case .showWeekNumbers: return label == AccessibilityText.settingsShowWeekNumbers
            case .showEventDots: return label == AccessibilityText.settingsShowEventDots
            case .openPrivacySettings: return label == "Open Privacy Settings"
            case .showAll(let group):
                return role == "AXButton" && (obj.accessibilityIdentifier?() ?? "") == "glance.showAll." + group
            case .calendar(let id):
                return (obj.accessibilityIdentifier?() ?? "") == "glance.calendar." + id
            }
        }
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: Any, depth: Int) -> AnyObject? {
            guard depth <= 24 else { return nil }
            let obj = object as AnyObject
            if let view = obj as? NSView, view.isHidden { return nil }
            let id = ObjectIdentifier(obj)
            guard seen.insert(id).inserted else { return nil }
            if obj.isAccessibilityElement?() == true, matches(obj) { return obj }
            let children = obj.accessibilityChildren?() ?? []
            for child in children {
                if let hit = walk(child, depth: depth + 1) { return hit }
            }
            if let view = obj as? NSView {
                for subview in view.subviews {
                    if let hit = walk(subview, depth: depth + 1) { return hit }
                }
            }
            return nil
        }
        return walk(window, depth: 0)
    }

    func activateFocusedControl() -> Bool {
        guard let focus = state.focus else { return false }
        if let element = accessibilityElement(for: focus), element.accessibilityPerformPress?() == true {
            return true
        }
        if case .tab(let raw) = focus, let tab = SettingsTab(rawValue: raw) {
            select(tab, animate: true)
            return true
        }
        return state.keyboardActivate()
    }

    func adjustFocusedControl(by delta: Int) -> Bool {
        guard let focus = state.focus else { return false }
        if let element = accessibilityElement(for: focus) {
            let performed: Bool
            if delta > 0 {
                performed = element.accessibilityPerformIncrement?() ?? false
            } else {
                performed = element.accessibilityPerformDecrement?() ?? false
            }
            if performed { return true }
        }
        return state.keyboardAdjust(by: delta)
    }

    func qaFocusName() -> String { state.currentFocusName }

    func qaKeyboardSnapshot(stage: String) -> String {
        if state.focus != nil {
            let deadline = Date().addingTimeInterval(0.6)
            while Date() < deadline {
                if let focus = state.focus, let element = accessibilityElement(for: focus),
                   element.isAccessibilityFocused?() == true { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
        }
        var role = "none"
        var label = ""
        var identifier = ""
        var focused = false
        if let focus = state.focus, let element = accessibilityElement(for: focus) {
            role = (element.accessibilityRole?() ?? NSAccessibility.Role(rawValue: "")).rawValue
            label = element.accessibilityLabel?() ?? ""
            identifier = element.accessibilityIdentifier?() ?? ""
            focused = element.isAccessibilityFocused?() ?? false
        }
        let responder = window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        let title = window?.title ?? "nil"
        return "QA_KEY|stage=" + stage
            + "|focus=" + state.currentFocusName
            + "|title=" + title
            + "|responder=" + responder
            + "|ax_role=" + role
            + "|ax_label=" + label
            + "|ax_focused=" + (focused ? "1" : "0")
            + "|ax_id=" + identifier
            + "|" + state.keyboardPreferences
            + "|selected_ids=" + state.keyboardSelectedIDs
    }

    private func labelStandardButtons() {
        guard let window else { return }
        for (kind, label) in [(NSWindow.ButtonType.closeButton, AccessibilityText.settingsWindowClose),
                              (NSWindow.ButtonType.miniaturizeButton, AccessibilityText.settingsWindowMinimize),
                              (NSWindow.ButtonType.zoomButton, AccessibilityText.settingsWindowZoom)] {
            guard let button = window.standardWindowButton(kind) else { continue }
            button.setAccessibilityLabel(label)
            button.cell?.setAccessibilityLabel(label)
        }
    }

    func show() {
        state.reload()
        NSApp.activate()
        if window?.isVisible != true {
            fitWindow(animate: false)
            window?.center()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        labelStandardButtons()
    }

    func showHotKeyError(_ message: String) { state.hotKeyError = message }

    func selectTab(named name: String) {
        if let tab = SettingsTab(rawValue: name) { select(tab, animate: true) }
    }

    func windowWillClose(_ notification: Notification) {
        // Make sure a recorder never leaves the hotkey unregistered.
        HotKeyCenter.shared.register(Preferences.shared.hotKey)
    }

    /// Latte draws native controls in aqua, the dark flavours in darkAqua;
    /// Auto and System follow macOS.
    private func applyTheme() {
        guard let window else { return }
        window.appearance = ThemeColors.forcedAppearance
        host.appearance = ThemeColors.forcedAppearance
        window.backgroundColor = state.palette.nsMantle
        refreshToolbarImages()
    }

    // MARK: Tabs

    private func select(_ tab: SettingsTab, animate: Bool) {
        state.tab = tab
        if state.focus != nil { state.focus = nil }
        window?.title = tab.title
        refreshToolbarImages()
        // The new tab reports its height once laid out; fitWindow follows.
        if !animate { fitWindow(animate: false) }
    }

    private func tabClicked(_ tab: SettingsTab) {
        guard tab != state.tab else { return }
        select(tab, animate: true)
    }

    /// Tab views observe the state, so they restyle themselves.
    private func refreshToolbarImages() {}

    nonisolated func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }
    nonisolated func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    nonisolated func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                             willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        MainActor.assumeIsolated {
            guard let tab = SettingsTab(rawValue: id.rawValue) else { return nil }
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = tab.title
            let view = NSHostingView(rootView: SettingsTabButton(tab: tab, state: state) { [weak self] in self?.tabClicked(tab) })
            view.frame.size = view.fittingSize
            item.view = view
            return item
        }
    }

    // MARK: Sizing

    /// Height of the title bar and toolbar above the content.
    private var chromeHeight: CGFloat {
        guard let window else { return 0 }
        return window.frame.height - window.contentLayoutRect.height
    }

    private func fitWindow(animate: Bool) {
        guard let window, let natural = state.contentHeights[state.tab] else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var available = visible.height - chromeHeight - 40
        // QA: -qaSettingsMaxHeight N pretends the screen is short.
        let qaMax = UserDefaults.standard.double(forKey: "qaSettingsMaxHeight")
        if qaMax > 0 { available = min(available, qaMax) }
        let fit = SettingsModel.contentHeight(natural: natural, available: available)
        if state.scrolls != fit.scrolls { state.scrolls = fit.scrolls }
        // The document is the tab at its natural height, narrower by the
        // scroller when it scrolls.
        let scrollerWidth = fit.scrolls ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        host.frame = CGRect(x: 0, y: 0, width: Self.contentWidth - scrollerWidth, height: ceil(natural))
        let height = fit.height + chromeHeight
        var frame = window.frame
        guard abs(frame.height - height) > 0.5 || abs(frame.width - Self.contentWidth) > 0.5 else { return }
        if !fit.scrolls { scroll.contentView.scroll(to: .zero) }
        // Keep the top edge still, like System Settings.
        frame.origin.y = frame.maxY - height
        frame.size = CGSize(width: Self.contentWidth, height: height)
        if frame.minY < visible.minY { frame.origin.y = visible.minY }
        window.setFrame(frame, display: true, animate: animate && window.isVisible)
    }
}

/// Settings drives Tab itself and draws its focus ring from `focus`. Every
/// SwiftUI Button, Toggle and Picker in this order also carries `.focusable()`:
/// on macOS 27 a plain SwiftUI control of those kinds does not become the
/// focused accessibility element when `setAccessibilityFocused(true)` is called.
enum SettingsFocus: Hashable {
    case tab(String)
    case openAtLogin
    case openLoginItems
    case hotKey
    case clearHotKey
    case icon
    case clock
    case clockPattern
    case meetingLead
    case alwaysTopRight
    case agendaLength
    case showEmptyDays
    case flavor(String)
    case matchSystem
    case systemColors
    case weekStarts
    case day(Int)
    case showWeekNumbers
    case showEventDots
    case openPrivacySettings
    case showAll(String)
    case calendar(String)
}

@MainActor
final class SettingsState: ObservableObject {
    let model: CalendarModel
    private let prefs = Preferences.shared

    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var loginError: String?
    @Published var hotKeyError: String?
    @Published var groups: [CalendarSourceGroup] = []
    @Published var selected: Set<String> = []
    @Published var accessGranted = false
    @Published private(set) var palette = SettingsPalette.current()
    @Published var tab: SettingsTab = .general
    /// Whether the current tab is taller than the screen allows.
    @Published var scrolls = false
    @Published var focus: SettingsFocus? {
        didSet {
            guard oldValue != focus else { return }
            onFocusChange?(focus)
        }
    }
    private(set) var contentHeights: [SettingsTab: CGFloat] = [:]
    var onThemeChange: (() -> Void)?
    var onContentHeight: ((SettingsTab) -> Void)?
    var onFocusChange: ((SettingsFocus?) -> Void)?

    func reportHeight(_ h: CGFloat, for tab: SettingsTab) {
        guard h > 0, abs((contentHeights[tab] ?? 0) - h) > 0.5 else { return }
        contentHeights[tab] = h
        if tab == self.tab { onContentHeight?(tab) }
    }
    private var observers: [Any] = []

    init(model: CalendarModel) {
        self.model = model
        reload()
        // Follow theme changes live, and macOS light/dark for Auto and System.
        observers.append(NotificationCenter.default.addObserver(forName: Preferences.didChange, object: nil, queue: .main) { [weak self] n in
            let key = n.userInfo?["key"] as? String
            MainActor.assumeIsolated {
                self?.objectWillChange.send()
                if key == "theme" { self?.refreshPalette() }
            }
        })
        observers.append(NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshPalette() }
        })
    }

    private func refreshPalette() {
        let p = SettingsPalette.current()
        if p != palette { palette = p }
        onThemeChange?()
    }

    func reload() {
        launchAtLogin = LoginItem.isEnabled
        loginError = LoginItem.needsApproval
            ? "macOS needs your approval: turn on Glance in System Settings › General › Login Items & Extensions." : nil
        // QA: --qa-no-access shows the access message.
        accessGranted = model.access == .granted && !ProcessInfo.processInfo.arguments.contains("--qa-no-access")
        groups = model.calendarGroups
        selected = prefs.selectedCalendarIDs ?? Set(model.calendars.map(\.id))
        Task {
            await model.reloadCalendars()
            groups = model.calendarGroups
            selected = prefs.selectedCalendarIDs ?? Set(model.calendars.map(\.id))
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginError = LoginItem.set(on)
        launchAtLogin = LoginItem.isEnabled
    }

    func setCalendar(_ id: String, on: Bool) {
        if on { selected.insert(id) } else { selected.remove(id) }
        let all = Set(model.calendars.map(\.id))
        prefs.selectedCalendarIDs = selected == all ? nil : selected
    }

    func setAll(_ ids: [String], on: Bool) {
        let r = SettingsModel.setAll(ids, on: on, selected: selected, allIDs: Set(model.calendars.map(\.id)))
        selected = r.selected
        prefs.selectedCalendarIDs = r.stored
    }

    var focusOrder: [SettingsFocus] {
        var order: [SettingsFocus] = SettingsTab.allCases.map { .tab($0.rawValue) }
        switch tab {
        case .general:
            order.append(.openAtLogin)
            if loginError != nil { order.append(.openLoginItems) }
            order.append(.hotKey)
            if prefs.hotKey != nil { order.append(.clearHotKey) }
            order.append(.icon)
            order.append(.clock)
            if SettingsModel.ClockPreset.matching(prefs.clockFormat) == .custom { order.append(.clockPattern) }
            order += [.meetingLead, .alwaysTopRight, .agendaLength, .showEmptyDays]
        case .appearance:
            order += CatppuccinFlavor.allCases.map { .flavor($0.displayName) }
            order += [.matchSystem, .systemColors, .weekStarts]
            order += SettingsModel.orderedWeekdays(firstWeekday: prefs.firstWeekday).map { .day($0) }
            order += [.showWeekNumbers, .showEventDots]
        case .calendars:
            if !accessGranted { order.append(.openPrivacySettings) }
            for group in groups {
                order.append(.showAll(group.title))
                for cal in group.calendars { order.append(.calendar(cal.id)) }
            }
        }
        return order
    }

    func moveFocus(backwards: Bool) {
        let order = focusOrder
        guard !order.isEmpty else { return }
        let next: SettingsFocus
        if let focus, let idx = order.firstIndex(of: focus) {
            next = order[(idx + (backwards ? -1 : 1) + order.count) % order.count]
        } else {
            next = backwards ? order[order.count - 1] : order[0]
        }
        focus = next
        if ProcessInfo.processInfo.arguments.contains("--qa-keys") {
            qaWriteSummary("QA_FOCUS tab=" + tab.rawValue + " control=" + focusLabel(next))
        }
    }

    var currentFocusName: String { focus.map(focusLabel) ?? "none" }

    func keyboardActivate() -> Bool {
        guard let focus else { return false }
        switch focus {
        case .alwaysTopRight:
            prefs.alwaysTopRight.toggle()
        case .showEmptyDays:
            prefs.showEmptyAgendaDays.toggle()
        case .showWeekNumbers:
            prefs.showWeekNumbers.toggle()
        case .showEventDots:
            prefs.showEventDots.toggle()
        case .calendar(let id):
            setCalendar(id, on: !selected.contains(id))
        default:
            return false
        }
        objectWillChange.send()
        return true
    }

    func keyboardAdjust(by delta: Int) -> Bool {
        guard let focus else { return false }
        switch focus {
        case .meetingLead:
            prefs.meetingLeadMinutes = min(max(prefs.meetingLeadMinutes + delta, 0), 30)
        case .agendaLength:
            prefs.agendaDays = min(max(prefs.agendaDays + delta, 1), 31)
        default:
            return false
        }
        objectWillChange.send()
        return true
    }

    var keyboardPreferences: String {
        let selected = prefs.selectedCalendarIDs.map { String($0.count) } ?? "all"
        return "meeting_lead=" + String(prefs.meetingLeadMinutes)
            + " agenda_days=" + String(prefs.agendaDays)
            + " always_top_right=" + (prefs.alwaysTopRight ? "1" : "0")
            + " show_week_numbers=" + (prefs.showWeekNumbers ? "1" : "0")
            + " show_event_dots=" + (prefs.showEventDots ? "1" : "0")
            + " calendars=" + selected
            + " theme=" + prefs.theme.rawValue
    }

    var keyboardSelectedIDs: String {
        let ids = selected.sorted()
        return ids.isEmpty ? "none" : ids.joined(separator: ",")
    }

    private func focusLabel(_ f: SettingsFocus) -> String {
        switch f {
        case .tab(let raw): return raw.capitalized
        case .openAtLogin: return AccessibilityText.settingsOpenAtLogin
        case .openLoginItems: return "Open Login Items"
        case .hotKey: return AccessibilityText.settingsShowOrHideCalendar
        case .clearHotKey: return AccessibilityText.settingsClearShortcut
        case .icon: return AccessibilityText.settingsIcon
        case .clock: return AccessibilityText.settingsClock
        case .clockPattern: return AccessibilityText.settingsClockPattern
        case .meetingLead: return AccessibilityText.settingsMeetingLead
        case .alwaysTopRight: return AccessibilityText.settingsAlwaysTopRight
        case .agendaLength: return AccessibilityText.settingsAgendaLength
        case .showEmptyDays: return AccessibilityText.settingsShowEmptyDays
        case .flavor(let name): return "Catppuccin " + name
        case .matchSystem: return AccessibilityText.settingsMatchSystem
        case .systemColors: return AccessibilityText.settingsSystemColours
        case .weekStarts: return AccessibilityText.settingsWeekStarts
        case .day(let wd): return "Weekday " + String(wd)
        case .showWeekNumbers: return AccessibilityText.settingsShowWeekNumbers
        case .showEventDots: return AccessibilityText.settingsShowEventDots
        case .openPrivacySettings: return "Open Privacy Settings"
        case .showAll(let group): return "Show or hide all for " + group
        case .calendar(let id):
            if let group = groups.first(where: { $0.calendars.contains { $0.id == id } }),
               let cal = group.calendars.first(where: { $0.id == id }) {
                return cal.title + ", " + group.title
            }
            return "Calendar"
        }
    }

    func binding<T>(_ keyPath: ReferenceWritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { [prefs] in prefs[keyPath: keyPath] },
                set: { [prefs, weak self] in prefs[keyPath: keyPath] = $0; self?.objectWillChange.send() })
    }
}

/// A Settings toolbar tab: SF Symbol over its label, the selected one in the
/// accent colour on a surface0 pill.
struct SettingsTabButton: View {
    let tab: SettingsTab
    @ObservedObject var state: SettingsState
    let action: () -> Void

    var body: some View {
        let p = state.palette
        let selected = state.tab == tab
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol).font(.system(size: 17, weight: .regular)).frame(height: 20)
                Text(tab.title).font(.system(size: 11, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? p.accent : p.subtext0)
            .frame(width: 78, height: 46)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? p.surface0 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .accessibilityLabel(Text(AccessibilityText.settingsTabTitle(tab.title, selected: selected)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(p.accent, lineWidth: 2)
            .padding(-2)
            .opacity(state.focus == .tab(tab.rawValue) ? 1 : 0)
            .allowsHitTesting(false))
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct SettingsView: View {
    @ObservedObject var state: SettingsState

    var body: some View {
        content
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(width: SettingsWindowController.contentWidth - (state.scrolls ? 15 : 0), alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { g in
                Color.clear.preference(key: ContentHeightKey.self, value: g.size.height)
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(ContentHeightKey.self) { h in
            MainActor.assumeIsolated { state.reportHeight(h, for: state.tab) }
        }
        .id(state.tab)
        .environmentObject(state)
        .environment(\.palette, state.palette)
        .tint(state.palette.accent)
        .foregroundStyle(state.palette.text)
        .background(state.palette.mantle)
    }

    @ViewBuilder private var content: some View {
        switch state.tab {
        case .general: GeneralSettings(state: state)
        case .appearance: AppearanceSettings(state: state)
        case .calendars: CalendarSettings(state: state)
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var state: SettingsState
    @Environment(\.palette) private var p
    private var prefs: Preferences { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection {
                SettingsRow(label: "Open at login", caption: state.loginError) {
                    HStack(spacing: 8) {
                        if state.loginError != nil {
                            AccentLink(title: "Open Login Items") { LoginItem.openSystemSettings() }
                                .settingsFocusRing(.openLoginItems, radius: 4)
                        }
                        ThemedSwitch(isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }),
                                     label: AccessibilityText.settingsOpenAtLogin)
                            .settingsFocusRing(.openAtLogin, radius: 10)
                    }
                }
                SettingsRow(label: "Show or hide calendar", caption: state.hotKeyError ?? "A shortcut that works in any app") {
                    HotKeyField(combo: state.binding(\.hotKey), error: $state.hotKeyError)
                        .settingsFocusRing(.hotKey)
                }
            }

            SettingsSection(title: "Menu bar") {
                SettingsRow(label: "Icon") {
                    ThemedMenuPicker(selection: iconChoice, options: SettingsModel.IconChoice.allCases.map { ($0, $0.title) },
                                     width: 120, label: AccessibilityText.settingsIcon)
                        .settingsFocusRing(.icon)
                }
                if SettingsModel.showsEmptyItemWarning(icon: iconChoice.wrappedValue, clockPattern: prefs.clockFormat) {
                    SettingsNote(text: "With no icon and no clock there’s nothing to click, so Glance keeps showing the date icon.")
                }
                ClockRows(state: state)
                SettingsRow(label: "Meeting lead time", caption: "How early a call counts as current, for the agenda highlight and ⌘J") {
                    ThemedStepper(value: state.binding(\.meetingLeadMinutes), range: 0...30, format: SettingsModel.minutes, label: AccessibilityText.settingsMeetingLead)
                        .settingsFocusRing(.meetingLead)
                }
                SettingsRow(label: "Open at the top right of the screen", caption: "Instead of under the menu bar icon") {
                    ThemedSwitch(isOn: state.binding(\.alwaysTopRight), label: AccessibilityText.settingsAlwaysTopRight)
                            .settingsFocusRing(.alwaysTopRight, radius: 10)
                }
            }

            SettingsSection(title: "Agenda") {
                SettingsRow(label: "Agenda length") {
                    ThemedStepper(value: state.binding(\.agendaDays), range: 1...31, format: SettingsModel.days, label: AccessibilityText.settingsAgendaLength)
                        .settingsFocusRing(.agendaLength)
                }
                SettingsRow(label: "Show days without events") {
                    ThemedSwitch(isOn: state.binding(\.showEmptyAgendaDays), label: AccessibilityText.settingsShowEmptyDays)
                            .settingsFocusRing(.showEmptyDays, radius: 10)
                }
            }
        }
    }

    private var iconChoice: Binding<SettingsModel.IconChoice> {
        Binding(get: { SettingsModel.IconChoice(style: prefs.iconStyle, hidden: prefs.hideIcon) },
                set: { choice in
                    prefs.iconStyle = choice.style(keeping: prefs.iconStyle)
                    prefs.hideIcon = choice.hidesIcon
                    state.objectWillChange.send()
                })
    }
}

/// Clock presets with a live preview; the raw pattern only for Custom.
private struct ClockRows: View {
    @ObservedObject var state: SettingsState
    @State private var custom = SettingsModel.ClockPreset.matching(Preferences.shared.clockFormat) == .custom
    @State private var text = Preferences.shared.clockFormat
    @Environment(\.palette) private var p

    private var pattern: String { Preferences.shared.clockFormat }

    var body: some View {
        // The caption previews what the menu bar shows, ticking while visible.
        TimelineView(.periodic(from: .now, by: ClockFormat(pattern).usesSeconds ? 1 : 15)) { ctx in
            SettingsRow(label: "Clock", caption: Self.preview(pattern, at: ctx.date)) {
                ThemedMenuPicker(selection: preset, options: SettingsModel.ClockPreset.allCases.map { ($0, title($0)) },
                                 width: 170, label: AccessibilityText.settingsClock)
                    .settingsFocusRing(.clock)
            }
        }
        if custom {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Pattern").font(.system(size: 13)).foregroundStyle(p.text)
                    Spacer()
                    ThemedTextField(placeholder: "EEE h:mm a", label: AccessibilityText.settingsClockPattern, text: $text, width: 200, monospaced: true)
                        .settingsFocusRing(.clockPattern)
                        .onChange(of: text) { _, new in Preferences.shared.clockFormat = new }
                }
                Text("Unicode date pattern: EEE weekday, d day, MMM month, h:mm a time, HH:mm 24-hour, ss seconds.")
                    .font(.system(size: 11)).foregroundStyle(p.subtext0).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var preset: Binding<SettingsModel.ClockPreset> {
        Binding(get: { custom ? .custom : SettingsModel.ClockPreset.matching(pattern) },
                set: { new in
                    if new == .custom {
                        custom = true
                        text = pattern
                    } else {
                        custom = false
                        Preferences.shared.clockFormat = new.pattern ?? ""
                        text = Preferences.shared.clockFormat
                    }
                    state.objectWillChange.send()
                })
    }

    static func preview(_ pattern: String, at now: Date) -> String {
        if ClockFormat(pattern).isEmpty { return "No clock text" }
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        df.dateFormat = pattern
        return "Shows “\(df.string(from: now))”"
    }

    private func title(_ preset: SettingsModel.ClockPreset) -> String {
        let df = DateFormatter()
        df.locale = .autoupdatingCurrent
        let sample = SettingsModel.ClockPreset.sampleDate(calendar: .autoupdatingCurrent)
        return preset.title { df.dateFormat = $0; return df.string(from: sample) }
    }
}

private struct AppearanceSettings: View {
    @ObservedObject var state: SettingsState
    @Environment(\.palette) private var p
    private let weekdays = Calendar.autoupdatingCurrent.weekdaySymbols
    private let shortWeekdays = Calendar.autoupdatingCurrent.shortWeekdaySymbols
    private var prefs: Preferences { .shared }

    private var mode: SettingsModel.ThemeMode { .init(prefs.theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "Theme") {
                HStack(spacing: 10) {
                    ForEach(CatppuccinFlavor.allCases, id: \.self) { flavor in
                        FlavorSwatch(flavor: flavor, ringed: mode.ringedFlavor(isDarkMode: isDarkMode) == flavor,
                                     dimmed: mode == .systemColors) {
                            setTheme(SettingsModel.ThemeMode.flavor(flavor).choice)
                        }
                        .settingsFocusRing(.flavor(flavor.displayName), radius: 10)
                    }
                }
                .padding(12)
                SettingsRow(label: "Match macOS appearance", caption: "Latte in Light mode, Mocha in Dark mode") {
                    ThemedSwitch(isOn: Binding(get: { mode == .matchSystem },
                                               set: { setTheme($0 ? .catppuccinAuto : flavorChoice) }),
                                 label: AccessibilityText.settingsMatchSystem)
                        .settingsFocusRing(.matchSystem, radius: 10)
                }
                SettingsRow(label: "Use system colours", caption: "Native macOS colours instead of Catppuccin") {
                    ThemedSwitch(isOn: Binding(get: { mode == .systemColors },
                                               set: { setTheme($0 ? .system : flavorChoice) }),
                                 label: AccessibilityText.settingsSystemColours)
                        .settingsFocusRing(.systemColors, radius: 10)
                }
            }

            SettingsSection(title: "Calendar") {
                SettingsRow(label: "Week starts on") {
                    ThemedMenuPicker(selection: state.binding(\.firstWeekdaySetting),
                                     options: [(0, "System (\(weekdays[Calendar.autoupdatingCurrent.firstWeekday - 1]))")]
                                         + (1...7).map { ($0, weekdays[$0 - 1]) },
                                     width: 160, label: AccessibilityText.settingsWeekStarts)
                        .settingsFocusRing(.weekStarts)
                }
                SettingsRow(label: "Highlighted days", caption: "Shaded columns in the grid") {
                    HStack(spacing: 4) {
                        ForEach(SettingsModel.orderedWeekdays(firstWeekday: prefs.firstWeekday), id: \.self) { wd in
                            DayChip(title: shortWeekdays[wd - 1], isOn: highlighted(wd))
                                .settingsFocusRing(.day(wd), radius: 6)
                        }
                    }
                }
                SettingsRow(label: "Show week numbers") { ThemedSwitch(isOn: state.binding(\.showWeekNumbers), label: AccessibilityText.settingsShowWeekNumbers)
                            .settingsFocusRing(.showWeekNumbers, radius: 10) }
                SettingsRow(label: "Show event dots", caption: "Coloured dots under days with events") {
                    ThemedSwitch(isOn: state.binding(\.showEventDots), label: AccessibilityText.settingsShowEventDots)
                            .settingsFocusRing(.showEventDots, radius: 10)
                }
            }
        }
    }

    private var isDarkMode: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// Turning a mode off lands on the flavour that's showing now.
    private var flavorChoice: ThemeChoice {
        SettingsModel.ThemeMode.flavor(mode.ringedFlavor(isDarkMode: isDarkMode) ?? (isDarkMode ? .mocha : .latte)).choice
    }

    private func setTheme(_ choice: ThemeChoice) {
        prefs.theme = choice
        state.objectWillChange.send()
    }

    private func highlighted(_ wd: Int) -> Binding<Bool> {
        Binding(get: { prefs.highlightedWeekdays.contains(weekday: wd) },
                set: { on in
                    var s = prefs.highlightedWeekdays
                    if on { s.insert(WeekdaySet(weekdays: [wd])) } else { s.remove(WeekdaySet(weekdays: [wd])) }
                    prefs.highlightedWeekdays = s
                    state.objectWillChange.send()
                })
    }
}

/// A flavour card: a miniature of the calendar in that flavour's colours,
/// ringed in the accent colour when selected.
private struct FlavorSwatch: View {
    let flavor: CatppuccinFlavor
    let ringed: Bool
    let dimmed: Bool
    let action: () -> Void
    @Environment(\.palette) private var p

    private func col(_ hex: UInt32) -> Color { Color(nsColor: NSColor(rgba: RGBA(hex: hex))) }

    var body: some View {
        let c = flavor.colors
        Button(action: action) {
            VStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach([c.mauve, c.blue, c.green, c.peach, c.red], id: \.self) { hex in
                            Circle().fill(col(hex)).frame(width: 9, height: 9)
                        }
                    }
                    RoundedRectangle(cornerRadius: 2).fill(col(c.text)).frame(width: 54, height: 5)
                    RoundedRectangle(cornerRadius: 2).fill(col(c.subtext0)).frame(width: 38, height: 5)
                    HStack(spacing: 3) {
                        ForEach(0..<5, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2).fill(i == 2 ? col(c.mauve) : col(c.surface0))
                                .frame(width: 11, height: 9)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(col(c.base)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(col(c.surface0), lineWidth: 1))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(ringed ? p.accent : .clear, lineWidth: 2))
                Text(flavor.displayName).font(.system(size: 12, weight: ringed ? .semibold : .regular))
                    .foregroundStyle(ringed ? p.text : p.subtext0)
            }
            .opacity(dimmed ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .accessibilityLabel(Text("Catppuccin \(flavor.displayName)"))
        .accessibilityAddTraits(ringed ? .isSelected : [])
    }
}

/// A toggleable weekday chip: accent when on, surface0 when off.
private struct DayChip: View {
    let title: String
    @Binding var isOn: Bool
    @Environment(\.palette) private var p

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(title).font(.system(size: 11, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? p.onAccent : p.subtext0)
                .frame(width: 34, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOn ? p.accent : p.surface0))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isOn ? .clear : p.surface1, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .focusable()
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct CalendarSettings: View {
    @ObservedObject var state: SettingsState
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !state.accessGranted {
                SettingsSection {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "lock.fill").foregroundStyle(p.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Glance can’t see your calendars").font(.system(size: 13, weight: .semibold))
                                Text("Turn on Full Access for Glance in System Settings › Privacy & Security › Calendars, then come back here.")
                                    .font(.system(size: 12)).foregroundStyle(p.subtext0).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        HStack {
                            Spacer()
                            AccentButton(title: "Open Privacy Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .settingsFocusRing(.openPrivacySettings, radius: 6)
                        }
                    }
                    .padding(12)
                }
            } else if state.groups.isEmpty {
                SettingsSection {
                    SettingsNote(text: "No calendars found. Add an account in Calendar or System Settings › Internet Accounts.",
                                 symbol: "calendar.badge.exclamationmark")
                }
            }
            ForEach(state.groups, id: \.title) { group in
                let ids = group.calendars.map(\.id)
                let allShown = SettingsModel.allShown(ids, selected: state.selected)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(group.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(p.overlay0)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        AccentLink(title: allShown ? "Hide all" : "Show all",
                                   identifier: "glance.showAll." + group.title,
                                   label: (allShown ? "Hide all" : "Show all") + " in " + group.title) {
                            state.setAll(ids, on: !allShown)
                        }
                            .settingsFocusRing(.showAll(group.title), radius: 4)
                    }
                    .padding(.horizontal, 12)
                    SettingsCard {
                        ForEach(group.calendars) { cal in
                            HStack(spacing: 10) {
                                Circle().fill(Color(nsColor: NSColor(rgba: cal.color))).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cal.title).font(.system(size: 13)).foregroundStyle(p.text).lineLimit(1)
                                    if !cal.allowsModifications {
                                        Text("Read-only").font(.system(size: 11)).foregroundStyle(p.subtext0)
                                    }
                                }
                                Spacer(minLength: 8)
                                ThemedSwitch(isOn: Binding(get: { state.selected.contains(cal.id) },
                                                           set: { state.setCalendar(cal.id, on: $0) }),
                                             label: cal.title + ", " + group.title,
                                             identifier: "glance.calendar." + cal.id)
                                    .settingsFocusRing(.calendar(cal.id), radius: 10)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(minHeight: 40)
                        }
                    }
                }
            }
        }
    }
}

/// The hotkey recorder with an inline clear button.
private struct HotKeyField: View {
    @Binding var combo: KeyCombo?
    @Binding var error: String?
    @State private var recording = false
    @Environment(\.palette) private var p

    var body: some View {
        HotKeyRecorder(combo: $combo, error: $error, recording: $recording, palette: p)
            .frame(width: 160, height: 24)
            .overlay(alignment: .trailing) {
                if combo != nil && !recording {
                    Button { combo = nil; error = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(p.overlay0)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable()
                    .accessibilityLabel(Text(AccessibilityText.settingsClearShortcut))
                    .settingsFocusRing(.clearHotKey, radius: 10)
                    .help("Clear the shortcut")
                    .padding(.trailing, 2)
                }
            }
    }
}

/// Click, then press a shortcut. Esc cancels, Delete clears.
struct HotKeyRecorder: NSViewRepresentable {
    @Binding var combo: KeyCombo?
    @Binding var error: String?
    @Binding var recording: Bool
    var palette: SettingsPalette

    func makeNSView(context: Context) -> RecorderView {
        let v = RecorderView()
        v.onChange = { combo = $0; error = nil }
        v.onError = { error = $0 }
        v.onRecording = { recording = $0 }
        return v
    }

    func updateNSView(_ v: RecorderView, context: Context) {
        v.combo = combo
        v.palette = palette
    }

    @MainActor
    final class RecorderView: NSView {
        var combo: KeyCombo? { didSet { needsDisplay = true } }
        var palette: SettingsPalette? { didSet { needsDisplay = true } }
        var onChange: ((KeyCombo?) -> Void)?
        var onError: ((String) -> Void)?
        var onRecording: ((Bool) -> Void)?
        private var recording = false { didSet { needsDisplay = true; if recording != oldValue { onRecording?(recording) } } }

        override var acceptsFirstResponder: Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { AccessibilityText.settingsShowOrHideCalendar }
        override func accessibilityHelp() -> String? { AccessibilityText.settingsHotKeyHelp }
        override func accessibilityValue() -> Any? {
            if recording { return "Press keys…" }
            if let combo { return combo.displayString(characterForKeyCode: KeyboardLayout.character(for:)) }
            return "Record Shortcut"
        }
        override func accessibilityPerformPress() -> Bool {
            guard let window else { return false }
            window.makeFirstResponder(self)
            recording = true
            HotKeyCenter.shared.unregister()
            return true
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            recording = true
            // Release the current hotkey so pressing it records instead of firing.
            HotKeyCenter.shared.unregister()
        }

        override func resignFirstResponder() -> Bool {
            stopRecording()
            return super.resignFirstResponder()
        }

        private func stopRecording() {
            guard recording else { return }
            recording = false
            HotKeyCenter.shared.register(Preferences.shared.hotKey)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }

        override func keyDown(with event: NSEvent) {
            guard recording else {
                if event.keyCode == 49 || event.keyCode == 36 { mouseDown(with: event) } else { super.keyDown(with: event) }
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53, flags.isEmpty { stopRecording(); return }             // Esc
            if event.keyCode == 51 || event.keyCode == 117, flags.isEmpty {               // Delete
                stopRecording()
                onChange?(nil)
                return
            }
            let c = KeyCombo(keyCode: UInt32(event.keyCode), carbonModifiers: KeyboardLayout.carbonModifiers(flags))
            guard c.isValidGlobalHotKey else {
                onError?("Add ⌘, ⌥ or ⌃ so the shortcut doesn’t interfere with typing.")
                return
            }
            recording = false
            onChange?(c)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let p = palette else { return }
            let ring: CGFloat = recording ? 2 : 1
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: ring / 2, dy: ring / 2), xRadius: 6, yRadius: 6)
            NSColor(p.surface0).setFill()
            path.fill()
            NSColor(recording ? p.accent : p.surface1).setStroke()
            path.lineWidth = ring
            path.stroke()
            let text: String
            let colour: NSColor
            if recording { text = "Press keys…"; colour = NSColor(p.accent) }
            else if let combo { text = combo.displayString(characterForKeyCode: KeyboardLayout.character(for:)); colour = NSColor(p.text) }
            else { text = "Record Shortcut"; colour = NSColor(p.subtext0) }
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: combo != nil && !recording ? .medium : .regular),
                                                        .foregroundColor: colour]
            let size = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}
