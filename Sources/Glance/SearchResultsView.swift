import AppKit
import GlanceCore

/// Results list that replaces the agenda while a search query is not empty.
@MainActor
final class SearchResultsView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row {
        case event(EventSnapshot, DayKey)
        case message(String)
    }

    private let table = SearchTableView()
    private var rows: [Row] = []
    private var selectedIndex: Int?
    private var countMessage = ""
    private var colors: ThemeColors?
    private var calendar = Calendar.autoupdatingCurrent
    var onOpen: ((EventSnapshot) -> Void)?

    static let eventRowHeight: CGFloat = 38
    static let messageRowHeight: CGFloat = 26

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        borderType = .noBorder
        let column = NSTableColumn(identifier: .init("main"))
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.gridStyleMask = []
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.setAccessibilityLabel("Search results")
        documentView = table
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func apply(_ colors: ThemeColors) {
        self.colors = colors
        table.reloadData()
    }

    func set(events: [EventSnapshot], totalCount: Int, selectedIndex: Int?, message: String?, calendar: Calendar) {
        self.calendar = calendar
        self.selectedIndex = selectedIndex
        let newCountMessage: String
        if let message {
            newCountMessage = message
        } else {
            newCountMessage = AccessibilityText.searchCount(totalCount: totalCount, hasMore: totalCount > events.count)
        }
        self.countMessage = newCountMessage
        table.setAccessibilityLabel(newCountMessage.isEmpty ? "Search results" : "Search results. \(newCountMessage)")
        var newRows: [Row] = []
        if let message {
            newRows.append(.message(message))
        } else {
            for e in events {
                let day = DayKey(date: e.start, calendar: calendar)
                newRows.append(.event(e, day))
            }
            if totalCount > events.count {
                newRows.append(.message("More matches"))
            }
        }
        rows = newRows
        table.reloadData()
        if let selectedIndex, selectedIndex < rows.count {
            table.scrollRowToVisible(selectedIndex)
        }
    }

    func setSelectedIndex(_ index: Int?) {
        selectedIndex = index
        table.reloadData()
        if let index, index < rows.count {
            table.scrollRowToVisible(index)
        }
    }

    override func layout() {
        super.layout()
        table.tableColumns.first?.width = contentSize.width
    }

    // MARK: Data source

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .event: Self.eventRowHeight
        case .message: Self.messageRowHeight
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let v = tableView.makeView(withIdentifier: SearchRowView.id, owner: nil) as? SearchRowView ?? SearchRowView()
        v.identifier = SearchRowView.id
        return v
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colors else { return nil }
        switch rows[row] {
        case .event(let e, let day):
            let v = tableView.makeView(withIdentifier: SearchResultCell.id, owner: nil) as? SearchResultCell ?? SearchResultCell()
            v.onOpen = { [weak self] in self?.onOpen?(e) }
            v.configure(event: e, day: day, calendar: calendar, colors: colors,
                        countMessage: countMessage, isSelected: row == selectedIndex)
            return v
        case .message(let text):
            let v = tableView.makeView(withIdentifier: SearchMessageCell.id, owner: nil) as? SearchMessageCell ?? SearchMessageCell()
            v.configure(text: text, colors: colors)
            return v
        }
    }

    @objc private func rowClicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, case .event(let e, _) = rows[row] else { return }
        onOpen?(e)
    }

    var qaSelectedIndex: Int? { selectedIndex }

    func qaRowTexts() -> [String] {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = .autoupdatingCurrent
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        var out: [String] = []
        for row in rows {
            switch row {
            case .event(let e, let day):
                let dayText = f.string(from: day.startDate(in: calendar))
                let time = Agenda.timeText(for: e, on: day, calendar: calendar, locale: .autoupdatingCurrent)
                out.append("event \(dayText) | \(time) | \(e.title)")
            case .message(let text):
                out.append("message \(text)")
            }
        }
        return out
    }
}

@MainActor
final class SearchTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

@MainActor
final class SearchRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("SearchRow")
}

@MainActor
final class SearchResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("SearchResult")
    private let dot = NSView()
    private let detail = NSTextField(labelWithString: "")
    private let title = NSTextField(labelWithString: "")
    private var colors: ThemeColors?
    private var isSelectedRow = false
    var onOpen: (() -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        wantsLayer = true
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        detail.font = .systemFont(ofSize: 11)
        detail.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        [dot, detail, title].forEach(addSubview)
        [dot, detail, title].forEach { $0.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(event: EventSnapshot, day: DayKey, calendar: Calendar, colors: ThemeColors,
                   countMessage: String, isSelected: Bool) {
        self.colors = colors
        isSelectedRow = isSelected
        dot.layer?.backgroundColor = NSColor(rgba: event.color).cgColor
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.locale = .autoupdatingCurrent
        dayFormatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        let dayText = dayFormatter.string(from: day.startDate(in: calendar))
        let time = Agenda.timeText(for: event, on: day, calendar: calendar, locale: .autoupdatingCurrent)
        detail.stringValue = dayText + " · " + time
        detail.textColor = colors.secondaryText
        title.stringValue = event.title
        title.textColor = colors.primaryText
        title.toolTip = event.title
        setAccessibilityLabel(AccessibilityText.searchResult(event: event, calendar: calendar, locale: .autoupdatingCurrent, countMessage: countMessage, isSelected: isSelected))
        setAccessibilitySelected(isSelected)
        needsDisplay = true
    }

    override func accessibilityPerformPress() -> Bool {
        onOpen?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelectedRow, let colors {
            colors.hover.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
    }

    override func layout() {
        super.layout()
        dot.frame = CGRect(x: 8, y: bounds.height - 15, width: 7, height: 7)
        let textW = bounds.width - 22 - 8
        title.frame = CGRect(x: 22, y: bounds.height - 20, width: textW, height: 17)
        detail.frame = CGRect(x: 22, y: 4, width: textW, height: 14)
    }
}

@MainActor
final class SearchMessageCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("SearchMessage")
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityElement(false)
        addSubview(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, colors: ThemeColors) {
        label.stringValue = text
        label.textColor = colors.otherMonthText
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    override func layout() {
        super.layout()
        label.frame = CGRect(x: 20, y: 5, width: bounds.width - 26, height: 16)
    }
}
