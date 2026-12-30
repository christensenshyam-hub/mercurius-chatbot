import DesignSystem
import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Whose colours a chat wears in each look. Every message here is invented.

@MainActor
private func until(_ condition: @MainActor () -> Bool, _ what: String = "condition") async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@MainActor
private struct Chat {
    let client = CoachStreamClient()
    let model: ChatViewModel

    init(_ mode: ChatMode, store: InMemoryChatStore? = nil) async {
        let modes = FakeModeClient()
        modes.outcome = .success(APIClient.ModeChange(mode: mode.rawValue, unlocked: false))
        model = ChatViewModel(chatClient: client, modeClient: modes, sessionIdProvider: { "session-theme" },
                              store: store ?? InMemoryChatStore())
        await model.startNewConversation(in: mode)
        #expect(model.currentMode == mode)
    }

    func turn(_ text: String, reply: String, _ index: Int = 0, safety: SafetyNotice.Kind? = nil) async {
        model.draft = text
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
        await client.emit(.complete(ChatResponse(reply: reply, mode: model.currentMode.rawValue, streak: 1,
                                                 lessonComplete: nil, safety: safety)), on: index)
        await client.finish(index)
        await until({ model.phase == .idle }, "idle")
    }
}

/// The chats that aren't Merc's.
private let hosted = [(ChatMode.debate, BrandTheme.mars), (.discussion, .luna)]

@Suite("The chat's colours in each look")
@MainActor
struct ChatThemeTests {
    @Test("An ordinary chat wears its mode's colours in both looks", arguments: hosted + [(.socratic, .merc)])
    func ordinary(_ mode: ChatMode, _ own: BrandTheme) async {
        let chat = await Chat(mode)
        #expect(chat.model.theme(look: .white) == own && chat.model.theme(look: .night) == own, "empty")
        await chat.turn("Homework should go.", reply: "Then who checks what you learned?")
        #expect(chat.model.theme(look: .white) == own && chat.model.theme(look: .night) == own)
    }

    @Test("With help lines on the page white is Merc's, at once and in the turns after; night keeps the mode's",
          arguments: hosted)
    func crisis(_ mode: ChatMode, _ own: BrandTheme) async {
        let chat = await Chat(mode)
        chat.model.draft = "an invented hard message"
        chat.model.send()
        await until({ chat.client.callCount == 1 }, "the request")
        #expect(chat.model.theme(look: .white) == own)
        // The notice comes ahead of the words, and the card with it.
        await chat.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
        await until({ chat.model.messages.contains(where: \.needsSupport) }, "the help card")
        #expect(chat.model.theme(look: .white) == .merc && chat.model.theme(look: .night) == own)
        await chat.client.emit(.complete(ChatResponse(reply: "You can call or text 988.", mode: mode.rawValue, streak: 1,
                                                      lessonComplete: nil, safety: .crisis)), on: 0)
        await chat.client.finish(0)
        await until({ chat.model.phase == .idle }, "idle")
        await chat.turn("ok", reply: "I'm here.", 1)
        #expect(chat.model.theme(look: .white) == .merc && chat.model.theme(look: .night) == own)
        #expect(chat.model.theme == own, "what the Mac reads")
        // A new chat in the same mode is its host's again.
        await chat.model.startNewConversation(in: mode)
        #expect(chat.model.theme(look: .white) == own)
    }

    @Test("Opened again from the device, a chat with help lines is Merc's on white", arguments: hosted)
    func reopened(_ mode: ChatMode, _ own: BrandTheme) async {
        let store = InMemoryChatStore()
        let chat = await Chat(mode, store: store)
        await chat.turn("an invented hard message", reply: "You can call or text 988.", safety: .crisis)
        let again = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-theme" }, store: store)
        #expect(again.currentMode == mode)
        #expect(again.theme(look: .white) == .merc && again.theme(look: .night) == own)
    }

    @Test("Closed for age, white is Merc's too", arguments: hosted)
    func closedForAge(_ mode: ChatMode, _ own: BrandTheme) async {
        let chat = await Chat(mode)
        await chat.turn("Homework should go.", reply: "Then who checks what you learned?")
        chat.model.draft = "I'm 11"
        chat.model.send()
        await until({ chat.client.callCount == 2 }, "the request")
        await chat.client.emit(.safety(SafetyNotice(kind: .under13)), on: 1)
        await until({ chat.model.isClosedForAge }, "closed")
        #expect(chat.model.theme(look: .white) == .merc && chat.model.theme(look: .night) == own)
    }
}
