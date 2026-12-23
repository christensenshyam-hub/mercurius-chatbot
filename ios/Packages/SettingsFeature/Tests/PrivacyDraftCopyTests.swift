import Foundation
import Testing
@testable import SettingsFeature

/// What the privacy sentences must and must not say. The numbers are the
/// server's (`lib/scheduler.js`).
@Suite("Privacy wording (draft)")
struct PrivacyDraftCopyTests {

    private var all: [String] {
        [PrivacyDraftCopy.deleteAlert(studyAlso: true), PrivacyDraftCopy.deleteFooter(),
         PrivacyDraftCopy.deleteFooter(device: "Mac"), PrivacyDraftCopy.whereMessagesGo, PrivacyDraftCopy.howLong,
         PrivacyDraftCopy.anthropic, PrivacyDraftCopy.noAccounts, PrivacyDraftCopy.deleteEverything(studyAlso: true),
         PrivacyDraftCopy.studyFooter, PrivacyDraftCopy.studyDisclosure]
    }

    @Test("The old claims are gone", arguments: [
        "right away", "90 days", "photos for 24 hours", "on this device only", "never on our server",
        "isn't saved", "only thing", "never ask for your name",
    ])
    func oldClaims(claim: String) {
        for text in all { #expect(!text.contains(claim), "\(text)") }
    }

    @Test("How long chats, photos and reports are kept, and what Anthropic keeps")
    func retention() {
        #expect(PrivacyDraftCopy.howLong.contains("for 30 days"))
        #expect(PrivacyDraftCopy.howLong.contains("after an hour"))
        #expect(PrivacyDraftCopy.howLong.contains("180 days"))
        #expect(PrivacyDraftCopy.anthropic.contains("within 30 days"))
        #expect(PrivacyDraftCopy.anthropic.contains("up to 2 years"))
        #expect(PrivacyDraftCopy.studyDisclosure.contains("up to 24 hours"))
    }

    @Test("The one place a name is typed is named (`CertificateStore`)")
    func certificateName() {
        #expect(PrivacyDraftCopy.noAccounts.contains("your name on a certificate, it stays on this device"))
    }

    @Test("Practice: the chat question, Merc's answer for a photo, and earlier questions are all named")
    func practice() {
        for text in [PrivacyDraftCopy.studyFooter, PrivacyDraftCopy.studyDisclosure] {
            #expect(text.contains("your question"))
            #expect(text.contains("for a photo, Merc's answer to it"))
            #expect(text.contains("earlier practice questions"))
        }
    }

    @Test("The Mac names itself and no study topics")
    func mac() {
        #expect(PrivacyDraftCopy.deleteAlert(studyAlso: false, device: "Mac")
                == "This erases your chats, lessons, streak and progress on this Mac and on our server, "
                + "and gives you a new anonymous ID. This can't be undone.")
    }
}
