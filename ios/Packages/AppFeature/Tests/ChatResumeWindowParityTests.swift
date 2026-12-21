import Foundation
import Testing
@testable import AppFeature
import ChatFeature

/// Home's "Pick up your last chat" and the chat it opens must agree on what
/// counts as recent: past Home's window the button says "Chat with Merc",
/// so the chat has to open fresh too, not the old thread.
@Suite("Chat resume window parity")
@MainActor
struct ChatResumeWindowParityTests {

    @Test("Home's last-chat window matches the chat's resume window")
    func windowsMatch() {
        #expect(HomeState.LastChat.window == ChatViewModel.resumeWindow)
    }
}
