import AppKit
import GlanceCore

/// Fixed one-line row above the agenda: the next event and its join button.
@MainActor
final class UpNextView: NSView {
    private let caption = NSTextField(labelWithString: "Up next")
    private let timeLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "Nothing coming up")
    private let joinButton = FocusRingButton(title: "Join", target: nil, action: nil)
    private var representedEvent: EventSnapshot?
    var onJoin: ((EventSnapshot) -> Void)?

    static let height: CGFloat = 28

    init() {
        super.init(frame: .zero)
        caption.font = .systemFont(ofSize: 10, weight: .semibold)
        caption.lineBreakMode = .byTruncatingTail
        timeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        timeLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.lineBreakMode = .byTruncatingTail
        joinButton.isBordered = false
        joinButton.wantsLayer = true
        joinButton.layer?.cornerRadius = 5
        joinButton.layer?.cornerCurve = .continuous
        joinButton.focusRingType = .none
        joinButton.target = self
        joinButton.action = #selector(joinClicked)
        [caption, timeLabel, titleLabel, messageLabel, joinButton].forEach(addSubview)
        [caption, timeLabel, titleLabel, messageLabel].forEach { $0.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(_ colors: ThemeColors) {
        caption.textColor = colors.secondaryText
        timeLabel.textColor = colors.controlAccent
        titleLabel.textColor = colors.primaryText
        messageLabel.textColor = colors.otherMonthText
        joinButton.attributedTitle = NSAttributedString(string: "Join", attributes: [
            .foregroundColor: colors.controlAccent,
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        ])
        joinButton.ringColor = colors.controlAccent
        joinButton.layer?.backgroundColor = colors.surface0.cgColor
        joinButton.layer?.borderColor = colors.surface1.cgColor
        joinButton.layer?.borderWidth = 1
    }

    func set(event: EventSnapshot?, now: Date, calendar: Calendar) {
        representedEvent = event
        if let event {
            let inProgress = event.start <= now && event.end > now
            if inProgress {
                timeLabel.stringValue = "Now"
            } else {
                let f = DateFormatter()
                f.calendar = calendar
                f.timeZone = calendar.timeZone
                f.locale = .autoupdatingCurrent
                f.dateStyle = .none
                f.timeStyle = .short
                timeLabel.stringValue = f.string(from: event.start)
            }
            timeLabel.isHidden = false
            titleLabel.stringValue = event.title
            titleLabel.toolTip = event.title
            titleLabel.isHidden = false
            messageLabel.isHidden = true
            joinButton.isHidden = event.meetingURL == nil
            if let url = event.meetingURL, let provider = MeetingLinkParser.classify(url)?.provider {
                joinButton.toolTip = "Join " + provider.displayName + " meeting"
                setButtonAccessibilityLabel(joinButton, AccessibilityText.joinButton(providerName: provider.displayName, title: event.title))
            } else {
                joinButton.toolTip = "Join meeting"
                setButtonAccessibilityLabel(joinButton, AccessibilityText.joinButton(providerName: nil, title: event.title))
            }
        } else {
            timeLabel.stringValue = ""
            timeLabel.isHidden = true
            titleLabel.stringValue = ""
            titleLabel.toolTip = nil
            titleLabel.isHidden = true
            messageLabel.isHidden = false
            joinButton.isHidden = true
            setButtonAccessibilityLabel(joinButton, "Join meeting")
        }
        setAccessibilityLabel(AccessibilityText.upNext(event: event, now: now, calendar: calendar, locale: .autoupdatingCurrent))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        caption.frame = CGRect(x: 2, y: 7, width: 40, height: 14)
        if !messageLabel.isHidden {
            messageLabel.frame = CGRect(x: 46, y: 6, width: max(0, w - 50), height: 16)
            timeLabel.frame = .zero
            titleLabel.frame = .zero
            joinButton.frame = .zero
            return
        }
        let joinW: CGFloat = joinButton.isHidden ? 0 : 36
        joinButton.frame = CGRect(x: w - joinW, y: 3, width: joinW, height: 22)
        let timeW: CGFloat = timeLabel.isHidden ? 0 : 50
        timeLabel.frame = CGRect(x: 46, y: 7, width: timeW, height: 14)
        let titleX = 46 + (timeLabel.isHidden ? 0 : timeW + 4)
        let titleW = max(0, w - titleX - (joinButton.isHidden ? 0 : joinW + 4))
        titleLabel.frame = CGRect(x: titleX, y: 5, width: titleW, height: 18)
    }

    @objc private func joinClicked() {
        guard let representedEvent else { return }
        onJoin?(representedEvent)
    }

    var focusTarget: NSView? { joinButton.isHidden ? nil : joinButton }

    func qaRowText() -> String {
        if let e = representedEvent {
            return "upnext \(timeLabel.stringValue) | \(titleLabel.stringValue) | join=\(!joinButton.isHidden) | event=\(e.eventIdentifier)"
        }
        return "upnext Nothing coming up"
    }

}
