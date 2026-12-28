#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AppFeature
import NetworkingKit
import PersistenceKit

/// The Settings window behind the under-13 stop opens with the parent's note
/// already laid out, not added after.
@Suite("Mac Settings behind the under-13 stop")
@MainActor
struct MacStoppedSettingsTests {

    private func height(holdingID: Bool) async throws -> CGFloat {
        let session = InMemoryKeychain(), age = InMemoryKeychain()
        if holdingID { try session.set("existing-session-id-0001", for: "session_id") }
        try age.set(AgeBand.under13.storedValue, for: AgeBandStore.key)
        let env = AppEnvironment(
            environment: .local, chatStore: InMemoryChatStore(), studyStore: nil,
            seams: .init(sessionKeychain: session, ageKeychain: age, gateDefaults: freshDefaults("mac.stopped")))
        await env.gate.start()
        let host = NSHostingController(rootView: MacSettingsView().environmentObject(env))
        host.sizingOptions = [.preferredContentSize]
        host.view.layoutSubtreeIfNeeded()
        return host.preferredContentSize.height
    }

    @Test("The window has room for the parent's note from its first layout, only when there is an ID")
    func roomForTheNote() async throws {
        #expect(try await height(holdingID: false) == 240)
        #expect(try await height(holdingID: true) > 350)
    }
}
#endif
