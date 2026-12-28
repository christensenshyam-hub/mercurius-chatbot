import Foundation
import SettingsFeature

/// DRAFT wording for the age screen, the stop screen and "Not now", in one
/// place for the adult and lawyer review (docs/r2-fixes/drafts/gate.md lists
/// the code behind each claim). Nothing on the age screen may say or hint
/// where the cutoff is.
enum GateDraftCopy {
    static let ageTitle = "How old are you?"
    static let ageSubtitle =
        "This device keeps only an age range, never the number you type. Neither is sent to us."
    static let ageFieldLabel = "Your age"
    static let ageError = "Enter your age as a number."
    /// What Continue waits for, at the text sizes where the field can be out
    /// of sight, and for VoiceOver.
    static let ageHint = "Type your age to continue"

    static let stopTitle = "Mercurius is for ages 13 and up"
    /// The stop is stored (`AgeBand.under13`).
    static let stopMessage =
        "Mercurius has stopped on this device and won't send anything from it. "
        + "It stays stopped if you close or reinstall the app. "
        + "If that's a mistake, ask a parent or teacher."
    /// Not stored: `UnderThirteenPolicy.endChatOnly`, or a Keychain that
    /// refused the write.
    static let stopMessageThisLaunch =
        "Mercurius has stopped and won't send anything while this screen is up. "
        + "If that's a mistake, ask a parent or teacher."

    /// Under the stop message, only on a device that still holds an ID: how
    /// to have what is on our server deleted while Settings stays closed.
    static let stopParentTitle = "For a parent or guardian"
    static let stopParentMessage =
        "This device has a Mercurius session ID from before, so chats may still be on our server. "
        + "To have them deleted, copy the whole ID below and email it to \(DeviceOnlyResetNotice.privacyEmail). "
        + "Only its last 4 characters are shown."

    /// "Before you start": how long what a student writes is kept, by us and
    /// by Anthropic.
    static let disclosureRetention =
        "Our server keeps your messages for 30 days, then deletes them (180 days for one you report). "
        + "Photos are deleted once Merc has replied. "
        + "You can delete all of it sooner in Settings → Delete my data & start over. "
        + "Deleting the app doesn't delete them. "
        + "Anthropic says it deletes its copy within 30 days, or later if a message is flagged for breaking its rules "
        + "or the law requires it."

    static let pausedTitle = "Mercurius is paused"
    static let pausedMessage = "You can agree any time — nothing is sent until you do."

    // MARK: The two-screen flow's one agreement ("Meet Merc")

    static let welcomeTitle = "Meet Merc"
    /// With `R2Flag.identityCopy` off.
    static let welcomeLine = "Your AI study tutor for homework and questions about AI."
    static let welcomeLead = "What you agree to"
    static let welcomeMessages =
        "Your messages and any photos are sent through our server to Anthropic's Claude to generate replies."
    static let welcomeRetention =
        "Our server deletes messages after 30 days (180 if you report one), or any time from Settings. "
        + "Deleting the app doesn't. Anthropic keeps its copy up to 30 days, "
        + "longer if flagged or required by law."
    static let welcomeIdentity =
        "No account. An anonymous ID on this device keeps your chats together."
    /// Added to the row above, and a row of its own on the four-screen flow.
    static let usageCounts =
        "The app also sends usage counts without the ID. You can turn those off in Settings."

    static func welcomeRows(mentionsUsage: Bool) -> [(symbol: String, text: String)] {
        [("paperplane", welcomeMessages),
         ("clock.arrow.circlepath", welcomeRetention),
         ("person.crop.circle.badge.questionmark",
          mentionsUsage ? welcomeIdentity + " " + usageCounts : welcomeIdentity)]
    }
}
