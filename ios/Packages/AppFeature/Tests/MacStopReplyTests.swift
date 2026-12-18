#if os(macOS)
import Testing
import SwiftUI
@testable import AppFeature
@testable import ChatFeature
import NetworkingKit

/// Stopping Merc from the keyboard on a Mac (Chat ▸ Stop Reply, ⌘.; Esc in
/// the composer), and the Chat menu's modes going grey mid-reply as the
/// toolbar picker does.
@Suite("Mac stop reply")
@MainActor
struct MacStopReplyTests {

    @Test("Stop Reply is ⌘.")
    func stopKeyIsCommandPeriod() {
        let key = MacCommands.stopKey
        let character: Character = key.key.character
        #expect(character == ".")
        let modifiers: EventModifiers = key.modifiers
        #expect(modifiers == .command)
    }

    @Test("The mode items are off while the chat can't switch (mid-reply or mid-switch)")
    func modesOffWhenTheChatCannotSwitch() {
        let enabled = MacCommands.modesEnabled(blocked: false, chatMode: .socratic, canSwitch: false)
        #expect(enabled == false)
    }

    @Test("The mode items are on in an idle free chat")
    func modesOnWhenTheChatCanSwitch() {
        let enabled = MacCommands.modesEnabled(blocked: false, chatMode: .socratic, canSwitch: true)
        #expect(enabled == true)
    }

    @Test("A lesson's target has no mode, so the mode items stay off")
    func modesOffInALesson() {
        let enabled = MacCommands.modesEnabled(blocked: false, chatMode: nil, canSwitch: true)
        #expect(enabled == false)
    }

    @Test("A target that says nothing about stopping can't stop, and can switch modes")
    func defaultTargetCannotStop() {
        let target = ChatCommandTarget(
            currentMode: nil,
            canRetry: false,
            retry: {},
            canExplainMore: false,
            explainMore: {},
            canAttach: false,
            attachImage: {}
        )
        let canStop: Bool = target.canStop
        let canSwitchMode: Bool = target.canSwitchMode
        #expect(canStop == false)
        #expect(canSwitchMode == true)
    }
}
#endif
