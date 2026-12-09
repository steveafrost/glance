import AppKit
import GlanceCore
import StoreKit

/// Decides when to ask for a rating and makes the one system request.
@MainActor
final class ReviewPrompt {
    private let prefs = Preferences.shared
    private var requestedThisLaunch = false
    private var anchor: ReviewAnchorController?

    /// Count a real launch once. QA runs, including the docs screenshots, must
    /// not move the threshold or show a sheet.
    func recordLaunch() {
        guard !isQA else { return }
        prefs.recordLaunch()
    }

    /// Call after the calendar window is visible; StoreKit needs a window to
    /// attach the sheet to. The request is not a promise: StoreKit decides
    /// whether to show anything.
    func requestIfNeeded(anchor view: NSView) {
        guard !requestedThisLaunch,
              !isQA,
              ReviewPromptPolicy.shouldRequest(launchCount: prefs.launchCount,
                                               hasRequested: prefs.reviewPromptRequested),
              let window = view.window, window.isVisible else { return }
        requestedThisLaunch = true
        prefs.reviewPromptRequested = true
        let controller = ReviewAnchorController(view: view)
        anchor = controller
        NSApp.activate()
        AppStore.requestReview(in: controller)
    }

    private var isQA: Bool {
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--qa") }
    }
}

/// A view controller whose view is the calendar already in the popover
/// window. StoreKit uses its window to anchor the system review sheet.
@MainActor
private final class ReviewAnchorController: NSViewController {
    init(view: NSView) {
        super.init(nibName: nil, bundle: nil)
        self.view = view
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
