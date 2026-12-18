import Testing
@testable import ChatFeature

/// The lesson-complete sheet's ways out that aren't its buttons: a tap on
/// the dimmed scrim and VoiceOver's escape (two-finger Z). Both follow one
/// rule, so a certificate-carrying sheet can't be lost to either.
@Suite("LessonCompleteOverlay scrim and escape")
struct LessonCompleteScrimTests {
    @Test("A plain celebration closes on a scrim tap or VoiceOver's escape")
    func plainSheetDismisses() {
        #expect(LessonCompleteOverlay.dismissesWithoutButton(hasAccessory: false))
    }

    @Test("A sheet holding what the completion unlocked closes only from its buttons")
    func accessorySheetStays() {
        #expect(!LessonCompleteOverlay.dismissesWithoutButton(hasAccessory: true))
    }
}
