import Foundation

/// When Glance asks StoreKit for the system review sheet.
public enum ReviewPromptPolicy {
    /// Five normal launches is enough to know the user has tried the app, while
    /// staying quiet for someone who bounced on the first two. The request is
    /// made at the first calendar presentation at or after the threshold, and
    /// StoreKit decides whether to show anything. QA launches do not count; the
    /// app records those separately.
    public static let launchThreshold = 5

    /// One request per installation, only at or after the threshold.
    public static func shouldRequest(launchCount: Int, hasRequested: Bool) -> Bool {
        launchCount >= launchThreshold && !hasRequested
    }
}
