import DesignSystem
import Foundation
import NetworkingKit
import Testing
@testable import AppFeature

@Suite("When First Light plays")
@MainActor
struct FirstLightLaunchTests {
    @Test("Once, on the first run nobody has seen")
    func first() {
        #expect(FirstLightLaunch().plays)
    }

    @Test("Never for someone who was here before", arguments: [
        \FirstLightLaunch.wasPresented, \.hasFinishedFirstRun, \.hasAnsweredConsent, \.hasAgeRange, \.hasID, \.hasProgress, \.isStopped,
    ] as [WritableKeyPath<FirstLightLaunch, Bool>])
    func returning(_ sign: WritableKeyPath<FirstLightLaunch, Bool>) {
        var launch = FirstLightLaunch()
        launch[keyPath: sign] = true
        #expect(!launch.isFirstRun && !launch.plays)
    }

    @Test("A new student who opened a link, or uses VoiceOver or Reduce Motion, goes straight in",
          arguments: [\FirstLightLaunch.isRouted, \.reducesMotion, \.usesVoiceOver] as [WritableKeyPath<FirstLightLaunch, Bool>])
    func bypass(_ reason: WritableKeyPath<FirstLightLaunch, Bool>) {
        var launch = FirstLightLaunch()
        launch[keyPath: reason] = true
        #expect(launch.isFirstRun && !launch.plays)
    }

    @Test("Not before Meet Merc: he says hello himself")
    func longFirstRun() {
        var launch = FirstLightLaunch()
        launch.opensOnAge = false
        #expect(!launch.plays)
    }

    @Test("What the device remembers is read from its defaults")
    func defaults() throws {
        let suite = "first-light-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(FirstLightLaunch(defaults: defaults, flags: R2Flags()).isFirstRun)
        defaults.set(true, forKey: FirstLightLaunch.presentedKey)
        #expect(FirstLightLaunch(defaults: defaults, flags: R2Flags()).wasPresented)
        defaults.removeObject(forKey: FirstLightLaunch.presentedKey)
        // An upgrade from any earlier version.
        defaults.set(true, forKey: OnboardingFlow.storageKey)
        #expect(!FirstLightLaunch(defaults: defaults, flags: R2Flags()).isFirstRun)
        #expect(!FirstLightLaunch(defaults: defaults, flags: R2Flags([.shortOnboarding: false])).opensOnAge)
    }

    #if DEBUG
    @Test("Debug launches", arguments: [
        ([], .automatic), (["-FirstLight", "YES", "-GateStep", "age"], .replay), (["-UITests"], .never),
        (["-UITests", "-FirstLight", "auto"], .automatic), (["-FirstLight", "NO"], .never), (["-GateStep", "age"], .never),
    ] as [([String], FirstLightLaunch.Asked)])
    func debug(arguments: [String], asked: FirstLightLaunch.Asked) {
        #expect(FirstLightLaunch.asked(arguments) == asked)
    }
    #endif
}
