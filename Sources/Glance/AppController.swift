import AppKit
import GlanceCore
import os

private let log = Logger(subsystem: "com.steveafrost.Glance", category: "app")

/// Wires the status item, calendar window, data model, timers and settings together.
@MainActor
final class AppController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let prefs = Preferences.shared
    private let reviewPrompt = ReviewPrompt()
    private let model = CalendarModel()
    private let status = StatusItemController()
    private let window = PopoverWindow()
    private let content: CalendarContentView
    private var settings: SettingsWindowController?
    private var editorPanel: PopoverWindow?
    private var editorController: EventEditorController?
    private var editorShown: Bool { editorPanel?.isVisible == true }

    private var month: MonthKey
    private var selected: DayKey
    private var today: DayKey
    private var lastPlacement: PopoverPlacement.Result?
    private var hiddenAt: Date?
    private var meeting = MeetingSchedule.State(activeEventID: nil, nextChange: nil)
    private var clockTimer: Timer?
    private var meetingTimer: Timer?
    private var searchOpen = false
    private var searchLoaded = false
    private var searchEvents: [EventSnapshot] = []
    private var searchMatches: [EventSnapshot] = []
    private var searchSelectedIndex: Int?
    private var searchNow = Date()
    /// QA only: `--qa-now YYYY-MM-DDTHH:MM` fixes Up next and search time in demo runs.
    private var qaNow: Date?
    private var searchGeneration = 0
    private var searchTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var announcedMonth: MonthKey?
    private var lastSearchCountMessage: String?
    private var searchCountMessage = ""
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var referenceItem: NSStatusItem?
    /// `--keep-open`: don't hide on losing focus (for screenshots while testing).
    private let keepOpenForQA = ProcessInfo.processInfo.arguments.contains("--keep-open")
    /// `--qa-passive`: show without becoming the key window, so typing in
    /// other apps never lands in Glance during QA (QA keys still reach the grid).
    private let passiveForQA = ProcessInfo.processInfo.arguments.contains("--qa-passive")

    override init() {
        if ProcessInfo.processInfo.arguments.contains("--qa-keys") {
            NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
        }
        let cal = Calendar.autoupdatingCurrent
        let t = DayKey(date: Date(), calendar: cal)
        today = t
        selected = t
        month = t.monthKey
        let grid = MonthGridView(model: .init(grid: MonthGrid(month: t.monthKey, firstWeekday: Preferences.shared.firstWeekday),
                                              selected: t, today: t, highlighted: Preferences.shared.highlightedWeekdays,
                                              dots: [:], geometry: GridGeometry(showsWeekNumbers: Preferences.shared.showWeekNumbers,
                                                                    rows: MonthGrid(month: t.monthKey, firstWeekday: Preferences.shared.firstWeekday).visibleRows)))
        content = CalendarContentView(grid: grid)
        super.init()
    }

    // MARK: Startup

    func start() {
        reviewPrompt.recordLaunch()
        window.delegate = self
        window.onCancel = { [weak self] in self?.handleCancel() }
        window.frameView.addSubview(content)

        status.onClick = { [weak self] in self?.toggleCalendar() }
        status.onOpenSettings = { [weak self] in self?.openSettings(nil) }
        model.onChange = { [weak self] in self?.dataChanged() }
        HotKeyCenter.shared.onPress = { [weak self] in self?.toggleCalendar() }
        if let message = HotKeyCenter.shared.register(prefs.hotKey) { log.error("hotkey: \(message, privacy: .public)") }
        if ProcessInfo.processInfo.arguments.contains("--qa-hotkey") {
            // QA: ⌃⌥⌘G for this run only (not saved).
            let combo = KeyCombo(keyCode: 5, carbonModifiers: KeyCombo.cmdKey | KeyCombo.optionKey | KeyCombo.controlKey)
            log.notice("qa hotkey register: \(HotKeyCenter.shared.register(combo) ?? "ok", privacy: .public)")
        }

        wireContent()
        installPopoverKeyMonitor()
        applyTheme()
        observeSystem()
        scheduleClockTick()
        Task { await model.start(); refreshAll() }

        let args = ProcessInfo.processInfo.arguments
        if args.contains("--reference-symbol") { addReferenceSymbolItem() }
        if args.contains("--print-geometry") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                log.notice("geometry \(self.status.geometryDescription(), privacy: .public)")
            }
        }
        if let i = args.firstIndex(of: "--qa-keys"), i + 1 < args.count {
            // QA: after showing, feed key events (e.g. "right,shift+down,return") through the panel.
            let script = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.sendQAKeys(script) }
        }
        if let i = args.firstIndex(of: "--qa-day"), i + 1 < args.count {
            // QA: start on this day (YYYY-MM-DD) instead of today, with no key presses.
            let p = args[i + 1].split(separator: "-").compactMap { Int($0) }
            if p.count == 3 {
                selected = DayKey(year: p[0], month: p[1], day: p[2])
                month = selected.monthKey
            }
        }
        if let i = args.firstIndex(of: "--qa-today"), i + 1 < args.count {
            // QA: use this day as today in demo runs, so a fixed month shows both today and the selected day.
            let p = args[i + 1].split(separator: "-").compactMap { Int($0) }
            if p.count == 3 { today = DayKey(year: p[0], month: p[1], day: p[2]) }
        }
        if let i = args.firstIndex(of: "--qa-now"), i + 1 < args.count {
            // QA: fixed clock for Up next and search, so March 2026 demo data is current.
            let p = args[i + 1].split(whereSeparator: { "-:T".contains($0) }).compactMap { Int($0) }
            if p.count >= 5 {
                var c = Calendar(identifier: .gregorian)
                c.timeZone = .autoupdatingCurrent
                qaNow = c.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4]))
            }
        }
        if let flagIndex = args.firstIndex(of: "--qa-only-calendars"), flagIndex + 1 < args.count {
            // QA: show only calendars whose title matches this comma-separated
            // list, so screenshots for the README contain no personal data.
            // Overrides the saved selection for this launch only.
            model.qaOnlyCalendarTitles = Set(
                args[flagIndex + 1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            )
        }
        // First run (calendar permission never asked): open the calendar
        // under the icon so a new user sees where Glance lives, next to the
        // permission prompt.
        let firstRun = EventRepository.authorization == .notDetermined && !args.contains { $0.hasPrefix("--qa") }
        if args.contains("--show") || firstRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showCalendar() }
        }
    }

    private func sendQAKeys(_ script: String) {
        let codes: [String: (UInt16, String)] = [
            "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "down": (125, "\u{F701}"), "up": (126, "\u{F700}"),
            "return": (36, "\r"), "escape": (53, "\u{1b}"), "space": (49, " "), "comma": (43, ","),
            "tab": (48, "\t"), "delete": (51, "\u{8}"),
        ]
        var delay = 0.0
        for token in script.split(separator: ",") {
            var parts = token.split(separator: "+").map(String.init)
            let key = parts.removeLast()
            var flags: NSEvent.ModifierFlags = []
            if parts.contains("shift") { flags.insert(.shift) }
            if parts.contains("cmd") { flags.insert(.command) }
            if key.hasPrefix("tab-") {
                // Switch the Settings tab: tab-general, tab-appearance, tab-calendars.
                let name = String(key.dropFirst(4))
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.settings?.selectTab(named: name)
                    log.notice("qa \(String(token), privacy: .public)")
                }
                delay += 0.8
                continue
            }
            if let dump = qaDumpAction(for: key) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { dump.run() }
                delay += dump.delay
                continue
            }
            if key == "edit-first" {
                // Open the editor on the first timed agenda event (no changes are saved).
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    let first = self.content.agenda.rows.lazy.compactMap { row -> EventSnapshot? in
                        if case .event(let e, _) = row, !e.isAllDay { return e }
                        return nil
                    }.first
                    if let first { self.edit(first) }
                    log.notice("qa edit-first \(first != nil)")
                }
                delay += 0.6
                continue
            }
            if key.hasPrefix("swipe") {
                // "swipe-left" / "swipe-right": a phased trackpad gesture plus momentum, fingers moving that way.
                let fingersLeft = key == "swipe-left"
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    log.notice("qa \(String(token), privacy: .public)")
                    for e in Self.qaSwipeEvents(fingersLeft: fingersLeft) { self.content.grid.scrollWheel(with: e) }
                    log.notice("qa state month=\(self.month.description, privacy: .public)")
                }
                delay += 0.4
                continue
            }
            let (code, chars) = codes[key] ?? (0, key)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                // Keys go to the key window (the editor when it is open).
                let target = NSApp.keyWindow ?? self.settings?.window ?? self.window
                guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                          windowNumber: target.windowNumber, context: nil, characters: chars,
                                                          charactersIgnoringModifiers: flags.contains(.shift) ? chars.uppercased() : chars,
                                                          isARepeat: false, keyCode: code) else { return }
                log.notice("qa key \(String(token), privacy: .public)")
                let settingsKeys = ["tab", "space", "return", "up", "down", "left", "right"]
                if key == "tab" || (self.settings?.window?.isVisible == true && settingsKeys.contains(key)) {
                    NSApp.postEvent(e, atStart: false)
                } else {
                    target.sendEvent(e)
                }
                log.notice("qa state month=\(self.month.description, privacy: .public) selected=\(self.selected.description, privacy: .public) visible=\(self.window.isVisible) editor=\(self.editorShown) settings=\(self.settings?.window?.isVisible == true)")
            }
            delay += 0.4
        }
    }

    /// A `--qa-keys` token that renders something offscreen, or nil.
    ///
    /// The dumps go through `cacheDisplay`, so they need no Screen Recording
    /// permission and, with `--qa-demo-data`, no calendar data either.
    private func qaDumpAction(for key: String) -> (delay: Double, run: @MainActor () -> Void)? {
        switch key {
        case "dump-grid":
            return (delay: 0.5, run: { [weak self] in
                guard let self else { return }
                self.content.grid.publishQADump(background: self.colors.background)
                log.notice("qa dump-grid \(self.content.grid.model.grid.month.description, privacy: .public)")
            })
        case "dump-popover":
            let outPath = ProcessInfo.processInfo.environment["GLANCE_QA_OUT"]
            return (delay: 1.0, run: { [weak self] in
                guard let self else { return }
                self.content.layoutSubtreeIfNeeded()
                self.content.printQAPopoverSummary(surface: "popover")
                qaPrintAccessibilityTree(root: self.window, surface: "popover")
                self.content.publishPopoverDump(background: self.colors.background, path: outPath)
            })
        case "dump-quickadd-message":
            return (delay: 1.0, run: { [weak self] in self?.qaDumpQuickAddMessage() })
        case "dump-search":
            return (delay: 1.0, run: { [weak self] in self?.qaDumpSearch() })
        case "dump-upnext-join":
            return (delay: 1.0, run: { [weak self] in self?.qaDumpUpNext(.join) })
        case "dump-upnext-now":
            return (delay: 1.0, run: { [weak self] in self?.qaDumpUpNext(.now) })
        case "dump-upnext-empty":
            return (delay: 1.0, run: { [weak self] in self?.qaDumpUpNext(.empty) })
        case "dump-editor-repeat-alert":
            return (delay: 0.8, run: { [weak self] in
                self?.qaDumpEditor(repeatPreset: .weekly, alertPreset: .minutes10,
                                   title: "Weekly planning", surface: "editor-repeat-alert")
            })
        case "dump-editor-custom":
            return (delay: 0.8, run: { [weak self] in
                self?.qaDumpEditor(repeatPreset: .custom, alertPreset: .custom,
                                   title: "Existing custom rule", surface: "editor-custom")
            })
        case "popover-save-create":
            return (delay: 0.5, run: { [weak self] in Task { await self?.runPopoverSaveCreateQA() } })
        case "popover-save-edit":
            return (delay: 0.5, run: { [weak self] in Task { await self?.runPopoverSaveEditQA() } })
        case "popover-save-delete":
            return (delay: 0.5, run: { [weak self] in Task { await self?.runPopoverSaveDeleteQA() } })
        case "popover-keyboard-test":
            return (delay: 0.5, run: { [weak self] in Task { await self?.runPopoverKeyboardQA() } })
        case "popover-quickadd-natural":
            return (delay: 0.5, run: { [weak self] in Task { await self?.runPopoverQuickAddNaturalQA() } })
        case "settings-keyboard-test":
            return (delay: 0.5, run: { [weak self] in self?.runSettingsKeyboardQA() })
        case "settings-calendar-keyboard-test":
            return (delay: 0.5, run: { [weak self] in self?.runSettingsCalendarKeyboardQA() })
        case "dump-settings":
            return (delay: 1.0, run: { [weak self] in
                guard let self, let window = self.settings?.window else {
                    log.notice("qa dump-settings: no settings window")
                    return
                }
                let tab = self.settings?.currentTabName ?? "unknown"
                let surface = "settings-" + tab
                let frame = window.frame
                qaWriteSummary("QA_SUMMARY surface=" + surface)
                qaWriteSummary("QA_SUMMARY kind=settings")
                qaWriteSummary("QA_SUMMARY window_width=" + String(Int(frame.width.rounded())))
                qaWriteSummary("QA_SUMMARY window_height=" + String(Int(frame.height.rounded())))
                qaWriteSummary("QA_SUMMARY window_title=" + window.title)
                qaWriteSummary("QA_SUMMARY window_padding_height=0")
                qaWriteSummary("QA_SUMMARY arrow_height=0")
                qaPrintAccessibilityTree(root: window, surface: surface)
                WindowQADump.publish(window, label: surface)
            })
        case "dump-editor":
            // Pair with `edit-first`: opening the editor awaits an async draft,
            // so the panel appears an indeterminate moment later. Poll for it
            // rather than guessing a delay.
            return (delay: 0.5, run: { [weak self] in
                self?.dumpEditorWhenReady(attempts: 20)
            })
        default:
            return nil
        }
    }

    /// QA only: drive the Settings window with app-local key events and report
    /// the real accessibility focus and preferences after each step.
    private func qaPostSettingsKey(_ keyCode: UInt16, shift: Bool = false) {
        guard let window = settings?.window else { return }
        var flags: NSEvent.ModifierFlags = []
        if shift { flags.insert(.shift) }
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: " ", charactersIgnoringModifiers: " ",
                                           isARepeat: false, keyCode: keyCode) else { return }
        NSApp.postEvent(event, atStart: false)
        if let queued = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(0.04),
                                        inMode: .default, dequeue: true) {
            NSApp.sendEvent(queued)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    }

    /// Post one app-local key event through the application queue and normal event loop. QA only.
    private func qaPostPopoverKey(_ keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) async {
        let target: NSWindow = NSApp.keyWindow ?? window
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: target.windowNumber, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: keyCode) else { return }
        NSApp.postEvent(event, atStart: false)
        if let queued = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(0.05),
                                        inMode: .default, dequeue: true) {
            NSApp.sendEvent(queued)
        }
        try? await Task.sleep(nanoseconds: 60_000_000)
    }

    private func qaPostPopoverReturnAfter(_ delay: TimeInterval) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let target: NSWindow = NSApp.modalWindow ?? NSApp.windows.first(where: { $0.isVisible && $0 !== self.window && $0 !== self.editorPanel }) ?? NSApp.keyWindow ?? self.window
                target.makeKey()
                let wins = NSApp.windows.map { "\(type(of: $0)):\($0.windowNumber):\($0.isVisible ? 1 : 0)" }.joined(separator: ",")
                qaWriteSummary("QA_KEY|stage=alert|target=\(target.windowNumber)|modal=\(NSApp.modalWindow?.windowNumber ?? -1)|key=\(NSApp.keyWindow?.windowNumber ?? -1)|windows=\(wins)")
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: target.windowNumber, context: nil,
                                                   characters: "\r", charactersIgnoringModifiers: "\r",
                                                   isARepeat: false, keyCode: 36) else { return }
                func defaultButton(in view: NSView?) -> NSButton? {
                    guard let view else { return nil }
                    if let button = view as? NSButton, button.keyEquivalent == "\r" || button.title == "Delete" { return button }
                    for sub in view.subviews {
                        if let button = defaultButton(in: sub) { return button }
                    }
                    return nil
                }
                if let button = defaultButton(in: target.contentView) {
                    if !button.performKeyEquivalent(with: event) {
                        button.performClick(nil)
                    }
                } else if !target.performKeyEquivalent(with: event) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    private func qaTypePopoverText(_ text: String) async {
        for ch in text {
            if ch == " " {
                await qaPostPopoverKey(49, characters: " ")
            } else {
                await qaPostPopoverKey(0, characters: String(ch), modifiers: ch.isUppercase ? [.shift] : [])
            }
        }
    }

    private func qaWaitPopover(_ condition: () -> Bool, attempts: Int = 100) async {
        for _ in 0..<attempts {
            if condition() { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    private func qaPopoverFocusName() -> String {
        if editorShown {
            return editorController?.qaTitleFocused == true ? "editor-title" : "editor"
        }
        guard let responder = window.firstResponder as? NSView else { return "none" }
        if searchOpen, isFocus(responder, on: content.search.field) { return "search" }
        if isFocus(responder, on: content.quickAdd.field) { return "quickadd" }
        if isFocus(responder, on: content.grid) { return "grid" }
        if let join = content.upNext.focusTarget, isFocus(responder, on: join) { return "join" }
        if isFocus(responder, on: content.agenda.focusTarget) { return "agenda" }
        return "other"
    }

    private func qaAgendaTitles() -> String {
        var titles: [String] = []
        for row in content.agenda.rows {
            if case .event(let e, _) = row { titles.append(e.title) }
        }
        return titles.joined(separator: ",")
    }

    private func qaKeyLine(_ stage: String) -> String {
        var agendaEvents = 0
        for row in content.agenda.rows {
            if case .event = row { agendaEvents += 1 }
        }
        let joinLabel = content.upNext.focusTarget?.accessibilityLabel() ?? ""
        let selected = searchSelectedIndex.map(String.init) ?? ""
        let selectedTitle = searchSelectedIndex.flatMap { $0 < searchMatches.count ? searchMatches[$0].title : nil } ?? ""
        let editorState = editorShown ? (editorController?.qaKeyState() ?? "") : "title=|start=|end=|repeat=|alert=|calendar=|editor_title_focused=0"
        let parts = [
            "QA_KEY",
            "stage=\(stage)",
            "focus=\(qaPopoverFocusName())",
            "visible=\(window.isVisible ? 1 : 0)",
            "search=\(searchOpen ? 1 : 0)",
            "query=\(content.search.field.stringValue)",
            "matches=\(searchMatches.count)",
            "selected=\(selected)",
            "selected_title=\(selectedTitle)",
            "quickadd=\(content.quickAdd.field.stringValue)",
            "quickadd_visible=\(content.quickAdd.isHidden ? 0 : 1)",
            "quickadd_message=\(content.quickAdd.messageLabel.isHidden ? "" : content.quickAdd.messageLabel.stringValue)",
            "agenda_events=\(agendaEvents)",
            "agenda_titles=\(qaAgendaTitles())",
            "grid_selected=\(content.grid.model.eventCounts[self.selected] ?? 0)",
            "editor=\(editorShown ? 1 : 0)",
            "focus_label=\(joinLabel)",
            editorState,
        ]
        return parts.joined(separator: "|")
    }

    private func qaLogStore(_ stage: String) {
        let lines = model.qaStore?.qaRecordLines() ?? []
        qaWriteSummary("QA_KEY|stage=\(stage)|count=\(lines.count)|records=\(lines.joined(separator: ";"))")
    }

    private func runPopoverSaveCreateQA() async {
        guard window.isVisible else { qaWriteSummary("QA_KEY|stage=error|error=no popover"); return }
        func log(_ stage: String) { qaWriteSummary(qaKeyLine(stage)) }
        let beforeGrid = content.grid.model.eventCounts[selected] ?? 0
        log("initial")
        await qaPostPopoverKey(48, characters: "\t")
        await qaPostPopoverKey(48, characters: "\t")
        await qaPostPopoverKey(48, characters: "\t")
        log("quickadd-focus")
        await qaTypePopoverText("Standup every day 9:00"); log("quickadd-typed")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("editor-opened")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { !self.editorShown && (self.content.grid.model.eventCounts[self.selected] ?? 0) == beforeGrid + 1 }
        log("create-saved")
        qaLogStore("create-store")
        log("final")
    }

    private func runPopoverSaveEditQA() async {
        guard window.isVisible else { qaWriteSummary("QA_KEY|stage=error|error=no popover"); return }
        func log(_ stage: String) { qaWriteSummary(qaKeyLine(stage)) }
        log("initial")
        await qaPostPopoverKey(3, characters: "f", modifiers: [.command])
        await qaWaitPopover { self.searchOpen }
        await qaTypePopoverText("Dentist")
        await qaWaitPopover { self.searchLoaded && !self.searchMatches.isEmpty }
        log("search-typed")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("editor-opened")
        await qaPostPopoverKey(0, characters: "a", modifiers: [.command])
        await qaTypePopoverText("Dentist edited"); log("title-typed")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { !self.editorShown && self.qaAgendaTitles().contains("Dentist edited") }
        log("edit-saved")
        qaLogStore("edit-store")
        log("final")
    }

    private func runPopoverSaveDeleteQA() async {
        guard window.isVisible else { qaWriteSummary("QA_KEY|stage=error|error=no popover"); return }
        func log(_ stage: String) { qaWriteSummary(qaKeyLine(stage)) }
        log("initial")
        await qaPostPopoverKey(3, characters: "f", modifiers: [.command])
        await qaWaitPopover { self.searchOpen }
        await qaTypePopoverText("Dentist")
        await qaWaitPopover { self.searchLoaded && !self.searchMatches.isEmpty }
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("editor-opened")
        qaPostPopoverReturnAfter(0.8)
        log("delete-before")
        await qaPostPopoverKey(48, characters: "\t")
        await qaPostPopoverKey(51, characters: "\u{8}", modifiers: [.command])
        await qaWaitPopover { !self.editorShown }
        await qaWaitPopover { !self.qaAgendaTitles().isEmpty && !self.content.quickAdd.isHidden }
        log("delete-done")
        qaLogStore("delete-store")
        log("final")
    }

    /// QA only: prove a natural-language quick add line with a weekday repeat
    /// and a #calendar name fills the editor through the real quick add path.
    private func runPopoverQuickAddNaturalQA() async {
        guard window.isVisible else {
            qaWriteSummary("QA_KEY|stage=error|error=no popover")
            return
        }
        func log(_ stage: String) { qaWriteSummary(qaKeyLine(stage)) }
        log("initial")
        window.makeFirstResponder(content.quickAdd.field)
        content.quickAdd.clear()
        await qaTypePopoverText("Standup weekdays 9:00 #Personal")
        log("quickadd-typed")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("editor-opened")
        await qaPostPopoverKey(53, characters: "\u{1b}")
        await qaWaitPopover { !self.editorShown }
        log("escaped")
        log("final")
    }

    private func runPopoverKeyboardQA() async {
        guard window.isVisible else {
            qaWriteSummary("QA_KEY|stage=error|error=no popover")
            return
        }
        func log(_ stage: String) { qaWriteSummary(qaKeyLine(stage)) }
        log("initial")
        // d) Up next Join is reachable by Tab and Shift-Tab; never press Space on it.
        await qaPostPopoverKey(48, characters: "\t"); log("join-tab")
        await qaPostPopoverKey(48, characters: "\t"); log("agenda-after-join")
        await qaPostPopoverKey(48, characters: "\t", modifiers: [.shift]); log("join-shift-tab")
        await qaPostPopoverKey(48, characters: "\t", modifiers: [.shift]); log("grid-after-join")
        // a) Tab from the grid reaches quick add; type the line and open the editor.
        await qaPostPopoverKey(48, characters: "\t"); log("quickadd-tab-1")
        await qaPostPopoverKey(48, characters: "\t"); log("quickadd-tab-2")
        await qaPostPopoverKey(48, characters: "\t"); log("quickadd-tab-3")
        await qaTypePopoverText("Dentist Fri 14:00"); log("quickadd-typed")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("quickadd-editor")
        // b) Esc closes the editor, keeps the popover, returns focus to the grid.
        await qaPostPopoverKey(53, characters: "\u{1b}")
        await qaWaitPopover { !self.editorShown }
        log("quickadd-esc")
        // c) Cmd-F opens search; type lunch; move Down and Up; Return opens its event.
        await qaPostPopoverKey(3, characters: "f", modifiers: [.command])
        await qaWaitPopover { self.searchOpen }
        log("search-open")
        await qaTypePopoverText("lunch")
        await qaWaitPopover { self.searchLoaded && !self.searchMatches.isEmpty }
        log("search-typed")
        await qaPostPopoverKey(125, characters: "\u{F701}"); log("search-down")
        await qaPostPopoverKey(126, characters: "\u{F700}"); log("search-up")
        await qaPostPopoverKey(36, characters: "\r")
        await qaWaitPopover { self.editorShown }
        log("search-return-editor")
        await qaPostPopoverKey(53, characters: "\u{1b}")
        await qaWaitPopover { !self.editorShown }
        log("search-editor-esc")
        // e) Esc in a non-empty search closes search only, not the popover.
        await qaPostPopoverKey(3, characters: "f", modifiers: [.command])
        await qaWaitPopover { self.searchOpen }
        await qaTypePopoverText("lunch")
        await qaWaitPopover { self.searchLoaded && !self.searchMatches.isEmpty }
        log("search-esc-before")
        await qaPostPopoverKey(53, characters: "\u{1b}")
        log("search-esc")
        log("final")
    }

    private func runSettingsCalendarKeyboardQA() {
        guard let settings, let window = settings.window, window.isVisible else {
            qaWriteSummary("QA_KEY|stage=error|error=no settings window")
            return
        }
        func log(_ stage: String) { qaWriteSummary(settings.qaKeyboardSnapshot(stage: stage)) }
        func tab() { qaPostSettingsKey(48) }
        log("initial")
        tab(); log("focus-general")
        tab(); log("focus-appearance")
        tab(); log("focus-calendars")
        tab(); log("focus-group-acme")
        tab(); log("focus-work-acme")
        tab(); log("focus-group-studio")
        tab(); log("focus-work-studio")
        qaPostSettingsKey(48, shift: true); log("shift-tab-group-studio")
        qaPostSettingsKey(48, shift: true); log("shift-tab-work-acme")
        tab(); log("tab-group-studio-again")
        tab(); log("tab-work-studio-again")
        qaPostSettingsKey(49); log("work-studio-off")
        qaPostSettingsKey(49); log("work-studio-on")
        qaPostSettingsKey(48, shift: true); log("focus-group-studio-hide")
        qaPostSettingsKey(49); log("group-studio-hide-all")
        qaPostSettingsKey(49); log("group-studio-show-all")
        log("final")
    }

    private func runSettingsKeyboardQA() {
        guard let settings, let window = settings.window, window.isVisible else {
            qaWriteSummary("QA_KEY|stage=error|error=no settings window")
            return
        }
        func log(_ stage: String) { qaWriteSummary(settings.qaKeyboardSnapshot(stage: stage)) }
        func focus(_ target: String, limit: Int = 80) {
            for _ in 0..<limit {
                if settings.qaFocusName() == target { return }
                qaPostSettingsKey(48)
            }
        }
        func repeatKey(_ code: UInt16, count: Int) {
            for _ in 0..<count { qaPostSettingsKey(code) }
        }
        log("initial")
        qaPostSettingsKey(48); log("tab-general")
        qaPostSettingsKey(48); log("tab-appearance")
        qaPostSettingsKey(48); log("tab-calendars")
        qaPostSettingsKey(48, shift: true); log("shift-tab-appearance")
        qaPostSettingsKey(49); log("activate-appearance")
        qaPostSettingsKey(48); qaPostSettingsKey(49); log("activate-general")
        focus("Calendars"); qaPostSettingsKey(49); log("activate-calendars")
        qaPostSettingsKey(48); qaPostSettingsKey(49); log("activate-general-again")
        focus("Meeting lead time"); log("lead-initial")
        qaPostSettingsKey(126); log("lead-up")
        qaPostSettingsKey(125); log("lead-down")
        repeatKey(126, count: 40); log("lead-max")
        qaPostSettingsKey(126); log("lead-max-still")
        repeatKey(125, count: 40); log("lead-min")
        qaPostSettingsKey(125); log("lead-min-still")
        repeatKey(126, count: 5); log("lead-restored")
        focus("Open at the top right of the screen"); log("top-right-initial")
        qaPostSettingsKey(49); log("top-right-space")
        qaPostSettingsKey(49); log("top-right-restored")
        focus("Agenda length"); log("agenda-initial")
        qaPostSettingsKey(126); log("agenda-up")
        qaPostSettingsKey(125); log("agenda-down")
        repeatKey(125, count: 20); log("agenda-min")
        qaPostSettingsKey(125); log("agenda-min-still")
        repeatKey(126, count: 40); log("agenda-max")
        qaPostSettingsKey(126); log("agenda-max-still")
        repeatKey(125, count: 24); log("agenda-restored")
        focus("Appearance"); qaPostSettingsKey(49); log("appearance-tab-selected")
        focus("Show week numbers"); log("week-numbers-initial")
        qaPostSettingsKey(49); log("week-numbers-space")
        qaPostSettingsKey(49); log("week-numbers-restored")
        focus("Calendars"); qaPostSettingsKey(49); log("calendars-tab-selected")
        focus("Personal, Demo"); log("personal-initial")
        qaPostSettingsKey(49); log("personal-off")
        qaPostSettingsKey(49); log("personal-restored")
        log("final")
    }

    /// Render the editor once its async draft has resolved. QA only.
    private func dumpEditorWhenReady(attempts: Int, surface: String = "editor") {
        guard let panel = editorPanel else {
            guard attempts > 0 else {
                log.notice("qa dump-editor: no editor panel")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.dumpEditorWhenReady(attempts: attempts - 1, surface: surface)
            }
            return
        }
        // Give the panel one layout pass so its views have real sizes.
        panel.displayIfNeeded()
        // The editor focuses the title field and selects its text. Keep the focus
        // ring but drop the selection, which looks like a highlight in a still.
        if let field = panel.firstResponder as? NSTextView {
            field.setSelectedRange(NSRange(location: field.string.count, length: 0))
        }
        printQAEditorSummary(panel: panel, surface: surface)
        qaPrintAccessibilityTree(root: panel, surface: surface)
        WindowQADump.publish(panel, label: surface)
    }

    private enum QAUpNextState {
        case join, now, empty

        var surface: String {
            switch self {
            case .join: "upnext-join"
            case .now: "upnext-now"
            case .empty: "upnext-empty"
            }
        }
    }

    private func qaFinishPopoverDump(surface: String) {
        if window.isVisible { positionWindow(initial: false) }
        content.needsLayout = true
        content.layoutSubtreeIfNeeded()
        content.printQAPopoverSummary(surface: surface)
        qaPrintAccessibilityTree(root: window, surface: surface)
        let outPath = ProcessInfo.processInfo.environment["GLANCE_QA_OUT"]
        content.publishPopoverDump(background: colors.background, path: outPath)
    }

    private func qaDumpQuickAddMessage() {
        content.quickAdd.field.stringValue = "Dentist at 25:00"
        content.quickAdd.showMessage(QuickAddError.invalidTime.localizedDescription)
        window.makeFirstResponder(content.quickAdd.field)
        qaFinishPopoverDump(surface: "quickadd-message")
    }

    private func qaDumpSearch() {
        let calendar = model.calendar
        let demo = DemoData.events(in: MonthKey(year: DemoData.year, month: DemoData.month),
                                   calendarIDs: nil, calendar: calendar).values.flatMap { $0 }
        searchOpen = true
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        searchEvents = demo
        searchLoaded = true
        searchNow = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12, minute: 0)) ?? Date()
        content.search.field.stringValue = "lunch"
        content.quickAdd.clearMessage()
        content.searching = true
        content.showsSearchResults = false
        applySearchQuery()
        window.makeFirstResponder(content.search.field)
        qaFinishPopoverDump(surface: "search")
    }

    private func qaDumpUpNext(_ state: QAUpNextState) {
        let calendar = model.calendar
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: hour, minute: minute)) ?? Date()
        }
        let event: EventSnapshot?
        let now: Date
        switch state {
        case .join:
            event = EventSnapshot(eventIdentifier: "qa-upnext-join", title: "Standup",
                                  start: at(8, 30), end: at(9, 0), calendarID: DemoData.workID,
                                  calendarTitle: "Work", color: RGBA(hex: 0x1E66F5),
                                  meetingURL: URL(string: "https://meet.google.com/abc-defg-hij"), isEditable: false)
            now = at(8, 0)
        case .now:
            event = EventSnapshot(eventIdentifier: "qa-upnext-now", title: "Write release notes",
                                  start: at(10, 0), end: at(12, 0), calendarID: DemoData.workID,
                                  calendarTitle: "Work", color: RGBA(hex: 0x1E66F5), isEditable: false)
            now = at(11, 0)
        case .empty:
            event = nil
            now = at(11, 0)
        }
        content.upNext.set(event: event, now: now, calendar: calendar)
        qaFinishPopoverDump(surface: state.surface)
    }

    private func qaDumpEditor(repeatPreset: RepeatPreset, alertPreset: AlertPreset, title: String, surface: String) {
        let calendar = model.calendar
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 10, minute: 0)) ?? Date()
        let draft = EventDraft(eventIdentifier: repeatPreset == .custom ? "qa-custom" : nil,
                               isRecurring: repeatPreset == .custom, title: title, isAllDay: false,
                               start: start, end: start.addingTimeInterval(3600),
                               calendarID: DemoData.workID,
                               repeatPreset: repeatPreset, alertPreset: alertPreset)
        presentEditor(draft, editable: true, anchor: content.grid, rect: content.grid.bounds)
        dumpEditorWhenReady(attempts: 20, surface: surface)
    }

    private func printQAEditorSummary(panel: NSWindow, surface: String) {
        let frame = panel.frame
        let view = panel.contentView?.superview ?? panel.contentView
        let editorHeight = Int((view?.bounds.height ?? frame.height).rounded())
        qaWriteSummary("QA_SUMMARY surface=\(surface)")
        qaWriteSummary("QA_SUMMARY kind=editor")
        qaWriteSummary("QA_SUMMARY window_width=\(Int(frame.width.rounded()))")
        qaWriteSummary("QA_SUMMARY window_height=\(Int(frame.height.rounded()))")
        qaWriteSummary("QA_SUMMARY editor_height=\(editorHeight)")
        qaWriteSummary("QA_SUMMARY window_padding_height=0")
        qaWriteSummary("QA_SUMMARY arrow_height=0")
        if let vc = editorController {
            for row in vc.qaSummaryRows() {
                qaWriteSummary("QA_SUMMARY row=\(row)")
            }
        }
    }

    /// Scroll events for a QA swipe: began, 12 changed, ended, then 20 momentum events.
    private static func qaSwipeEvents(fingersLeft: Bool) -> [NSEvent] {
        // Synthesised events report isDirectionInvertedFromDevice == false
        // (classic scrolling), where the raw delta is opposite to the fingers.
        let dx: Int32 = fingersLeft ? 8 : -8
        func make(_ d: Int32, phase: Int64, momentum: Int64) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: d, wheel3: 0) else { return nil }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return NSEvent(cgEvent: cg)
        }
        var events = [make(0, phase: 1, momentum: 0)]
        events += (0..<12).map { _ in make(dx, phase: 2, momentum: 0) }
        events.append(make(0, phase: 4, momentum: 0))
        events.append(make(dx * 3, phase: 0, momentum: 1))
        events += (0..<20).map { _ in make(dx * 3, phase: 0, momentum: 2) }
        events.append(make(0, phase: 0, momentum: 3))
        return events.compactMap { $0 }
    }

    /// A second status item with the SF Symbol "calendar", for comparing
    /// vertical alignment with a system-drawn symbol (`--reference-symbol`).
    private func addReferenceSymbolItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Reference")
        referenceItem = item
    }

    private func wireContent() {
        let grid = content.grid
        grid.onSelect = { [weak self] day in self?.select(day) }
        grid.onDoubleClick = { [weak self] day in self?.select(day); self?.newEvent(on: day) }
        grid.onCommand = { [weak self] cmd in self?.perform(cmd) }

        content.addButton.target = self
        content.addButton.action = #selector(addEvent)
        content.menuButton.target = self
        content.menuButton.action = #selector(showOptionsMenu(_:))
        content.searchButton.target = self
        content.searchButton.action = #selector(searchClicked)

        let agenda = content.agenda
        agenda.onEdit = { [weak self] e in self?.edit(e) }
        agenda.onJoin = { [weak self] e in self?.join(e) }
        agenda.onDelete = { [weak self] e in self?.confirmDelete(e) }
        agenda.onOpenInCalendar = { [weak self] e in self?.openInCalendar(e) }
        content.upNext.onJoin = { [weak self] e in self?.join(e) }
        content.accessView.button.target = self
        content.accessView.button.action = #selector(fixAccess)
        let quickAdd = content.quickAdd
        quickAdd.field.delegate = self
        quickAdd.onHeightChange = { [weak self] in
            guard let self else { return }
            self.content.needsLayout = true
            if self.window.isVisible { self.positionWindow(initial: false) }
        }
        let search = content.search
        search.field.delegate = self
        content.searchResults.onOpen = { [weak self] e in self?.openSearchResult(e) }
    }

    private func onNotification(_ name: Notification.Name, center: NotificationCenter = .default, object: AnyObject? = nil,
                                _ handler: @escaping @MainActor (_ preferenceKey: String?) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { note in
            let key = Preferences.key(of: note)
            MainActor.assumeIsolated { handler(key) }
        }
        observers.append((center, token))
    }

    private func observeSystem() {
        // Day rollover, clock and time zone changes, wake: event-driven, no polling.
        onNotification(.NSCalendarDayChanged) { [weak self] _ in self?.dayMayHaveChanged(resetSelection: true) }
        onNotification(.NSSystemClockDidChange) { [weak self] _ in self?.timeChanged() }
        onNotification(.NSSystemTimeZoneDidChange) { [weak self] _ in self?.timeChanged() }
        onNotification(NSLocale.currentLocaleDidChangeNotification) { [weak self] _ in
            self?.status.configureClock(); self?.refreshAll()
        }
        onNotification(NSWorkspace.didWakeNotification, center: NSWorkspace.shared.notificationCenter) { [weak self] _ in
            self?.timeChanged()
        }
        onNotification(NSApplication.didChangeScreenParametersNotification) { [weak self] _ in
            self?.status.update()
            if self?.window.isVisible == true { self?.positionWindow(initial: false) }
        }
        onNotification(NSApplication.didBecomeActiveNotification) { [weak self] _ in self?.model.recheckAccess() }
        onNotification(Preferences.didChange) { [weak self] key in self?.preferenceChanged(key) }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(interfaceThemeChanged),
                                                            name: .init("AppleInterfaceThemeChangedNotification"), object: nil)
    }

    @objc private func interfaceThemeChanged() {
        DispatchQueue.main.async { [weak self] in self?.applyTheme() }
    }

    // MARK: Time

    private func timeChanged() {
        dayMayHaveChanged(resetSelection: false)
        status.configureClock()
        scheduleClockTick()
        model.reloadNow()
    }

    private func dayMayHaveChanged(resetSelection: Bool) {
        let t = DayKey(date: Date(), calendar: model.calendar)
        guard t != today else { status.update(); return }
        let wasOnToday = selected == today
        today = t
        if resetSelection || wasOnToday, !window.isVisible {
            selected = t
            month = t.monthKey
        }
        status.update()
        refreshAll()
    }

    /// One-shot timer aligned to the next minute (or second) the clock text can change.
    private func scheduleClockTick() {
        clockTimer?.invalidate()
        clockTimer = nil
        let clock = status.clock
        guard !clock.isEmpty, clock.usesTime else { return }
        let fire = clock.nextTick(after: Date(), calendar: model.calendar)
        let timer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.status.update()
                self?.scheduleClockTick()
            }
        }
        timer.tolerance = clock.usesSeconds ? 0.05 : 0.3
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    /// Meeting indicator and Up next row: recompute now, then sleep until the next change.
    private func updateMeetingState() {
        let now = qaNow ?? Date()
        let events = model.events(on: today) + model.events(on: today.adding(days: 1))
        let state = MeetingSchedule.state(events: events, now: now, lead: TimeInterval(prefs.meetingLeadMinutes * 60))
        meeting = state
        content.agenda.activeMeetingID = state.activeEventID
        let upcomingEvents = (0...7).flatMap { offset in model.events(on: today.adding(days: offset)) }
        let upcoming = UpNext.pick(events: upcomingEvents, now: now)
        content.upNext.set(event: upcoming, now: now, calendar: model.calendar)
        meetingTimer?.invalidate()
        meetingTimer = nil
        var changes: [Date] = []
        if let next = state.nextChange { changes.append(next) }
        if let upcoming { changes.append(upcoming.start > now ? upcoming.start : upcoming.end) }
        guard let next = changes.filter({ $0 > now }).min() else { return }
        let timer = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMeetingState() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        meetingTimer = timer
    }

    // MARK: Preferences

    private func preferenceChanged(_ key: String?) {
        switch key {
        case "theme": applyTheme()
        case "clockFormat": status.configureClock(); scheduleClockTick()
        case "hideIcon", "iconStyle": status.update()
        case "meetingLeadMinutes": updateMeetingState()
        case "hotKey":
            if let message = HotKeyCenter.shared.register(prefs.hotKey) { settings?.showHotKeyError(message) }
        case "selectedCalendarIDs": model.selectionChanged()
        default: refreshAll()
        }
    }

    private func applyTheme() {
        let appearance = ThemeColors.forcedAppearance
        window.appearance = appearance
        let effective = appearance ?? NSApp.effectiveAppearance
        var colors: ThemeColors!
        withAppearance(effective) { colors = ThemeColors.current(for: effective) }
        window.frameView.fillColor = colors.background
        window.frameView.borderColor = colors.divider
        window.fieldEditorOverride = themedFieldEditor(colors)
        content.apply(colors)
        content.grid.needsDisplay = true
        refreshAll()
    }

    private var colors: ThemeColors {
        let a = window.appearance ?? NSApp.effectiveAppearance
        return ThemeColors.current(for: a)
    }

    // MARK: Data → UI

    private var visibleRange: VisibleRange {
        VisibleRange(grid: MonthGrid(month: month, firstWeekday: prefs.firstWeekday), selected: selected, agendaDays: prefs.agendaDays)
    }

    private func refreshAll() {
        model.show(visibleRange)
        dataChanged()
    }

    private func dataChanged() {
        let grid = MonthGrid(month: month, firstWeekday: prefs.firstWeekday)
        let range = VisibleRange(grid: grid, selected: selected, agendaDays: prefs.agendaDays)
        let byDay = model.eventsByDay(in: range)

        var dots: [DayKey: [NSColor]] = [:]
        if prefs.showEventDots {
            for day in grid.days {
                guard let events = byDay[day], !events.isEmpty else { continue }
                var seen = Set<String>(), colors: [NSColor] = []
                for e in events where seen.insert(e.calendarID).inserted {
                    colors.append(NSColor(rgba: e.color))
                }
                dots[day] = colors
            }
        }
        // Only the month's own weeks; the agenda takes the rest (AgendaSizing).
        let geometry = GridGeometry(showsWeekNumbers: prefs.showWeekNumbers, rows: grid.visibleRows)
        let rowsChanged = geometry.rows != content.grid.model.geometry.rows
        content.grid.calendar = model.calendar
        content.grid.model = .init(grid: grid, selected: selected, today: today,
                                   highlighted: prefs.highlightedWeekdays, dots: dots, geometry: geometry,
                                   eventCounts: byDay.mapValues { $0.count })

        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        content.monthLabel.stringValue = f.string(from: month.firstDay.startDate(in: model.calendar))
        if window.isVisible { announceMonthIfNeeded(force: false) }

        switch model.access {
        case .granted:
            content.showsAccessMessage = false
        case .unknown:
            content.showsAccessMessage = true
            content.accessView.label.stringValue = "Glance is waiting for permission to read your calendars."
            content.accessView.button.title = "Allow Calendar Access…"
        case .denied:
            content.showsAccessMessage = true
            content.accessView.label.stringValue = "Glance doesn’t have access to your calendars. Turn on Full Access for Glance in System Settings › Privacy & Security › Calendars."
            content.accessView.button.title = "Open Privacy Settings"
        case .error(let message):
            content.showsAccessMessage = true
            content.accessView.label.stringValue = "Glance couldn’t request calendar access: \(message)"
            content.accessView.button.title = "Open Privacy Settings"
        }

        if model.access != .granted, searchOpen { closeSearch(focusGrid: false) }

        content.agenda.today = today
        content.agenda.calendar = model.calendar
        content.agenda.setRows(Agenda.rows(eventsByDay: byDay, start: selected, days: prefs.agendaDays,
                                           showEmptyDays: prefs.showEmptyAgendaDays))
        updateMeetingState()
        if searchOpen, model.access == .granted { reloadSearchEvents() }
        // The grid moves the agenda even when the window size doesn't change.
        if rowsChanged { content.needsLayout = true }
        if window.isVisible { positionWindow(initial: false) }
    }

    // MARK: Window

    func toggleCalendar() {
        log.notice("toggle (visible=\(self.window.isVisible))")
        if window.isVisible && window.occlusionState.contains(.visible) {
            // Clicking the item on another display moves the window there.
            if let frame = status.screenFrame, let idx = PopoverPlacement.screenIndex(for: frame, in: screens),
               NSScreen.screens[idx].frame != lastPlacement?.screenFrame {
                positionWindow(initial: true)
                return
            }
            hideCalendar()
        } else {
            showCalendar()
        }
    }

    func showCalendar() {
        // After 10 minutes away, come back to today.
        if let hiddenAt, Date().timeIntervalSince(hiddenAt) > 600 {
            selected = today
            month = today.monthKey
        }
        refreshAll()
        positionWindow(initial: true)
        NSApp.unhideWithoutActivation()
        if passiveForQA { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(content.grid)
        updatePopoverFieldFocus()
        announceMonthIfNeeded(force: true)
        reviewPrompt.requestIfNeeded(anchor: content)
        log.notice("show frame=\(NSStringFromRect(self.window.frame), privacy: .public) key=\(self.window.isKeyWindow)")
    }

    func hideCalendar() {
        log.notice("hide")
        closeEditor()
        if window.firstResponder !== content.grid { window.makeFirstResponder(content.grid) }
        window.orderOut(nil)
        hiddenAt = Date()
        content.quickAdd.clear()
        closeSearch(focusGrid: false)
    }

    private var screens: [PopoverPlacement.Screen] {
        NSScreen.screens.map { .init(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    private func positionWindow(initial: Bool) {
        let width = content.preferredWidth
        let geometry = content.grid.model.geometry
        func agendaHeight(screenRoom: CGFloat?) -> CGFloat {
            AgendaSizing.height(content: content.agenda.contentHeight, minimum: AgendaView.emptyRowHeight,
                                geometry: geometry, screenRoom: screenRoom)
        }
        let wanted = CGSize(width: width, height: content.fixedHeight + agendaHeight(screenRoom: nil))
        let mainIndex = NSScreen.screens.firstIndex { $0 == NSScreen.main } ?? 0
        let input = PopoverPlacement.Input(
            itemFrame: status.screenFrame, itemVisible: status.isVisible, screens: screens, mainScreenIndex: mainIndex,
            windowSize: PopoverWindow.windowSize(forContent: wanted), initialPresentation: initial,
            alwaysTopRight: prefs.alwaysTopRight, previous: initial ? nil : lastPlacement,
            arrowTargetX: status.arrowTargetX)
        guard let result = PopoverPlacement.place(input) else { return }
        lastPlacement = result

        // Fit the agenda into whatever height the screen allows.
        let chrome = PopoverWindow.windowSize(forContent: .zero).height
        // Keep the window compact; the agenda scrolls beyond this. A shorter
        // grid gives its rows to the agenda, so a full window is the same
        // height every month.
        content.agendaHeight = agendaHeight(screenRoom: result.maxHeight - chrome - content.fixedHeight)
        let size = PopoverWindow.windowSize(forContent: CGSize(width: width, height: content.preferredHeight))
        let top = result.origin.y + input.windowSize.height
        let frame = CGRect(x: result.origin.x, y: top - min(size.height, result.maxHeight), width: size.width,
                           height: min(size.height, result.maxHeight))
        // Instant (no animation); the top edge and caret stay put when the
        // height changes with the month or the agenda.
        window.setFrame(frame, display: true)
        window.frameView.arrowX = result.arrowX
        content.frame = window.contentRect
        content.layoutSubtreeIfNeeded()
    }

    func windowDidResignKey(_ notification: Notification) {
        // Defer so the new key window is known: keep the calendar up while
        // its own editor popover or an alert is in front.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window.isVisible, !self.keepOpenForQA else { return }
            if notification.object as? NSWindow === self.editorPanel {
                // Clicking back into the calendar keeps the editor; anywhere else closes both.
                if NSApp.modalWindow != nil || NSApp.keyWindow === self.window || NSApp.keyWindow === self.editorPanel { return }
                self.hideCalendar()
                return
            }
            if NSApp.modalWindow != nil || NSApp.keyWindow === self.window { return }
            if self.editorShown, NSApp.keyWindow === self.editorPanel { return }
            self.hideCalendar()
        }
    }

    // MARK: Navigation

    private func select(_ day: DayKey) {
        selected = day
        if day.monthKey != month { month = day.monthKey }
        refreshAll()
    }

    private func perform(_ cmd: GridCommand) {
        switch cmd {
        case .moveDays(let n): select(selected.adding(days: n))
        case .moveMonths(let n):
            month = month.adding(months: n)
            selected = GridNavigation.day(selected, movedByMonths: n)
            refreshAll()
        case .today: goToday()
        case .newEvent: newEvent(on: selected)
        case .close: handleCancel()
        case .openSearch: showSearch()
        case .openSettings: openSettings(nil)
        case .joinMeeting: joinFirstActiveMeeting()
        case .toggleWeekNumbers: prefs.showWeekNumbers.toggle()
        }
    }

    @objc private func goToday() { select(today) }
    @objc private func addEvent() { newEvent(on: selected) }

    @objc private func showOptionsMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: "Open Calendar") { [weak self] in self?.openCalendarApp() })
        menu.addItem(ClosureMenuItem(title: "Refresh") { [weak self] in
            Task { await self?.model.repository.refreshSources() }
            self?.model.reloadNow()
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Settings…") { [weak self] in self?.openSettings(nil) })
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Glance", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    // MARK: Events

    private func newEvent(on day: DayKey) {
        guard model.access == .granted else { fixAccess(); return }
        Task {
            let defaultID: String?
            if model.qaDemoData {
                defaultID = model.qaStore?.defaultCalendarID()
            } else {
                defaultID = await model.repository.defaultCalendarID()
            }
            let writable = model.writableCalendars
            let calID = writable.contains { $0.id == defaultID } ? defaultID : writable.first?.id
            guard calID != nil else {
                showAlert("No calendar can be edited", "Add or enable a writable calendar in Calendar.app, then try again.")
                return
            }
            let draft = EventDraft.new(on: day, now: Date(), calendar: model.calendar, calendarID: calID)
            presentEditor(draft, editable: true, anchor: content.grid, rect: cellRect(for: day))
        }
    }

    // MARK: Quick add

    private func submitQuickAdd() {
        guard model.access == .granted else { fixAccess(); return }
        let writable = model.writableCalendars
        let result: QuickAddResult
        do {
            result = try QuickAddParser.parse(content.quickAdd.field.stringValue, selectedDay: selected,
                                               now: qaNow ?? Date(), calendar: model.calendar,
                                               calendarNames: writable.map(\.title))
        } catch {
            content.quickAdd.showMessage(error.localizedDescription)
            return
        }
        Task {
            let calID: String?
            if let wanted = result.calendarName {
                calID = writable.first { $0.title.caseInsensitiveCompare(wanted) == .orderedSame }?.id
                guard calID != nil else {
                    content.quickAdd.showMessage("No writable calendar named “\(wanted)”.")
                    return
                }
            } else {
                let defaultID = await model.repository.defaultCalendarID()
                calID = writable.contains { $0.id == defaultID } ? defaultID : writable.first?.id
            }
            guard let calID else {
                showAlert("No calendar can be edited", "Add or enable a writable calendar in Calendar.app, then try again.")
                return
            }
            let draft = EventDraft(title: result.title, isAllDay: result.isAllDay,
                                   start: result.start, end: result.end, calendarID: calID,
                                   repeatPreset: result.repeatPreset,
                                   customRepeatRule: result.repeatPreset == .custom ? result.repeatRule : nil)
            window.makeFirstResponder(content.grid)
            content.quickAdd.clear()
            presentEditor(draft, editable: true, anchor: content.quickAdd, rect: content.quickAdd.fieldBox.frame)
        }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        updatePopoverFieldFocus()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        updatePopoverFieldFocus()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === content.quickAdd.field {
            content.quickAdd.clearMessage()
        }
        if field === content.search.field {
            applySearchQuery()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === content.quickAdd.field {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                submitQuickAdd()
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                movePopoverFocus(backwards: false)
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                movePopoverFocus(backwards: true)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                content.quickAdd.clearMessage()
                window.makeFirstResponder(content.grid)
                return true
            }
            return false
        }
        if control === content.search.field {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                openSelectedSearchResult()
                return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                movePopoverFocus(backwards: false)
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                movePopoverFocus(backwards: true)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                moveSearchSelection(-1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                moveSearchSelection(1)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                closeSearch()
                return true
            }
            return false
        }
        return false
    }

    // MARK: Accessibility

    private func installPopoverKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            var consumed = false
            MainActor.assumeIsolated {
                consumed = self.handlePopoverTab(event)
            }
            return consumed ? nil : event
        }
    }

    private func handlePopoverTab(_ event: NSEvent) -> Bool {
        guard event.keyCode == 48, !editorShown, window.isVisible,
              event.window === window || NSApp.keyWindow === window,
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        movePopoverFocus(backwards: event.modifierFlags.contains(.shift))
        return true
    }

    private func movePopoverFocus(backwards: Bool) {
        let field = searchOpen ? content.search.field : content.quickAdd.field
        var targets: [NSView] = [field, content.grid]
        if let join = content.upNext.focusTarget { targets.append(join) }
        targets.append(content.agenda.focusTarget)
        let current = window.firstResponder as? NSView
        let currentIndex = current.flatMap { r in targets.firstIndex { isFocus(r, on: $0) } }
        let start = currentIndex ?? (backwards ? 0 : targets.count - 1)
        let step = backwards ? -1 : 1
        let next = (start + step + targets.count) % targets.count
        window.makeFirstResponder(targets[next])
        content.grid.needsDisplay = true
        updatePopoverFieldFocus()
    }

    private func isFocus(_ responder: NSView, on target: NSView) -> Bool {
        if responder === target { return true }
        if let field = target as? NSTextField, let editor = field.currentEditor(), responder === editor { return true }
        return responder.isDescendant(of: target)
    }

    private func updatePopoverFieldFocus() {
        let r = window.firstResponder
        let quickEditor = content.quickAdd.field.currentEditor()
        let searchEditor = content.search.field.currentEditor()
        content.quickAdd.fieldBox.focused = r === content.quickAdd.field || (quickEditor != nil && r === quickEditor)
        content.search.fieldBox.focused = r === content.search.field || (searchEditor != nil && r === searchEditor)
    }

    private func announceMonthIfNeeded(force: Bool) {
        guard force || announcedMonth != month else { return }
        announcedMonth = month
        announceAccessibility(AccessibilityText.monthHeading(month, calendar: model.calendar, locale: .autoupdatingCurrent))
    }

    // MARK: Search

    @objc private func searchClicked() {
        showSearch()
    }

    private func handleCancel() {
        if searchOpen {
            closeSearch()
        } else {
            hideCalendar()
        }
    }

    private func showSearch() {
        guard model.access == .granted else { fixAccess(); return }
        if searchOpen {
            window.makeFirstResponder(content.search.field)
            return
        }
        searchOpen = true
        searchGeneration += 1
        searchLoaded = false
        searchEvents = []
        searchMatches = []
        searchSelectedIndex = nil
        searchCountMessage = ""
        lastSearchCountMessage = nil
        content.search.field.stringValue = ""
        content.searching = true
        content.showsSearchResults = false
        content.quickAdd.clearMessage()
        content.searchResults.set(events: [], totalCount: 0, selectedIndex: nil, message: nil, calendar: model.calendar)
        content.needsLayout = true
        if window.isVisible {
            positionWindow(initial: false)
        } else {
            content.layoutSubtreeIfNeeded()
        }
        window.makeFirstResponder(content.search.field)
        updatePopoverFieldFocus()
        reloadSearchEvents()
    }

    private func closeSearch(focusGrid: Bool = true) {
        guard searchOpen else { return }
        searchOpen = false
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        searchLoaded = false
        searchEvents = []
        searchMatches = []
        searchSelectedIndex = nil
        searchCountMessage = ""
        lastSearchCountMessage = nil
        content.search.field.stringValue = ""
        content.search.fieldBox.focused = false
        content.searching = false
        content.showsSearchResults = false
        content.searchResults.set(events: [], totalCount: 0, selectedIndex: nil, message: nil, calendar: model.calendar)
        content.needsLayout = true
        if window.isVisible {
            positionWindow(initial: false)
        }
        if focusGrid {
            window.makeFirstResponder(content.grid)
        }
        updatePopoverFieldFocus()
    }

    private func reloadSearchEvents() {
        guard searchOpen, model.access == .granted else { return }
        searchGeneration += 1
        let generation = searchGeneration
        searchTask?.cancel()
        searchTask = nil
        searchLoaded = false
        let now = qaNow ?? Date()
        searchNow = now
        let range = EventSearch.window(now: now, calendar: model.calendar)
        let calendar = model.calendar
        let ids = prefs.selectedCalendarIDs
        let repo = model.repository
        let store = model.qaStore
        let demo = model.qaDemoData
        searchTask = Task { [weak self] in
            let events: [EventSnapshot]
            if demo, let store {
                events = store.events(from: range.lowerBound, to: range.upperBound,
                                      calendarIDs: ids, calendar: calendar)
            } else {
                events = await repo.events(from: range.lowerBound, to: range.upperBound,
                                           calendarIDs: ids, calendar: calendar)
            }
            guard let self else { return }
            guard self.searchOpen, self.searchGeneration == generation else { return }
            self.searchTask = nil
            self.searchEvents = events
            self.searchLoaded = true
            self.applySearchQuery()
        }
        applySearchQuery()
    }

    private func applySearchQuery() {
        guard searchOpen else { return }
        let query = content.search.field.stringValue
        guard !EventSearch.isBlank(query) else {
            searchMatches = []
            searchSelectedIndex = nil
            searchCountMessage = ""
            lastSearchCountMessage = nil
            content.showsSearchResults = false
            content.searchResults.set(events: [], totalCount: 0, selectedIndex: nil, message: nil, calendar: model.calendar)
            return
        }
        content.showsSearchResults = true
        guard searchLoaded else {
            searchMatches = []
            searchSelectedIndex = nil
            content.searchResults.set(events: [], totalCount: 0, selectedIndex: nil, message: "Searching…", calendar: model.calendar)
            return
        }
        let result = EventSearch.result(events: searchEvents, query: query, now: searchNow, calendar: model.calendar)
        searchMatches = result.events
        searchSelectedIndex = result.events.isEmpty ? nil : 0
        content.searchResults.set(events: result.events, totalCount: result.totalCount,
                                  selectedIndex: searchSelectedIndex,
                                  message: result.events.isEmpty ? "No events match" : nil,
                                  calendar: model.calendar)
        searchCountMessage = AccessibilityText.searchCount(totalCount: result.totalCount, hasMore: result.hasMore)
        if searchCountMessage != lastSearchCountMessage {
            lastSearchCountMessage = searchCountMessage
            announceAccessibility(searchCountMessage)
        }
    }

    private func moveSearchSelection(_ delta: Int) {
        guard !searchMatches.isEmpty else { return }
        let current = searchSelectedIndex ?? 0
        let next = min(max(current + delta, 0), searchMatches.count - 1)
        searchSelectedIndex = next
        content.searchResults.setSelectedIndex(next)
        if next < searchMatches.count {
            let e = searchMatches[next]
            announceAccessibility(AccessibilityText.searchResult(event: e, calendar: model.calendar,
                                                                 locale: .autoupdatingCurrent,
                                                                 countMessage: searchCountMessage,
                                                                 isSelected: true))
        }
    }

    private func openSelectedSearchResult() {
        guard let index = searchSelectedIndex, index < searchMatches.count else { return }
        openSearchResult(searchMatches[index])
    }

    private func openSearchResult(_ event: EventSnapshot) {
        let day = DayKey(date: event.start, calendar: model.calendar)
        closeSearch(focusGrid: false)
        select(day)
        edit(event)
    }

    private func cellRect(for day: DayKey) -> CGRect {
        let g = content.grid.model
        guard let i = g.grid.index(of: day) else { return content.grid.bounds }
        return g.geometry.cellRect(index: i)
    }

    private func edit(_ e: EventSnapshot) {
        Task {
            // Demo events are not in EventKit, so there is no store to ask for a
            // draft; build one from the snapshot instead.
            let draft: EventDraft?
            if model.qaDemoData {
                draft = model.qaStore?.draft(for: e) ?? Self.demoDraft(for: e)
            } else {
                draft = await model.repository.draft(for: e)
            }
            guard let draft else {
                showAlert("Event not found", "This event no longer exists. It may have been deleted on another device.")
                model.reloadNow()
                return
            }
            let row = content.agenda.rows.firstIndex { if case .event(let x, _) = $0 { x.id == e.id } else { false } }
            // Demo events are read-only so QA keys cannot mutate them, but the
            // docs shot should show the editor as a user sees it: with Save and
            // Delete. Nothing is saved in demo mode (the store has no event).
            let editable = e.isEditable || model.qaDemoData
            presentEditor(draft, editable: editable, anchor: content.agenda, rect: agendaRowRect(row))
        }
    }

    /// A draft for an invented event, so the QA editor dump has something to
    /// show without touching EventKit. QA only (`--qa-demo-data`).
    private static func demoDraft(for event: EventSnapshot) -> EventDraft {
        // Demo events carry a meeting link but no plain `url`; the editor shows
        // both in the same field, so fall back to the meeting.
        let url = event.url ?? event.meetingURL
        return EventDraft(eventIdentifier: event.eventIdentifier, occurrenceStart: event.occurrenceStart,
                          isRecurring: event.isRecurring, title: event.title, isAllDay: event.isAllDay,
                          start: event.start, end: event.end, calendarID: event.calendarID,
                          location: event.location ?? "", urlText: url?.absoluteString ?? "",
                          notes: event.notes ?? "")
    }

    private func agendaRowRect(_ row: Int?) -> CGRect {
        guard let row, let table = content.agenda.documentView as? NSTableView, row < table.numberOfRows else {
            return content.agenda.bounds
        }
        return content.agenda.convert(table.rect(ofRow: row), from: table)
    }

    private func presentEditor(_ draft: EventDraft, editable: Bool, anchor: NSView, rect: CGRect) {
        closeEditor()
        let c = colors
        let vc = EventEditorController(draft: draft, calendars: model.calendarGroups, editable: editable,
                                       calendar: model.calendar, colors: c)
        let cal = model.calendar
        vc.save = { [weak self] draft, future in
            guard let self else { return }
            try await self.saveEditorDraft(draft, futureEvents: future, calendar: cal)
        }
        vc.delete = { [weak self] draft, future in
            guard let self else { return }
            try await self.deleteEditorDraft(draft, futureEvents: future, calendar: cal)
        }
        vc.finish = { [weak self] result in
            guard let self else { return }
            self.closeEditor()
            if result != .cancelled { self.model.reloadNow() }
            self.window.makeKeyAndOrderFront(nil)
            self.window.makeFirstResponder(self.content.grid)
        }

        // The same chrome as the calendar: theme fill, border, radius and shadow,
        // with the arrow pointing back at the day or agenda row.
        let panel = PopoverWindow()
        panel.appearance = NSAppearance(named: c.isDark ? .darkAqua : .aqua)
        panel.frameView.fillColor = c.background
        panel.frameView.borderColor = c.divider
        panel.fieldEditorOverride = themedFieldEditor(c)
        panel.onCancel = { [weak vc] in vc?.cancelClicked() }
        panel.delegate = self

        let body = vc.view.fittingSize
        let size = CGSize(width: ceil(body.width) + PopoverShape.arrowHeight, height: ceil(body.height))
        let inWindow = content.convert(content.convert(rect, from: anchor), to: nil)
        let anchorY = window.convertToScreen(inWindow).midY
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let place = SidePlacement.place(size: size, anchorY: anchorY, calendarFrame: window.frame, visibleFrame: visible,
                                        cornerRadius: PopoverWindow.cornerRadius)
        panel.setFrame(place.frame, display: false)
        panel.frameView.arrow = PopoverShape.Arrow(edge: place.arrowEdge, position: place.arrowPosition)
        vc.view.frame = PopoverShape.bodyRect(in: panel.frameView.bounds, arrowEdge: place.arrowEdge)
        panel.frameView.addSubview(vc.view)

        editorPanel = panel
        editorController = vc
        // Text fields need the app active to receive typing reliably.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        vc.didPresent()
        log.notice("editor frame=\(NSStringFromRect(place.frame), privacy: .public) edge=\(String(describing: place.arrowEdge), privacy: .public)")
    }

    private func closeEditor() {
        guard let panel = editorPanel else { return }
        editorController?.willClose()
        panel.delegate = nil
        panel.orderOut(nil)
        editorPanel = nil
        editorController = nil
    }

    private func saveEditorDraft(_ draft: EventDraft, futureEvents: Bool, calendar: Calendar) async throws {
        if model.qaDemoData, let store = model.qaStore {
            try store.save(draft, futureEvents: futureEvents, calendar: calendar)
        } else {
            try await model.repository.save(draft, futureEvents: futureEvents, calendar: calendar)
        }
    }

    private func deleteEditorDraft(_ draft: EventDraft, futureEvents: Bool, calendar: Calendar) async throws {
        guard let id = draft.eventIdentifier, let start = draft.occurrenceStart else { return }
        if model.qaDemoData, let store = model.qaStore {
            try store.delete(eventIdentifier: id, occurrenceStart: start, futureEvents: futureEvents, calendar: calendar)
        } else {
            try await model.repository.delete(eventIdentifier: id, occurrenceStart: start, futureEvents: futureEvents)
        }
    }

    private func confirmDelete(_ e: EventSnapshot) {
        Task {
            guard let draft = await model.repository.draft(for: e) else { return }
            presentEditor(draft, editable: e.isEditable, anchor: content.agenda,
                          rect: agendaRowRect(content.agenda.rows.firstIndex { if case .event(let x, _) = $0 { x.id == e.id } else { false } }))
            // The editor owns the confirmation and span prompt.
            self.editorController?.deleteClicked()
        }
    }

    private func join(_ e: EventSnapshot) {
        guard let url = e.meetingURL, let link = MeetingLinkParser.classify(url) else { return }
        let target = MeetingLinkParser.preferredURL(for: link) { NSWorkspace.shared.urlForApplication(toOpen: $0) != nil }
        if !NSWorkspace.shared.open(target) {
            showAlert("Couldn’t open the meeting link", "No app could open \(url.absoluteString).")
        }
        hideCalendar()
    }

    private func joinFirstActiveMeeting() {
        let events = model.events(on: today) + model.events(on: today.adding(days: 1))
        if let id = meeting.activeEventID, let e = events.first(where: { $0.id == id }) { join(e) } else { NSSound.beep() }
    }

    private func openInCalendar(_ e: EventSnapshot) {
        let id = e.eventIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? e.eventIdentifier
        if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more"), NSWorkspace.shared.open(url) {
            hideCalendar()
            return
        }
        openCalendarApp()
    }

    private func openCalendarApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else {
            showAlert("Calendar not found", "The Calendar app isn’t installed on this Mac.")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
        hideCalendar()
    }

    @objc private func fixAccess() {
        if EventRepository.authorization == .notDetermined {
            Task { await model.start(); refreshAll() }
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
        hideCalendar()
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    // MARK: Settings

    @objc func openSettings(_ sender: Any?) {
        hideCalendar()
        if settings == nil {
            NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
            settings = SettingsWindowController(model: model)
        }
        settings?.show()
    }
}
