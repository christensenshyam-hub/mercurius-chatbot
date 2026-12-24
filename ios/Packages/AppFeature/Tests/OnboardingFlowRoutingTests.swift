import Foundation
import Testing
@testable import AppFeature

@Suite("OnboardingFlow routing")
struct OnboardingFlowRoutingTests {

    @Test("Full mode opens on Meet Merc; gate-only skips straight to the age check")
    func initialStep() {
        #expect(OnboardingFlow.initialStep(for: .full) == .meet)
        #expect(OnboardingFlow.initialStep(for: .gateOnly) == .age)
    }

    @Test("A stored under-13 band opens either mode on the stop screen")
    func blockedInitialStep() {
        #expect(OnboardingFlow.initialStep(for: .full, band: .under13) == .underThirteen)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, band: .under13) == .underThirteen)
        #expect(OnboardingFlow.initialStep(for: .full, band: nil) == .meet)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, band: nil) == .age)
    }

    @Test("A device that already holds a 13-or-over band isn't asked again", arguments: [AgeBand.teen13to17, .adult18plus])
    func knownBandSkipsTheQuestion(band: AgeBand) {
        #expect(OnboardingFlow.initialStep(for: .full, band: band) == .meet)
        #expect(OnboardingFlow.stepAfterMeet(band: band) == .disclosure)
        #expect(OnboardingFlow.initialStep(for: .gateOnly, band: band) == .disclosure)
        #expect(OnboardingFlow.stepAfterMeet(band: nil) == .age)
    }

    @Test("A full run interrupted on Your path resumes there, not at Meet Merc (AUD-35)")
    func resumesOnYourPath() {
        // Consent is recorded at "Got it", one screen before the flow ends.
        #expect(OnboardingFlow.initialStep(for: .full, consentCurrent: true) == .path)
        #expect(OnboardingFlow.initialStep(for: .full, consentCurrent: false) == .meet)
        // Gate-only runs exist because consent isn't current; they always
        // start at the age check.
        #expect(OnboardingFlow.initialStep(for: .gateOnly, consentCurrent: true) == .age)
        // A block in force wins over everything.
        #expect(OnboardingFlow.initialStep(for: .full, band: .under13, consentCurrent: true) == .underThirteen)
    }

    @Test("Consent counts as current only at ConsentGate.currentVersion")
    func consentIsCurrent() throws {
        let suite = "onboarding-consent-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!OnboardingFlow.consentIsCurrent(defaults: defaults))
        defaults.set(ConsentGate.currentVersion - 1, forKey: ConsentGate.storageKey)
        #expect(!OnboardingFlow.consentIsCurrent(defaults: defaults))
        defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        #expect(OnboardingFlow.consentIsCurrent(defaults: defaults))
    }

    @Test("The age answer routes to the disclosure or the stop screen")
    func afterAge() {
        #expect(OnboardingFlow.step(afterAge: .teen13to17) == .disclosure)
        #expect(OnboardingFlow.step(afterAge: .adult18plus) == .disclosure)
        #expect(OnboardingFlow.step(afterAge: .under13) == .underThirteen)
    }

    @Test("After the limits ack, full mode shows Your path; gate-only is done")
    func afterLimits() {
        #expect(OnboardingFlow.stepAfterLimits(mode: .full) == .path)
        #expect(OnboardingFlow.stepAfterLimits(mode: .gateOnly) == nil)
    }

    @Test("hasSeenOnboarding key is unchanged from 2.2.0")
    func storageKey() {
        #expect(OnboardingFlow.storageKey == "hasSeenOnboarding")
    }

    @Test("Every step has the documented -GateStep spelling")
    func stepSpellings() {
        #expect(OnboardingFlow.Step.allCases.map(\.rawValue) ==
                ["meet", "age", "underThirteen", "disclosure", "paused", "limits", "path", "welcome"])
    }

    @Test("-GateStep parses a known step and ignores everything else")
    func debugStartStep() {
        #expect(OnboardingFlow.debugStartStep(arguments: ["-GateStep", "paused"]) == .paused)
        #expect(OnboardingFlow.debugStartStep(arguments: ["-UITests", "YES", "-GateStep", "limits"]) == .limits)
        #expect(OnboardingFlow.debugStartStep(arguments: []) == nil)
        #expect(OnboardingFlow.debugStartStep(arguments: ["-GateStep"]) == nil)
        #expect(OnboardingFlow.debugStartStep(arguments: ["-GateStep", "bogus"]) == nil)
    }
}
