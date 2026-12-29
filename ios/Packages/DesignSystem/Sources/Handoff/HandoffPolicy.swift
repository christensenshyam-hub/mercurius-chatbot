import Foundation

/// What a change of host looks like this time.
public enum HandoffPlan: Equatable, Sendable {
    /// Play a script of this kind.
    case scene(HandoffKind)
    /// A plain 0.2 second crossfade from the old page to the new one
    /// (`Motion.fade`): under Reduce Motion, once they have met.
    case crossfade
    /// The new page is simply there. With VoiceOver on, say
    /// `HandoffScript.announcement` once and move the focus to the title.
    case none
}

/// Which plan, from what is true at the tap. Pure, so every case is in a
/// table (`HandoffPolicyTests`).
public enum HandoffPolicy {
    public struct Facts: Equatable, Sendable {
        public var from: CastMember
        public var to: CastMember
        /// The student hasn't seen this host arrive yet.
        public var isFirst: Bool
        /// Either thread, the one left or the one opened, has a crisis line
        /// or is closed over age.
        public var isQuiet = false
        public var voiceOver = false
        public var reduceMotion = false
        /// The student reads at an accessibility text size: the scene's words
        /// don't fit beside the figures.
        public var hasHugeText = false
        /// White iPhone and iPad only. The night look and the Mac keep the
        /// explanation sheet.
        public var isWhite = true

        public init(from: CastMember, to: CastMember, isFirst: Bool, isQuiet: Bool = false, voiceOver: Bool = false,
                    reduceMotion: Bool = false, hasHugeText: Bool = false, isWhite: Bool = true) {
            self.from = from
            self.to = to
            self.isFirst = isFirst
            self.isQuiet = isQuiet
            self.voiceOver = voiceOver
            self.reduceMotion = reduceMotion
            self.hasHugeText = hasHugeText
            self.isWhite = isWhite
        }
    }

    public static func plan(_ facts: Facts) -> HandoffPlan {
        guard facts.isWhite, !facts.isQuiet, !facts.voiceOver, facts.from != facts.to else { return .none }
        if facts.isFirst { return .scene(facts.reduceMotion || facts.hasHugeText ? .still : .full) }
        return facts.reduceMotion ? .crossfade : .scene(.short)
    }
}
