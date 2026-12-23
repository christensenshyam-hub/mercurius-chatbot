import Foundation
import Testing
@testable import NetworkingKit

@Suite("R2 flags")
struct R2FlagsTests {
    private func defaults() -> UserDefaults {
        let name = "r2flags.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("The ten flags of the spec, all on by default")
    func defaultsOn() {
        let names = ["commitFirst", "yourTurnDefault", "effortRewards", "studyDays", "testDates", "reviewReminders",
                     "shortOnboarding", "identityCopy", "basicsForAdultsOnly", "usageEvents"]
        #expect(R2Flag.allCases.map(\.rawValue) == names)
        let flags = R2Flags(arguments: [], defaults: defaults())
        #expect(R2Flag.allCases.allSatisfy(flags.isOn))
    }

    @Test("Each flag is turned off by its own launch argument and by UserDefaults", arguments: R2Flag.allCases)
    func overrides(flag: R2Flag) {
        let byArgument = R2Flags(arguments: ["app", "-Flag_\(flag.rawValue)", "NO"], defaults: defaults())
        let stored = defaults()
        stored.set(false, forKey: "Flag_\(flag.rawValue)")
        let byDefaults = R2Flags(arguments: [], defaults: stored)
        for other in R2Flag.allCases {
            #expect(byArgument.isOn(other) == (other != flag))
            #expect(byDefaults.isOn(other) == (other != flag))
        }
        let argumentWins = R2Flags(arguments: ["-Flag_\(flag.rawValue)", "YES"], defaults: stored)
        #expect(argumentWins.isOn(flag))
    }

    @Test("An unclear or missing value is ignored; the last clear one wins")
    func unclear() {
        let store = defaults()
        store.set("maybe", forKey: "Flag_studyDays")
        #expect(R2Flags(arguments: ["-Flag_studyDays"], defaults: store).isOn(.studyDays))
        #expect(R2Flags(arguments: ["-Flag_studyDays", "later"], defaults: store).isOn(.studyDays))
        let twice = ["-Flag_studyDays", "YES", "-Flag_studyDays", "no"]
        #expect(!R2Flags(arguments: twice, defaults: store).isOn(.studyDays))
    }
}
