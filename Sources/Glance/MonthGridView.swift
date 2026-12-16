import AppKit
import GlanceCore
import os

private let swipeLog = Logger(subsystem: "com.steveafrost.Glance", category: "swipe")

/// The month grid, drawn by one layer-backed view: no per-cell views, so a
/// month change is a single redraw with no layout work.
@MainActor
final class MonthGridView: NSView {
    struct Model {
        var grid: MonthGrid
        var selected: DayKey
        var today: DayKey
        var highlighted: WeekdaySet
        var dots: [DayKey: [NSColor]]
        var geometry: GridGeometry
        var eventCounts: [DayKey: Int] = [:]
    }

    var model: Model { didSet { needsDisplay = true; updateAccessibilityChildren() } }
    var calendar = Calendar.autoupdatingCurrent { didSet { updateAccessibilityChildren() } }
    private var dayElements: [DayAccessibilityElement] = []
    var colors: ThemeColors? { didSet { needsDisplay = true } }

    var onSelect: ((DayKey) -> Void)?
    var onDoubleClick: ((DayKey) -> Void)?
    var onCommand: ((GridCommand) -> Void)?
    private var swipe = SwipeTracker()

    private var hovered: Int? {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    init(model: Model) {
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: model.geometry.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Calendar")
        updateAccessibilityChildren()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { model.geometry.size }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAccessibilityChildren()
    }

    override func layout() {
        super.layout()
        updateAccessibilityChildren()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { needsDisplay = true }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { needsDisplay = true }
        return ok
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let colors else { return }
        let g = model.geometry, grid = model.grid
        let radius: CGFloat = 6

        // Highlighted weekday columns.
        colors.highlightedWeekdayBackground.setFill()
        for col in 0..<MonthGrid.columns where model.highlighted.contains(weekday: grid.weekday(forColumn: col)) {
            NSBezierPath(roundedRect: g.columnRect(column: col).insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius).fill()
        }

        // Weekday header.
        let symbols = Calendar.autoupdatingCurrent.veryShortStandaloneWeekdaySymbols
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        for col in 0..<MonthGrid.columns {
            let wd = grid.weekday(forColumn: col)
            drawCentered(symbols[wd - 1], in: g.headerRect(column: col), font: headerFont,
                         color: model.highlighted.contains(weekday: wd) ? colors.secondaryText : colors.primaryText)
        }

        // Week numbers.
        if g.showsWeekNumbers {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            for (row, n) in grid.weekNumbers().enumerated() {
                if let r = g.weekNumberRect(row: row) {
                    drawCentered(String(n), in: r, font: font, color: colors.weekNumberText)
                }
            }
        }

        // Faint diagonal hatching in the out-of-month gaps of the visible rows.
        drawHatching(in: grid.blankIndices.map(g.cellRect(index:)).filter { $0.intersects(dirtyRect) },
                     color: colors.overlay0.withAlphaComponent(colors.isDark ? 0.22 : 0.18))

        // One device-pixel grid for snapping: 2 on Retina and in 2x renders.
        let scale = NSGraphicsContext.current.map { abs($0.cgContext.userSpaceToDeviceSpaceTransform.a) }
            ?? window?.backingScaleFactor ?? 1
        // Only the month's own days; out-of-month slots stay empty.
        for (i, day) in grid.days.enumerated() where grid.isInMonth(index: i) {
            let cell = g.cellRect(index: i)
            guard cell.intersects(dirtyRect) else { continue }
            let layout = DayCellLayout(cell: cell, font: Self.dayMetrics, scale: scale)
            let isToday = day == model.today
            if isToday {
                colors.today.setFill()
                NSBezierPath(roundedRect: layout.pill, xRadius: radius, yRadius: radius).fill()
            } else if i == hovered {
                colors.hover.setFill()
                NSBezierPath(roundedRect: layout.pill, xRadius: radius, yRadius: radius).fill()
            }
            if day == model.selected {
                let inset = DayCellLayout.ringWidth / 2
                let ring = NSBezierPath(roundedRect: layout.ringPath, xRadius: radius - inset, yRadius: radius - inset)
                ring.lineWidth = DayCellLayout.ringWidth
                (isToday ? colors.onToday : colors.selection).setStroke()
                ring.stroke()
            }
            let text = String(day.day), font = isToday ? Self.todayFont : Self.dayFont
            (text as NSString).draw(at: layout.textOrigin(ink: Self.ink(text, bold: isToday)),
                                    withAttributes: [.font: font, .foregroundColor: isToday ? colors.onToday : colors.primaryText])

            if let dots = model.dots[day], !dots.isEmpty {
                for (rect, c) in zip(layout.dotRects(count: dots.count), dots) {
                    (isToday ? colors.onToday : c).setFill()
                    NSBezierPath(ovalIn: rect).fill()
                }
            }
        }
        if window?.firstResponder === self {
            colors.controlAccent.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                    xRadius: 8, yRadius: 8)
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    static let dayFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    static let todayFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    static let dayMetrics: DayCellLayout.FontMetrics = {
        let size = ("0" as NSString).size(withAttributes: [.font: dayFont])
        return .init(lineHeight: size.height, ascender: dayFont.ascender, capHeight: dayFont.capHeight)
    }()

    /// Ink bounds of each day number, measured once: 31 strings in 2 weights.
    private static var inkCache: [String: CGRect] = [:]
    private static func ink(_ s: String, bold: Bool) -> CGRect {
        let key = bold ? "b" + s : s
        if let r = inkCache[key] { return r }
        let r = DigitInk.bounds(of: s, font: bold ? todayFont : dayFont)
        inkCache[key] = r
        return r
    }

    /// 135° lines, 1pt wide every 5pt, clipped to each cell's rounded inset.
    private func drawHatching(in cells: [CGRect], color: NSColor) {
        guard !cells.isEmpty, let ctx = NSGraphicsContext.current else { return }
        color.setStroke()
        for cell in cells {
            let r = cell.insetBy(dx: 2, dy: 3)
            ctx.saveGraphicsState()
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).addClip()
            let lines = NSBezierPath()
            lines.lineWidth = 1
            var x = r.minX - r.height
            while x < r.maxX {
                // Flipped view: y grows downward, so this runs bottom-left to top-right.
                lines.move(to: CGPoint(x: x, y: r.maxY))
                lines.line(to: CGPoint(x: x + r.height, y: r.minY))
                x += 5
            }
            lines.stroke()
            ctx.restoreGraphicsState()
        }
    }

    private func drawCentered(_ s: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (s as NSString).size(withAttributes: attrs)
        let p = CGPoint(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded())
        (s as NSString).draw(at: p, withAttributes: attrs)
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseEntered(with event: NSEvent) { updateHover(event) }

    override func mouseExited(with event: NSEvent) { hovered = nil }

    private func updateHover(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = model.geometry.index(at: p).flatMap { model.grid.isInMonth(index: $0) ? $0 : nil }
        if i != hovered { hovered = i }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard let i = model.geometry.index(at: p), let day = model.grid.visibleDay(at: i) else { return }
        if event.clickCount == 2 { onDoubleClick?(day) } else { onSelect?(day) }
    }

    // MARK: Trackpad swipe

    /// Horizontal two-finger swipe over the grid changes month (once per gesture).
    override func scrollWheel(with event: NSEvent) {
        let outcome = swipe.handle(.init(
            deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
            phase: Self.phase(event.phase), isMomentum: event.momentumPhase != [],
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            invertedFromDevice: event.isDirectionInvertedFromDevice))
        switch outcome {
        case .changeMonth(let n):
            swipeLog.notice("swipe month \(n) natural=\(event.isDirectionInvertedFromDevice)")
            onCommand?(.moveMonths(n))
        case .consumed: break
        case .passThrough: super.scrollWheel(with: event)
        }
    }

    private static func phase(_ p: NSEvent.Phase) -> SwipeTracker.Phase {
        if p.contains(.began) || p.contains(.mayBegin) { return .began }
        if p.contains(.changed) || p.contains(.stationary) { return .changed }
        if p.contains(.ended) { return .ended }
        if p.contains(.cancelled) { return .cancelled }
        return .none
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        guard let key = Self.gridKey(event), let cmd = GridNavigation.command(for: key, modifiers: Self.modifiers(event)) else {
            super.keyDown(with: event)
            return
        }
        onCommand?(cmd)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self,
              let key = Self.gridKey(event), Self.modifiers(event).contains(.command),
              let cmd = GridNavigation.command(for: key, modifiers: Self.modifiers(event)) else {
            return super.performKeyEquivalent(with: event)
        }
        onCommand?(cmd)
        return true
    }

    static func modifiers(_ e: NSEvent) -> GridModifiers {
        var m: GridModifiers = []
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.control) { m.insert(.control) }
        return m
    }

    static func gridKey(_ e: NSEvent) -> GridKey? {
        switch e.keyCode {
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        case 36, 76: return .returnKey
        case 53: return .escape
        case 49: return .space
        default:
            guard let c = e.charactersIgnoringModifiers, c.count == 1, let ch = c.first else { return nil }
            return .character(ch)
        }
    }

    private func updateAccessibilityChildren() {
        let grid = model.grid
        var elements: [DayAccessibilityElement] = []
        for i in 0..<(grid.visibleRows * MonthGrid.columns) {
            guard let day = grid.visibleDay(at: i) else { continue }
            let e = DayAccessibilityElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(AccessibilityText.dayCell(day: day, eventCount: model.eventCounts[day] ?? 0,
                                                               isToday: day == model.today, isSelected: day == model.selected,
                                                               calendar: calendar, locale: .autoupdatingCurrent))
            e.setAccessibilityEnabled(true)
            e.setAccessibilitySelected(day == model.selected)
            let cell = model.geometry.cellRect(index: i)
            e.setAccessibilityFrame(window.map { $0.convertToScreen(convert(cell, to: nil)) } ?? cell)
            e.onPress = { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
                self.onSelect?(day)
            }
            elements.append(e)
        }
        dayElements = elements
        setAccessibilityChildren(elements as [Any])
    }

    func qaRowText() -> String {
        "grid month=\(model.grid.month.description) selected=\(model.selected.description) today=\(model.today.description)"
    }

}
