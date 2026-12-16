import AppKit
import os

private let log = Logger(subsystem: "com.steveafrost.Glance", category: "app")

/// QA only: renders a whole window — titlebar, toolbar and content — to a PNG
/// through `cacheDisplay`, which draws into a bitmap rather than reading the
/// screen. That means it needs no Screen Recording permission, so docs images
/// can be produced on any machine, including one with no calendar account
/// (`--qa-demo-data`).
///
/// `CalendarContentView.publishPopoverDump` handles the borderless popover,
/// which has no titlebar; this handles real windows like Settings.
enum WindowQADump {
    static let pasteboard = NSPasteboard.Name("com.steveafrost.Glance.qa")
    static let pngType = NSPasteboard.PasteboardType("com.steveafrost.glance.window.png")

    /// Transparent margin around the window, in points.
    private static let padding: CGFloat = 20
    /// Corner radius of the window's card.
    private static let cornerRadius: CGFloat = 10

    /// Render `window` at `scale` and publish it on the QA pasteboard.
    ///
    /// The window is ordered front first so its titlebar and toolbar have a
    /// backing layer to draw into; `--keep-open` stops the calendar hiding
    /// itself when that makes the app active.
    @MainActor
    static func publish(_ window: NSWindow, label: String, scale: CGFloat = 2) {
        guard let view = window.contentView?.superview ?? window.contentView else {
            log.notice("qa dump-\(label, privacy: .public): no content view")
            return
        }
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        if ProcessInfo.processInfo.arguments.contains("--qa-keys") {
            logScrollLayout(in: window.contentView ?? view, root: view, label: label)
        }

        let frame = view.bounds
        guard frame.width > 1, frame.height > 1 else {
            log.notice("qa dump-\(label, privacy: .public): window has no size")
            return
        }

        // Pass 1: the window into its own bitmap. `cacheDisplay` always draws at
        // the destination bitmap's origin, so it cannot be offset directly.
        guard let cardRep = bitmap(size: frame.size, scale: scale) else { return }
        cardRep.size = frame.size
        guard let cardCtx = NSGraphicsContext(bitmapImageRep: cardRep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = cardCtx
        view.cacheDisplay(in: frame, to: cardRep)
        captureScrollDocuments(in: window.contentView ?? view, root: view, into: cardCtx, scale: scale)
        NSGraphicsContext.restoreGraphicsState()

        // Pass 2: rounded card on a transparent margin, so the image reads as a
        // floating window on any page background.
        let pad = padding
        let total = CGSize(width: frame.width + pad * 2, height: frame.height + pad * 2)
        guard let rep = bitmap(size: total, scale: scale) else { return }
        rep.size = total
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        let cardRect = CGRect(x: pad, y: pad, width: frame.width, height: frame.height)
        cg.addPath(CGPath(roundedRect: cardRect, cornerWidth: cornerRadius,
                          cornerHeight: cornerRadius, transform: nil))
        cg.clip()
        if let image = cardRep.cgImage { cg.draw(image, in: cardRect) }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        let pb = NSPasteboard(name: pasteboard)
        pb.clearContents()
        pb.setData(data, forType: pngType)
        let dims = "\(Int(total.width))x\(Int(total.height))@\(Int(scale))x"
        log.notice("qa dump-\(label, privacy: .public) published \(dims, privacy: .public)")
    }

    /// cacheDisplay draws the AppKit chrome from the theme frame but skips the
    /// SwiftUI body inside its NSHostingView. Render each scroll view's document
    /// view into the card at its place in the window so Settings keeps its body.
    @MainActor
    private static func captureScrollDocuments(in view: NSView, root: NSView, into ctx: NSGraphicsContext, scale: CGFloat) {
        if let scroll = view as? NSScrollView, let document = scroll.documentView {
            captureDocument(document, in: scroll, root: root, into: ctx, scale: scale)
        }
        for subview in view.subviews {
            captureScrollDocuments(in: subview, root: root, into: ctx, scale: scale)
        }
    }

    @MainActor
    private static func captureDocument(_ document: NSView, in scroll: NSScrollView, root: NSView,
                                        into ctx: NSGraphicsContext, scale: CGFloat) {
        document.layoutSubtreeIfNeeded()
        document.displayIfNeeded()
        guard document.bounds.width > 1, document.bounds.height > 1,
              let docRep = bitmap(size: document.bounds.size, scale: scale) else { return }
        docRep.size = document.bounds.size
        guard let docCtx = NSGraphicsContext(bitmapImageRep: docRep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = docCtx
        document.cacheDisplay(in: document.bounds, to: docRep)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = docRep.cgImage else { return }
        let clip = scroll.contentView
        let rootHeight = root.bounds.height
        // The theme frame is flipped (top-left origin); the bitmap context is
        // bottom-left. Convert the scroll and document rects into the bitmap
        // context so a short tab with a toolbar inset lands below the toolbar.
        func inCard(_ rect: NSRect) -> CGRect {
            if root.isFlipped {
                return CGRect(x: rect.minX, y: rootHeight - rect.maxY,
                              width: rect.width, height: rect.height)
            }
            return rect
        }
        let clipRect = inCard(root.convert(clip.bounds, from: clip))
        let docRect = inCard(root.convert(document.bounds, from: document))
        let cg = ctx.cgContext
        cg.saveGState()
        cg.clip(to: clipRect)
        cg.draw(image, in: docRect)
        cg.restoreGState()
    }

    @MainActor
    private static func logScrollLayout(in view: NSView, root: NSView, label: String) {
        if let scroll = view as? NSScrollView, let document = scroll.documentView {
            let clip = scroll.contentView
            let win = scroll.window
            let clipRect = root.convert(clip.bounds, from: clip)
            let docRect = root.convert(document.bounds, from: document)
            let line = "QA_WINDOW label=" + label
                + " window=" + String(describing: win?.frame ?? .zero)
                + " contentLayout=" + String(describing: win?.contentLayoutRect ?? .zero)
                + " rootFrame=" + String(describing: root.frame)
                + " rootBounds=" + String(describing: root.bounds)
                + " scrollFrame=" + String(describing: scroll.frame)
                + " scrollBounds=" + String(describing: scroll.bounds)
                + " insets=" + String(describing: scroll.contentInsets)
                + " clipFrame=" + String(describing: clip.frame)
                + " clipBounds=" + String(describing: clip.bounds)
                + " clipRect=" + String(describing: clipRect)
                + " docFrame=" + String(describing: document.frame)
                + " docBounds=" + String(describing: document.bounds)
                + " docRect=" + String(describing: docRect)
                + " docFlipped=" + (document.isFlipped ? "1" : "0")
                + " clipFlipped=" + (clip.isFlipped ? "1" : "0")
                + " rootFlipped=" + (root.isFlipped ? "1" : "0")
            qaWriteSummary(line)
        }
        for subview in view.subviews { logScrollLayout(in: subview, root: root, label: label) }
    }

    private static func bitmap(size: CGSize, scale: CGFloat) -> NSBitmapImageRep? {
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
    }
}
