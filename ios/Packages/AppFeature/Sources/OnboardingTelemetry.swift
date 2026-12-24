import Foundation
import OSLog

/// Local-only OSLog sink for the first-run flow and consent gate.
///
/// Visible in Console.app under subsystem `com.mayoailiteracy.mercurius`,
/// category `Onboarding`; nothing leaves the device. Every value logged is
/// a short, non-PII state marker. Nothing about the student's age is logged:
/// not the number, not the range, not which way the check went.
enum OnboardingTelemetry {
    private static let log = Logger(
        subsystem: "com.mayoailiteracy.mercurius",
        category: "Onboarding"
    )

    /// The flow mounted. `mode` is "full" (first run) or "gateOnly".
    static func gateShown(mode: String) {
        log.info("onboarding.gate_shown mode=\(mode, privacy: .public)")
    }

    static func ageAnswered() {
        log.info("onboarding.age_answered")
    }

    static func disclosureAccepted() {
        log.info("onboarding.disclosure_accepted")
    }

    static func disclosurePaused() {
        log.info("onboarding.disclosure_paused")
    }

    /// "Got it" on the limits screen — the moment consent is recorded.
    static func limitsAcked() {
        log.info("onboarding.limits_acked")
    }

    static func pathShown() {
        log.info("onboarding.path_shown")
    }

    /// `track` is "basics" or "deepDive".
    static func startLesson1(track: String) {
        log.info("onboarding.start_lesson_1 track=\(track, privacy: .public)")
    }

    static func justChat() {
        log.info("onboarding.just_chat")
    }

    /// Spec R2: the first run ended on Ask (coaching on), Your path skipped.
    static func landedOnAsk() {
        log.info("onboarding.landed_on_ask")
    }
}
