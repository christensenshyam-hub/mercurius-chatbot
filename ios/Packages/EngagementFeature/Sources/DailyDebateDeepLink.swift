import Foundation

/// The `mercurius://daily-debate` link: opens today's Daily Debate. The
/// Daily Debate reminder carries it (the tap target), and the app answers it
/// as a URL too. Pure (no UserNotifications), like `LessonDeepLink`, so the
/// matching is unit-testable on the macOS test host.
public enum DailyDebateDeepLink {
    public static let urlString = "mercurius://daily-debate"

    /// Whether `url` is the Daily Debate link (a trailing slash is fine; any
    /// other scheme, host or path is not).
    public static func matches(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "mercurius",
              url.host(percentEncoded: false)?.lowercased() == "daily-debate"
        else { return false }
        let path = url.path(percentEncoded: false)
        return path.isEmpty || path == "/"
    }

    /// Whether a notification's `userInfo` carries the Daily Debate link
    /// (under the same key as the lesson link).
    public static func matches(userInfo: [AnyHashable: Any]) -> Bool {
        guard let raw = userInfo[LessonDeepLink.userInfoKey] as? String,
              let url = URL(string: raw)
        else { return false }
        return matches(url)
    }
}
