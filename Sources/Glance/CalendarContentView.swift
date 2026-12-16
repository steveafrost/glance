import AppKit
import GlanceCore

/// Header + grid + agenda, laid out by hand (no Auto Layout on month change).
@MainActor
final class CalendarContentView: NSView {
    let monthLabel = NSTextField(labelWithString: "")
    let addButton = CalendarContentView.iconButton("plus", "New event")
    let menuButton = CalendarContentView.iconButton("ellipsis.circle", "Options")
    let grid: MonthGridView
    let divider = NSView()
    let agenda = AgendaView()
    let accessView = AccessMessageView()
    let quickAdd = QuickAddBar()
    let upNext = UpNextView()

    static let headerHeight: CGFloat = 30
    static let gapAboveDivider: CGFloat = 6
    static let gapBelowDivider: CGFloat = 4

    var agendaHeight: CGFloat = 0 { didSet { needsLayout = true } }
    var showsAccessMessage = false {
        didSet {
            accessView.isHidden = !showsAccessMessage
            agenda.isHidden = showsAccessMessage
            quickAdd.isHidden = showsAccessMessage
            upNext.isHidden = showsAccessMessage
            needsLayout = true
        }
    }

    init(grid: MonthGridView) {
        self.grid = grid
        super.init(frame: .zero)
        monthLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        monthLabel.lineBreakMode = .byTruncatingTail
        divider.wantsLayer = true
        accessView.isHidden = true
        [monthLabel, addButton, menuButton, grid, divider, quickAdd, upNext, agenda, accessView].forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    static func iconButton(_ symbol: String, _ label: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        let b = NSButton(image: image ?? NSImage(), target: nil, action: nil)
        b.isBordered = false
        b.toolTip = label
        b.setAccessibilityLabel(label)
        return b
    }

    func apply(_ colors: ThemeColors) {
        monthLabel.textColor = colors.primaryText
        [addButton, menuButton].forEach { $0.contentTintColor = colors.secondaryText }
        divider.layer?.backgroundColor = colors.divider.cgColor
        accessView.apply(colors)
        quickAdd.apply(colors)
        upNext.apply(colors)
        grid.colors = colors
        agenda.colors = colors
    }

    var accessHeight: CGFloat { 110 }

    /// Height taken by the quick-add bar above the agenda, or zero when hidden.
    var quickAddAreaHeight: CGFloat { showsAccessMessage ? 0 : quickAdd.preferredHeight }

    /// Height taken by the Up next row below the quick-add bar, or zero when hidden.
    var upNextAreaHeight: CGFloat { showsAccessMessage ? 0 : UpNextView.height }

    /// Total height for the current grid, quick-add bar, Up next row and agenda height.
    var preferredHeight: CGFloat {
        fixedHeight + (showsAccessMessage ? accessHeight : agendaHeight)
    }

    var preferredWidth: CGFloat { grid.model.geometry.size.width }

    /// Height of everything except the agenda.
    var fixedHeight: CGFloat {
        Self.headerHeight + grid.model.geometry.size.height + Self.gapAboveDivider + 1 + Self.gapBelowDivider + quickAddAreaHeight + upNextAreaHeight
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        // Month on the left, add and options on the right. Months change by
        // trackpad swipe over the grid or the keyboard.
        let bs: CGFloat = 22
        menuButton.frame = CGRect(x: w - bs - 2, y: 4, width: bs, height: bs)
        addButton.frame = CGRect(x: menuButton.frame.minX - bs - 2, y: 4, width: bs, height: bs)
        monthLabel.frame = CGRect(x: 6, y: 6, width: addButton.frame.minX - 10, height: 20)
        let gs = grid.model.geometry.size
        grid.frame = CGRect(x: ((w - gs.width) / 2).rounded(), y: Self.headerHeight, width: gs.width, height: gs.height)
        let dividerY = grid.frame.maxY + Self.gapAboveDivider
        divider.frame = CGRect(x: 4, y: dividerY, width: w - 8, height: 1)
        let lowerY = dividerY + 1 + Self.gapBelowDivider
        if showsAccessMessage {
            quickAdd.frame = .zero
            upNext.frame = .zero
            agenda.frame = CGRect(x: 0, y: lowerY, width: w, height: max(0, bounds.height - lowerY))
        } else {
            let qh = quickAdd.preferredHeight
            quickAdd.frame = CGRect(x: 8, y: lowerY, width: max(0, w - 16), height: qh)
            let upY = lowerY + qh
            upNext.frame = CGRect(x: 8, y: upY, width: max(0, w - 16), height: UpNextView.height)
            let agendaY = upY + UpNextView.height
            agenda.frame = CGRect(x: 0, y: agendaY, width: w, height: max(0, bounds.height - agendaY))
        }
        accessView.frame = agenda.frame
    }
}

/// Explains missing calendar access, with a button that fixes it.
@MainActor
final class AccessMessageView: NSView {
    let label = NSTextField(wrappingLabelWithString: "")
    let button = NSButton(title: "", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 12)
        label.alignment = .center
        button.bezelStyle = .push
        addSubview(label)
        addSubview(button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ colors: ThemeColors) { label.textColor = colors.secondaryText }

    override func layout() {
        super.layout()
        label.preferredMaxLayoutWidth = bounds.width - 16
        let h = label.intrinsicContentSize.height
        label.frame = CGRect(x: 8, y: 8, width: bounds.width - 16, height: h)
        button.sizeToFit()
        button.frame.origin = CGPoint(x: ((bounds.width - button.frame.width) / 2).rounded(), y: label.frame.maxY + 10)
    }
}
