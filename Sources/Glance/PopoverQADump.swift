import AppKit
import GlanceCore
import os

private let log = Logger(subsystem: "com.steveafrost.Glance", category: "app")

/// QA only (`--qa-keys dump-popover`): renders the whole calendar popover —
/// header, month grid and agenda — to a PNG through `cacheDisplay`, which draws
/// into a bitmap rather than reading the screen. That means it needs no Screen
/// Recording permission, so docs images can be produced on any machine,
/// including one with no calendar account (`--qa-demo-data`).
extension CalendarContentView {
    static let popoverPasteboard = NSPasteboard.Name("com.steveafrost.Glance.qa")

    /// Transparent margin around the card, in points.
    private static let padding: CGFloat = 20
    /// Corner radius of the card, matching the popover's own shape.
    private static let cornerRadius: CGFloat = 12

    /// Render at `scale` (2 = Retina) and publish on the QA pasteboard, or write
    /// to `path` when given. A relative `path` lands in the app's container tmp;
    /// the sandbox blocks writes elsewhere.
    func publishPopoverDump(background: NSColor, path: String?, scale: CGFloat = 2) {
        layoutSubtreeIfNeeded()
        let card = bounds.size
        guard card.width > 1, card.height > 1 else {
            log.notice("qa dump-popover: content view has no size")
            return
        }
        let pad = Self.padding
        let total = CGSize(width: card.width + pad * 2, height: card.height + pad * 2)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((total.width * scale).rounded()),
            pixelsHigh: Int((total.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = total // points, so the context scales by `scale`
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }

        // Pass 1: draw the popover into its own bitmap. `cacheDisplay` always
        // draws at the destination bitmap's origin, so it cannot be offset
        // directly — the card is composited instead.
        guard let cardRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((card.width * scale).rounded()),
            pixelsHigh: Int((card.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        cardRep.size = card
        guard let cardCtx = NSGraphicsContext(bitmapImageRep: cardRep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = cardCtx
        cardCtx.cgContext.setFillColor(background.cgColor)
        cardCtx.cgContext.fill(CGRect(origin: .zero, size: card))
        cacheDisplay(in: bounds, to: cardRep)
        NSGraphicsContext.restoreGraphicsState()

        // Pass 2: rounded card on a transparent margin, so the image reads as a
        // floating panel on any page background.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        let cardRect = CGRect(x: pad, y: pad, width: card.width, height: card.height)
        cg.addPath(CGPath(roundedRect: cardRect, cornerWidth: Self.cornerRadius,
                          cornerHeight: Self.cornerRadius, transform: nil))
        cg.clip()
        cg.draw(cardRep.cgImage!, in: cardRect)
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let dims = "\(Int(total.width))x\(Int(total.height))@\(Int(scale))x"

        if let path {
            let resolved = path.hasPrefix("/")
                ? URL(fileURLWithPath: path)
                : URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(path)
            do {
                try data.write(to: resolved)
                log.notice("qa dump-popover wrote \(resolved.path, privacy: .public) \(dims, privacy: .public)")
            } catch {
                log.notice("qa dump-popover write failed: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            let pb = NSPasteboard(name: Self.popoverPasteboard)
            pb.clearContents()
            pb.setData(data, forType: .init("com.steveafrost.glance.popover.png"))
            log.notice("qa dump-popover published \(dims, privacy: .public)")
        }
    }
}


/// Write one plain-text QA line to stdout. Unbuffered so it lands before the process exits.
func qaWriteSummary(_ line: String) {
    guard let data = (line + "\n").data(using: .utf8) else { return }
    FileHandle.standardOutput.write(data)
}

/// QA only: walk the live AppKit accessibility tree of a window and print one line per element.
@MainActor
func qaPrintAccessibilityTree(root: Any, surface: String) {
    NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
    qaWriteSummary("QA_A11Y surface=\(surface)")
    if let window = root as? NSWindow {
        window.displayIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    var seen = Set<ObjectIdentifier>()
    func walk(_ object: Any, depth: Int) {
        guard depth <= 24 else { return }
        guard let obj = object as? NSObject else { return }
        if let view = obj as? NSView, view.isHidden { return }
        let id = ObjectIdentifier(obj)
        guard seen.insert(id).inserted else { return }
        let ax = obj as? any NSAccessibilityProtocol
        let role = ax?.accessibilityRole()?.rawValue ?? ""
        let label = ax?.accessibilityLabel() ?? ""
        let value = qaA11YString(ax?.accessibilityValue())
        let help = ax?.accessibilityHelp() ?? ""
        let enabled = ax?.isAccessibilityEnabled() ?? true
        let isElement = ax?.isAccessibilityElement() ?? false
        if isElement || role == "AXWindow" {
            qaWriteSummary("QA_A11Y surface=\(surface) role=\(role) label=\"\(qaA11YEscaped(label))\" value=\"\(qaA11YEscaped(value))\" help=\"\(qaA11YEscaped(help))\" enabled=\(enabled ? "true" : "false")")
        }
        if let view = obj as? NSView {
            let cls = String(describing: type(of: obj))
            if cls.contains("Hosting") {
                let kids = ax?.accessibilityChildren() ?? []
                let flag = String(describing: NSApplication.shared.value(forKey: "accessibilityEnhancedUserInterface"))
                qaWriteSummary("QA_TREE class=" + cls + " role=" + role + " flag=" + flag + " axChildren=" + String(kids.count) + " subviews=" + String(view.subviews.count))
                for k in kids {
                    let krole = (k as? any NSAccessibilityProtocol)?.accessibilityRole()?.rawValue ?? ""
                    qaWriteSummary("QA_TREE child class=" + String(describing: type(of: k)) + " role=" + krole)
                }
                for s in view.subviews.prefix(30) {
                    let srole = (s as? any NSAccessibilityProtocol)?.accessibilityRole()?.rawValue ?? ""
                    qaWriteSummary("QA_TREE subview class=" + String(describing: type(of: s)) + " role=" + srole)
                }
            }
        }
        if let table = obj as? NSTableView {
            table.layoutSubtreeIfNeeded()
            for row in 0..<table.numberOfRows {
                if let rowView = table.rowView(atRow: row, makeIfNecessary: true) {
                    walk(rowView, depth: depth + 1)
                }
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) {
                    walk(cell, depth: depth + 1)
                }
            }
        }
        var children = ax?.accessibilityChildren() ?? []
        if let view = obj as? NSView {
            children.append(contentsOf: view.subviews)
        }
        for child in children {
            walk(child, depth: depth + 1)
        }
    }
    walk(root, depth: 0)
}

private func qaA11YString(_ value: Any?) -> String {
    guard let value else { return "" }
    if let s = value as? String { return s }
    if let n = value as? NSNumber { return n.stringValue }
    return String(describing: value)
}

private func qaA11YEscaped(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\r", with: "\\r")
        .replacingOccurrences(of: "\n", with: "\\n")
        .replacingOccurrences(of: "\t", with: "\\t")
}

extension CalendarContentView {
    /// Print the running popover geometry and visible row text for the CI log.
    func printQAPopoverSummary(surface: String) {
        qaWriteSummary("QA_SUMMARY surface=\(surface)")
        guard let window else {
            qaWriteSummary("QA_SUMMARY error=no-window")
            return
        }
        layoutSubtreeIfNeeded()
        let windowFrame = window.frame
        let contentSize = bounds.size
        let slotHeight = quickAddAreaHeight
        let upHeight = upNext.isHidden ? 0 : upNext.frame.height
        let gridHeight = grid.frame.height
        let agendaHeight = agenda.frame.height
        let dividerGap = Self.gapAboveDivider + 1 + Self.gapBelowDivider
        let padding = PopoverWindow.padding * 2
        qaWriteSummary("QA_SUMMARY kind=popover")
        qaWriteSummary("QA_SUMMARY window_width=\(Int(windowFrame.width.rounded()))")
        qaWriteSummary("QA_SUMMARY window_height=\(Int(windowFrame.height.rounded()))")
        qaWriteSummary("QA_SUMMARY content_width=\(Int(contentSize.width.rounded()))")
        qaWriteSummary("QA_SUMMARY content_height=\(Int(contentSize.height.rounded()))")
        qaWriteSummary("QA_SUMMARY header_height=\(Int(Self.headerHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY quickadd_height=\(Int(slotHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY upnext_height=\(Int(upHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY grid_height=\(Int(gridHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY agenda_height=\(Int(agendaHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY divider_gap_height=\(Int(dividerGap.rounded()))")
        qaWriteSummary("QA_SUMMARY window_padding_height=\(Int(padding.rounded()))")
        qaWriteSummary("QA_SUMMARY arrow_height=\(Int(PopoverWindow.arrowHeight.rounded()))")
        qaWriteSummary("QA_SUMMARY row=grid \(grid.qaRowText())")
        if searching {
            qaWriteSummary("QA_SUMMARY row=search-field value=\(search.field.stringValue)")
        } else {
            qaWriteSummary("QA_SUMMARY row=\(quickAdd.qaRowText())")
        }
        qaWriteSummary("QA_SUMMARY row=\(upNext.qaRowText())")
        if searching, showsSearchResults {
            qaWriteSummary("QA_SUMMARY selected_search=\(searchResults.qaSelectedIndex.map(String.init) ?? "-1")")
            for row in searchResults.qaRowTexts() {
                qaWriteSummary("QA_SUMMARY row=search \(row)")
            }
        }
        if !agenda.isHidden {
            for row in agenda.qaRowTexts() {
                qaWriteSummary("QA_SUMMARY row=agenda \(row)")
            }
        }
    }
}
