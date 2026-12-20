import Foundation
import Observation
import NetworkingKit

/// Spec R2: the student's EXPLICIT choice of how new ordinary chats start —
/// "Answer first" or "Guide me first" (`chat.tutoringDefault`). Unset means
/// no explicit preference: new chats answer first (the Spec R2 default).
/// Existing threads keep their own style; this only seeds new ones.
///
/// Only this setting counts as an explicit preference. Before Spec R2 the
/// app had none (question-first was forced), so an upgrade starts unset.
@MainActor
@Observable
public final class TutoringPreferenceStore {
    nonisolated public static let key = "chat.tutoringDefault"

    /// The explicit choice, nil while the student hasn't made one.
    public var explicitDefault: TutoringStyle? {
        didSet { preferences.set(explicitDefault?.rawValue, for: Self.key) }
    }

    @ObservationIgnored private let preferences: PreferenceStore

    public init(preferences: PreferenceStore = UserDefaultsPreferenceStore()) {
        self.preferences = preferences
        self.explicitDefault = Self.storedExplicit(in: preferences)
    }

    /// What a new ordinary chat starts with.
    public var effectiveDefault: TutoringStyle { explicitDefault ?? .answerFirst }

    /// Read straight from storage (the chat model reads it at each new
    /// thread, so a change in Settings applies to the next chat).
    nonisolated public static func storedExplicit(in preferences: PreferenceStore) -> TutoringStyle? {
        preferences.string(for: key).flatMap(TutoringStyle.init(rawValue:))
    }

    nonisolated public static func storedDefault(in preferences: PreferenceStore) -> TutoringStyle {
        storedExplicit(in: preferences) ?? .answerFirst
    }

    /// The Settings picker's labels.
    public static func title(for style: TutoringStyle) -> String {
        switch style {
        case .answerFirst: return "Answer first"
        case .guideFirst: return "Guide me first"
        }
    }
}
