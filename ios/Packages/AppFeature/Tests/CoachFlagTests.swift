import Testing
import Foundation
@testable import AppFeature
@testable import NetworkingKit

/// Spec R2 rollout switch (docs/spec-r2/DESIGN.md §1).
@Suite("Coach flag")
@MainActor
struct CoachFlagTests {
    @Test("Resolution: platform first, then a DEBUG override, then build AND server")
    func resolve() {
        let on = CoachConfig(enabled: true)
        let off = CoachConfig(enabled: false)
        #expect(!CoachFlag.resolve(platformRenders: false, clientAllowed: true, debugOverride: true, cached: on))
        #expect(CoachFlag.resolve(platformRenders: true, clientAllowed: true, debugOverride: nil, cached: on))
        #expect(!CoachFlag.resolve(platformRenders: true, clientAllowed: true, debugOverride: nil, cached: off))
        #expect(!CoachFlag.resolve(platformRenders: true, clientAllowed: true, debugOverride: nil, cached: nil))
        #expect(!CoachFlag.resolve(platformRenders: true, clientAllowed: false, debugOverride: nil, cached: on))
        #expect(CoachFlag.resolve(platformRenders: true, clientAllowed: true, debugOverride: true, cached: nil))
        #expect(!CoachFlag.resolve(platformRenders: true, clientAllowed: true, debugOverride: false, cached: on))
    }

    @Test("`known` tells \"off\" from \"never asked\", which onboarding's words need")
    func known() async {
        let flag = CoachFlag(preferences: InMemoryPreferenceStore(), arguments: [])
        #expect(flag.known == nil)
        await flag.refresh(using: { CoachConfig(enabled: false) })
        #expect(flag.known == false)
        await flag.refresh(using: { CoachConfig(enabled: true) })
        #expect(flag.known == true)
        #expect(CoachFlag(preferences: InMemoryPreferenceStore(), arguments: ["-Coach", "NO"]).known == false)
    }

    @Test("-Coach YES|NO")
    func override() {
        #expect(CoachFlag.override(in: ["-Coach", "YES"]) == true)
        #expect(CoachFlag.override(in: ["-Coach", "no"]) == false)
        #expect(CoachFlag.override(in: ["-Coach"]) == nil)
        #expect(CoachFlag.override(in: ["-Coach", "maybe"]) == nil)
        #expect(CoachFlag.override(in: []) == nil)
    }

    @Test("The server's answer is cached; a network failure keeps it; a 404 turns it off")
    func refreshAndCache() async {
        let preferences = InMemoryPreferenceStore()
        let flag = CoachFlag(preferences: preferences, arguments: [])
        #expect(flag.cached == nil)
        await flag.refresh(using: { CoachConfig(enabled: true) })
        #expect(flag.cached?.enabled == true)
        #expect(flag.isOn == CoachFlag.platformRenders)

        // A relaunch reads the cache.
        let relaunched = CoachFlag(preferences: preferences, arguments: [])
        #expect(relaunched.cached?.enabled == true)

        // Offline: the last answer holds.
        await relaunched.refresh(using: { throw APIError.offline }, isNotServed: CoachFlag.isNotServed)
        #expect(relaunched.cached?.enabled == true)

        // A server without the route: off.
        await relaunched.refresh(using: { throw APIError.unknown(underlying: "HTTP 404") },
                                 isNotServed: CoachFlag.isNotServed)
        #expect(relaunched.cached?.enabled == false)
        #expect(!relaunched.isOn)
    }

    @Test("Only iOS draws the card in this pass; the Mac keeps today's chat")
    func platform() {
        #if os(iOS)
        #expect(CoachFlag.platformRenders)
        #else
        #expect(!CoachFlag.platformRenders)
        #endif
    }
}
