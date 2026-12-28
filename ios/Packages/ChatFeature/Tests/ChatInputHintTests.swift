import Testing
@testable import ChatFeature

@Suite("ChatInputHint retirement")
struct ChatInputHintTests {

    @Test("The first message in an empty chat retires the hint")
    func firstMessageRetires() {
        #expect(ChatInputHint.retires(wasEmpty: true, isEmpty: false))
    }

    @Test("A chat that already had messages doesn't retire it again")
    func staysNonEmpty() {
        #expect(!ChatInputHint.retires(wasEmpty: false, isEmpty: false))
    }

    @Test("A chat that stays empty doesn't retire it")
    func staysEmpty() {
        #expect(!ChatInputHint.retires(wasEmpty: true, isEmpty: true))
    }

    @Test("Clearing a chat (New Chat) doesn't retire it")
    func clearingDoesNotRetire() {
        #expect(!ChatInputHint.retires(wasEmpty: false, isEmpty: true))
    }
}
