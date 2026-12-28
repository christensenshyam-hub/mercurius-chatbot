import Foundation

/// Rendering capabilities this build declares on POST /api/chat. The server
/// only includes block-markup prompt instructions for clients that declare
/// them — this is the ENTIRE backward-compat story for blocks_v1: shipped
/// builds never send the field, so the server never emits new markers at
/// them. Never remove a token a shipped renderer depends on.
public enum ClientCapabilities {
    /// blocks_v1: [KEY]/[EX] cards + tappable [Q] multiple-choice checks
    /// rendered natively by ChatFeature's BlockParser/CheckQuizCard.
    ///
    /// Plus the device, as the Basics guide reads it (`platform_ios` or
    /// `platform_mac`): its first lesson tells a phone to "tap the microphone
    /// on your keyboard" and a Mac to type, and its email lesson's copy steps
    /// differ. Only the Basics guide reads the platform token; every other
    /// request is answered exactly as without it, and a server from before
    /// Basics accepts any well-formed token and ignores it.
    /// Plus safety_v1: this build reads the `safety` frame and
    /// `complete.safety` (`SafetyNotice`).
    public static let current = ["blocks_v1", platform, safetyV1]

    public static let safetyV1 = "safety_v1"

    /// coach_v1 (Spec R2): this build renders the "Merc asks" card under an
    /// answer (`answer_done` / `coach` / `coach_state` frames). Declared only
    /// when coaching is on for this build and request (`CoachFlag`), so an
    /// app with it off is answered exactly as before.
    public static let coachV1 = "coach_v1"

    /// luna_v1: this reply is shown as Luna's (a Discussion), and mars_v1: as
    /// Mars's (a Debate). Declared per request, so the model has a name only
    /// where the student sees it; a server that doesn't know the token
    /// ignores it.
    public static let lunaV1 = "luna_v1"
    public static let marsV1 = "mars_v1"

    /// The tokens for one chat request.
    public static func tokens(coach: Bool, luna: Bool = false, mars: Bool = false) -> [String] {
        current + (coach ? [coachV1] : []) + (luna ? [lunaV1] : []) + (mars ? [marsV1] : [])
    }

    /// This build's platform token.
    public static var platform: String {
        #if os(macOS)
        return "platform_mac"
        #else
        return "platform_ios"
        #endif
    }
}
