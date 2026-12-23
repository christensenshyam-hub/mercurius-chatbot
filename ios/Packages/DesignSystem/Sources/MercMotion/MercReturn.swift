import SwiftUI

/// Hello again: at most once each time the app is opened, and once each time
/// it comes back from the background. One owner, at the root; a page with a
/// `mercStage` on it answers `count` with `MercEvent.returned` if he is there
/// and free, or lets it pass. Nothing is kept for later.
///
/// Only the background counts as away. A permission dialog, Control Center
/// and the app switcher make the app inactive and no more.
@MainActor
@Observable
public final class MercReturn {
    /// Goes up when he may say hello.
    public private(set) var count = 0

    /// The app has been away, or has only just been opened, and nothing has
    /// taken this one's greeting yet.
    @ObservationIgnored private var isDue = true
    /// There is a page to be greeted on.
    @ObservationIgnored private var hasPage = false
    /// The app has come to the front since it was last away; it usually does
    /// before the first page is up.
    @ObservationIgnored private var isForward = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private let isOff: Bool
    @ObservationIgnored private let settles: Duration

    /// `settles`: until the page is still, and a link that opened the app has
    /// come in.
    public init(isOff: Bool = false, settles: Duration = .milliseconds(280)) {
        self.isOff = isOff
        self.settles = settles
    }

    /// The first page is up.
    public func opened(isActive: Bool) {
        hasPage = true
        if isActive || isForward { cameForward() }
    }

    public func wentAway() {
        pending?.cancel()
        isDue = true
        isForward = false
    }

    public func cameForward() {
        isForward = true
        guard isDue, hasPage, !isOff else { return }
        isDue = false
        pending = Task { [settles] in
            try? await Task.sleep(for: settles)
            if !Task.isCancelled { count += 1 }
        }
    }

    /// First Light has played, or something asked for the student's attention:
    /// this opening has no greeting.
    public func skip() {
        isDue = false
        pending?.cancel()
    }
}

public extension EnvironmentValues {
    @Entry var mercReturn: MercReturn?
}

public extension View {
    /// Says hello again on this page. `isFree`: nothing covers it, the
    /// keyboard is down, no work is going on and VoiceOver is off.
    func mercGreetsReturn(_ motion: MercMotion, when isFree: @escaping @MainActor () -> Bool = { true }) -> some View {
        modifier(MercGreetsReturn(motion: motion, isFree: isFree))
    }
}

private struct MercGreetsReturn: ViewModifier {
    let motion: MercMotion
    let isFree: @MainActor () -> Bool
    @Environment(\.mercReturn) private var mercReturn
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        content.onChange(of: mercReturn?.count) { old, new in
            // Only a new one: not the first time this page hears of it.
            guard old != nil, new != nil, !voiceOver, motion.cast.member == .merc, isFree() else { return }
            motion.send(.returned)
        }
    }
}
