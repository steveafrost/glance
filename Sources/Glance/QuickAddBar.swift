import AppKit
import GlanceCore

/// One-line quick-add field with an inline message line, placed above the agenda.
@MainActor
final class QuickAddBar: NSView {
    let field = NSTextField()
    let fieldBox: ThemedFieldBox
    let messageLabel = NSTextField(labelWithString: "")
    var onHeightChange: (() -> Void)?

    static let placeholder = "Quick add: Lunch tomorrow 12:30"
    private static let boxHeight: CGFloat = 26
    private static let messageHeight: CGFloat = 14
    private static let messageGap: CGFloat = 2
    private static let bottomGap: CGFloat = 6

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
        field.toolTip = "Type an event, then press Return. Example: Dentist Fri 14:00"
        field.setAccessibilityLabel(AccessibilityText.quickAddLabel)
        field.setAccessibilityHelp(AccessibilityText.quickAddHelp)
        fieldBox.translatesAutoresizingMaskIntoConstraints = true
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.isHidden = true
        addSubview(fieldBox)
        addSubview(messageLabel)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var preferredHeight: CGFloat {
        let base = Self.boxHeight + Self.bottomGap
        guard !messageLabel.isHidden else { return base }
        return base + Self.messageGap + Self.messageHeight
    }

    func apply(_ colors: ThemeColors) {
        fieldBox.colors = colors
        messageLabel.textColor = colors.destructive
        applyText(colors, to: field, placeholder: Self.placeholder)
        field.setAccessibilityLabel(AccessibilityText.quickAddLabel)
        field.setAccessibilityHelp(AccessibilityText.quickAddHelp)
        field.cell?.setAccessibilityLabel(AccessibilityText.quickAddLabel)
        field.cell?.setAccessibilityHelp(AccessibilityText.quickAddHelp)
    }

    func showMessage(_ text: String) {
        messageLabel.stringValue = text
        let wasHidden = messageLabel.isHidden
        messageLabel.isHidden = false
        needsLayout = true
        if wasHidden { onHeightChange?() }
        announceAccessibility(text)
    }

    func clearMessage() {
        guard !messageLabel.isHidden else { return }
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
        needsLayout = true
        onHeightChange?()
    }

    func clear() {
        field.stringValue = ""
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
        needsLayout = true
        onHeightChange?()
    }

    override func layout() {
        super.layout()
        fieldBox.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.boxHeight)
        if messageLabel.isHidden {
            messageLabel.frame = .zero
        } else {
            messageLabel.frame = CGRect(x: 2, y: Self.boxHeight + Self.messageGap,
                                        width: max(0, bounds.width - 4), height: Self.messageHeight)
        }
    }

    func qaRowText() -> String {
        let message = messageLabel.isHidden ? "" : messageLabel.stringValue
        return "quickadd field=\(field.stringValue) message=\(message)"
    }

}
