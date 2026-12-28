import Foundation
#if os(iOS)
import UIKit
#endif

/// The only three taps Merc has. There is no sound.
public enum MercHaptic: String, CaseIterable, Sendable {
    case sent, firstTryCorrect, keptIt

    /// The haptic an event earns, or nil. Every other event is silent.
    static func haptic(for event: MercEvent) -> MercHaptic? {
        switch event {
        case .messageSent: return .sent
        case .firstTryCorrect: return .firstTryCorrect
        case .keptIt: return .keptIt
        default: return nil
        }
    }
}

/// Plays them. Injected into `MercMotion`, so a test can count them.
///
/// iOS has no public way to read "System Haptics" in Settings. UIKit's
/// feedback generators obey it themselves, so `live` uses those and nothing
/// lower level: with the setting off they do nothing.
@MainActor
public struct MercHaptics {
    /// For an app-level switch, if there is one. The system's own setting is
    /// applied after this either way.
    public var isEnabled: () -> Bool
    public var play: (MercHaptic) -> Void

    public init(isEnabled: @escaping () -> Bool = { true }, play: @escaping (MercHaptic) -> Void) {
        self.isEnabled = isEnabled
        self.play = play
    }

    func callAsFunction(_ haptic: MercHaptic) {
        if isEnabled() { play(haptic) }
    }

    /// Not `none`: passed as an optional argument that would mean nil.
    public static let silent = MercHaptics { _ in }

    public static let live = MercHaptics { haptic in
        #if os(iOS)
        switch haptic {
        case .sent: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .firstTryCorrect: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .keptIt: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        #endif
    }
}
