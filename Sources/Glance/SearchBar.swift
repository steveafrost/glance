import AppKit
import GlanceCore

/// One-line search field shown in the quick-add slot while search is open.
@MainActor
final class SearchBar: NSView {
    let field = NSTextField()
    let fieldBox: ThemedFieldBox

    static let placeholder = "Search events"
    static let height: CGFloat = 32
    private static let boxHeight: CGFloat = 26

    init() {
        fieldBox = ThemedFieldBox(field, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8), height: Self.boxHeight)
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.toolTip = "Search all calendars, one year back and forward"
        field.setAccessibilityLabel(AccessibilityText.searchLabel)
        field.setAccessibilityHelp(AccessibilityText.searchHelp)
        fieldBox.translatesAutoresizingMaskIntoConstraints = true
        addSubview(fieldBox)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var preferredHeight: CGFloat { Self.height }

    func apply(_ colors: ThemeColors) {
        fieldBox.colors = colors
        applyText(colors, to: field, placeholder: Self.placeholder)
        field.setAccessibilityLabel(AccessibilityText.searchLabel)
        field.setAccessibilityHelp(AccessibilityText.searchHelp)
        field.cell?.setAccessibilityLabel(AccessibilityText.searchLabel)
        field.cell?.setAccessibilityHelp(AccessibilityText.searchHelp)
    }

    override func layout() {
        super.layout()
        fieldBox.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.boxHeight)
    }
}
