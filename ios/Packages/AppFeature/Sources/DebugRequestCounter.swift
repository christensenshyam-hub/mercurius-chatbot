#if DEBUG
import Foundation
import SwiftUI
import NetworkingKit

/// DEBUG `-CountRequests YES`: counts every request the app's API client
/// starts, for the UI tests that prove nothing is sent before the agreement
/// or behind the under-13 stop. It counts and declines, so the request then
/// goes wherever it was going (the local server, under `-UITests`). URLSession
/// may ask more than once per request: only zero is exact.
final class DebugRequestCounter: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var total = 0

    static var count: Int { lock.withLock { total } }

    static func isEnabled(arguments: [String]) -> Bool { arguments.contains("-CountRequests") }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.withLock { total += 1 }
        return false
    }
}

/// The count, and whether an anonymous ID or the pilot's install id exists,
/// as the accessibility value of a one-point element the UI tests read:
/// `requests=0;session=no;install=no`.
struct DebugGateProbe: View {
    let identity: SessionIdentity

    static let identifier = "debug.gateProbe"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel("Debug")
                .accessibilityValue(value)
                .accessibilityIdentifier(Self.identifier)
        }
    }

    private var value: String {
        let hasSession = (try? identity.existing()) != nil
        let hasInstall = AppEnvironment.curriculumProgressPreferences
            .string(for: LessonPlayerTelemetry.installIdKey) != nil
        return "requests=\(DebugRequestCounter.count);session=\(hasSession ? "yes" : "no");install=\(hasInstall ? "yes" : "no")"
    }
}
#endif
