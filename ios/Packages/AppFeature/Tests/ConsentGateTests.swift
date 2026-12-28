import Testing
@testable import AppFeature

@Suite("ConsentGate")
struct ConsentGateTests {

    @Test("Never-consented (0) needs the gate")
    func neverConsented() {
        #expect(ConsentGate.needsGate(storedVersion: 0))
    }

    @Test("The current version does not need the gate")
    func currentVersionPasses() {
        #expect(ConsentGate.currentVersion == 1)
        #expect(!ConsentGate.needsGate(storedVersion: 1))
    }

    @Test("A newer-than-current stored version does not re-gate")
    func newerVersionPasses() {
        #expect(!ConsentGate.needsGate(storedVersion: 2))
    }

    @Test("Storage key is the UserDefaults key the launch args target")
    func storageKey() {
        #expect(ConsentGate.storageKey == "consentVersion")
    }

    /// The XCUITests can't import AppFeature, so `MercuriusUITests.swift`
    /// hard-codes `"-consentVersion", "1"` as the gate bypass. When this
    /// version is bumped, those launch args must be bumped in lockstep or
    /// every UI test will land on the consent gate.
    @Test("currentVersion is pinned to the UI tests' `-consentVersion 1` launch arg")
    func currentVersionMatchesUITestLaunchArgs() {
        #expect(ConsentGate.currentVersion == 1)
    }
}
