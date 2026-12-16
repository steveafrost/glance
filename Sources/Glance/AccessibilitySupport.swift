import AppKit
import GlanceCore

/// Post a VoiceOver announcement. Harmless when VoiceOver is off.
@MainActor
func announceAccessibility(_ text: String) {
    guard !text.isEmpty else { return }
    let info: [NSAccessibility.NotificationUserInfoKey: Any] = [
        .announcement: text,
        .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ]
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: info)
}

/// A button that draws a theme-coloured focus ring while it is first responder.
@MainActor
final class FocusRingButton: NSButton {
    var ringColor: NSColor?

    override var acceptsFirstResponder: Bool { true }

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

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard window?.firstResponder === self, let ringColor else { return }
        ringColor.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)
        path.lineWidth = 2
        path.stroke()
    }
}

/// Set a control's spoken label on both the control and its cell.
@MainActor
func setControlAccessibilityLabel(_ control: NSControl, _ label: String) {
    control.setAccessibilityLabel(label)
    control.cell?.setAccessibilityLabel(label)
}

/// Set a button's spoken label on both the button and its cell.
@MainActor
func setButtonAccessibilityLabel(_ button: NSButton, _ label: String) {
    setControlAccessibilityLabel(button, label)
}

/// A rounded outline view used as a focus ring over the agenda list.
@MainActor
final class FocusRingView: NSView {
    var ringColor: NSColor? { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 6

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ringColor else { return }
        ringColor.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                xRadius: cornerRadius, yRadius: cornerRadius)
        path.lineWidth = 2
        path.stroke()
    }
}

/// One visible day in the month grid, readable and pressable by VoiceOver.
@MainActor
final class DayAccessibilityElement: NSAccessibilityElement {
    var onPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}
