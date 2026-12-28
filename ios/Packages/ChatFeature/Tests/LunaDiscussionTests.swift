import DesignSystem
import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Luna has the Discussion chat, and Mars the Debate (docs/merc-motion/CAST.md): the design's own
// checks (LunaKit, LunaDiscussionTests) said in this app's terms, and the
// joins they ask for. Every message here is invented.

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
private struct Talk {
    let client = CoachStreamClient()
    let modes = FakeModeClient()
    let store = InMemoryChatStore()
    let model: ChatViewModel

    init(_ mode: ChatMode = .discussion) async {
        model = ChatViewModel(chatClient: client, modeClient: modes, sessionIdProvider: { "session-luna" }, store: store)
        await go(to: mode)
    }

    func go(to mode: ChatMode) async {
        modes.outcome = .success(APIClient.ModeChange(mode: mode.rawValue, unlocked: false))
        await model.startNewConversation(in: mode)
        #expect(model.currentMode == mode)
    }

    func ask(_ text: String, _ index: Int = 0) async {
        model.draft = text
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
    }

    func answer(_ text: String, _ index: Int = 0, safety: SafetyNotice.Kind? = nil) async {
        await client.emit(.complete(ChatResponse(reply: text, mode: model.currentMode.rawValue, streak: 1,
                                                 lessonComplete: nil, safety: safety)), on: index)
        await client.finish(index)
        await until({ model.phase == .idle }, "idle")
    }

    var stored: [StoredMessage] { store.loadMessages(conversationId: model.conversationId!) }
    var host: CastMember { ChatCast.host(of: model.castTask, in: model.messages, isQuiet: MercChatSnapshot.isQuiet(model.messages)) }
    var performer: CastMember {
        ChatCast.performer(in: model.messages, task: model.castTask, isQuiet: MercChatSnapshot.isQuiet(model.messages))
    }
}

@Suite("Luna in a Discussion")
@MainActor
struct LunaDiscussionTests {

    @Test("From the empty page to a stored reply it is Luna, and the server is told so")
    func wholeTurn() async {
        let talk = await Talk()
        #expect(talk.performer == .luna && talk.host == .luna)
        await talk.ask("Is a hot dog a sandwich?")
        #expect(talk.model.messages.last?.speaker == .luna, "while she thinks")
        #expect(talk.client.options[0].showsLuna)
        #expect(ReplyWait.line(ReplyWait.thinking.text, about: .luna) == "Luna is thinking…")
        await talk.client.emit(.delta(text: "What makes"), on: 0)
        #expect(talk.performer == .luna)
        await talk.answer("What makes a sandwich a sandwich?")
        #expect(talk.model.messages.last?.speaker == .luna && talk.host == .luna)
        #expect(MessageMeta.decode(talk.stored.last?.meta)?.helper == "luna")
    }

    @Test("Each other mode's words name who it shows, the server hears that name alone, and a lesson is the lesson's")
    func otherOwners() async {
        for (mode, who) in [(ChatMode.socratic, CastMember.merc), (.debate, .mars)] {
            let talk = await Talk(mode)
            #expect(talk.host == who, "the empty page")
            await talk.ask("Homework should go.")
            #expect(talk.performer == who && talk.model.messages.last?.speaker == who && talk.host == who)
            #expect(!talk.client.options[0].showsLuna && talk.client.options[0].showsMars == (who == .mars))
            await talk.answer("Then who checks what you learned?")
            #expect(talk.host == who)
        }
        for mode in [ChatMode.discussion, .debate] {
            let lesson = await Talk(mode)
            lesson.model.onLessonComplete = {}
            #expect(lesson.model.castTask == .general && lesson.performer == .merc && lesson.host == .merc)
            await lesson.ask("I think it is fair.")
            #expect(lesson.model.messages.last?.helper == nil)
            #expect(!lesson.client.options[0].showsLuna && !lesson.client.options[0].showsMars)
        }
    }

    @Test("Leaving the Discussion gives the page back, and coming back finds hers")
    func switchingOut() async {
        let talk = await Talk()
        await talk.ask("Is a hot dog a sandwich?")
        await talk.answer("What makes a sandwich a sandwich?")
        let hers = talk.model.conversationId!
        await talk.go(to: .socratic)
        #expect(talk.performer == .merc && talk.host == .merc)
        await talk.ask("What is a token?", 1)
        #expect(talk.model.messages.last?.speaker == .merc && !talk.client.options[1].showsLuna)
        await talk.answer("What do you think it is?", 1)
        talk.modes.outcome = .success(APIClient.ModeChange(mode: "discussion", unlocked: false))
        #expect(await talk.model.openConversation(id: hers))
        #expect(talk.model.messages.map(\.helper) == [nil, .luna] && talk.performer == .luna)
    }

    @Test("The page wears its mode's colours: on a switch, in a new chat, back from History, on a relaunch")
    func pageColours() async {
        let talk = await Talk()
        #expect(talk.model.theme == .luna)
        await talk.ask("Is a hot dog a sandwich?")
        await talk.answer("What makes a sandwich a sandwich?")
        #expect(talk.model.theme == .luna)
        // The app started again on the same store.
        let again = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-luna" }, store: talk.store)
        #expect(again.currentMode == .discussion && again.theme == .luna)
        let hers = talk.model.conversationId!
        await talk.go(to: .debate)
        #expect(talk.model.theme == .mars)
        talk.model.startNewConversation()
        #expect(talk.model.theme == .mars, "a new chat stays in its mode")
        await talk.go(to: .socratic)
        #expect(talk.model.theme == .merc)
        talk.modes.outcome = .success(APIClient.ModeChange(mode: "discussion", unlocked: false))
        #expect(await talk.model.openConversation(id: hers))
        #expect(talk.model.theme == .luna)
        // "Delete my data" starts over in the ordinary chat.
        talk.model.startOverForNewSession()
        #expect(talk.model.theme == .merc)
        // A lesson is Merc's, whatever mode the chat was in.
        let lesson = await Talk()
        lesson.model.onLessonComplete = {}
        #expect(lesson.model.theme == .merc)
    }

    @Test("Words that come late for a chat the student left never show on the next page")
    func staleEvents() async {
        let talk = await Talk()
        await talk.ask("Is a hot dog a sandwich?")
        await talk.go(to: .socratic)
        await talk.client.emit(.delta(text: "What makes"), on: 0)
        await talk.client.finish(0)
        #expect(talk.model.messages.isEmpty)
        #expect(talk.performer == .merc && talk.host == .merc)
    }

    @Test("A reply that failed, and Retry: Luna both times, one reply on the page")
    func retry() async {
        let talk = await Talk()
        await talk.ask("Is a hot dog a sandwich?")
        await talk.client.fail(0, APIError.offline)
        await until({ if case .failed = talk.model.phase { true } else { false } }, "the failure")
        #expect(talk.host == .luna)
        talk.model.retry()
        await until({ talk.client.callCount == 2 }, "the retry")
        #expect(talk.client.options[1].showsLuna)
        #expect(talk.model.messages.filter { $0.role == .assistant }.map(\.speaker) == [.luna])
        await talk.answer("What makes a sandwich a sandwich?", 1)
        #expect(talk.model.messages.last?.speaker == .luna)
    }

    @Test("Stop, and Explain more, are hers too")
    func stopAndExplainMore() async {
        let talk = await Talk()
        await talk.ask("Is a hot dog a sandwich?")
        await talk.client.emit(.delta(text: "What makes"), on: 0)
        await until({ talk.model.messages.last?.content.isEmpty == false }, "text")
        talk.model.cancel()
        #expect(talk.model.messages.last?.speaker == .luna)
        let next = await Talk()
        await next.ask("Is a hot dog a sandwich?")
        await next.answer("What makes a sandwich a sandwich?")
        next.model.explainMore()
        await until({ next.client.callCount == 2 }, "Explain more")
        #expect(next.model.messages.last?.speaker == .luna && next.client.options[1].showsLuna)
    }

    @Test("A chat from before Luna or Mars is Merc's until its next reply; the old reply stays his",
          arguments: [(ChatMode.discussion, CastMember.luna), (.debate, .mars)])
    func oldThread(_ mode: ChatMode, _ owner: CastMember) async throws {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: mode)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Is a hot dog a sandwich?", createdAt: Date()), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "What makes one?", createdAt: Date()), to: id)
        let client = CoachStreamClient(), modes = FakeModeClient()
        modes.outcome = .success(APIClient.ModeChange(mode: mode.rawValue, unlocked: false))
        let model = ChatViewModel(chatClient: client, modeClient: modes, sessionIdProvider: { "session-luna" }, store: store)
        #expect(model.currentMode == mode)
        #expect(ChatCast.performer(in: model.messages, task: model.castTask, isQuiet: false) == .merc)
        #expect(model.host == .merc)
        model.draft = "The bread."
        model.send()
        await until({ client.callCount == 1 }, "the next question")
        #expect(model.messages.filter { $0.role == .assistant }.map(\.speaker) == [.merc, owner])
        #expect(model.host == owner)
    }

    @Test("A question left without its reply says whose reply it was")
    func interrupted() async {
        // The last: a chat Merc began, before Luna. The page still says "Merc
        // is an AI", so the lost reply is his too.
        for (mode, old, name) in [(ChatMode.discussion, false, "Luna"), (.debate, false, "Mars"), (.socratic, false, "Merc"),
                                  (.discussion, true, "Merc"), (.debate, true, "Merc")] {
            let store = InMemoryChatStore()
            let id = store.createConversation(mode: mode)
            if old {
                store.append(StoredMessage(id: UUID(), role: "user", content: "Is a hot dog a sandwich?", createdAt: Date()), to: id)
                store.append(StoredMessage(id: UUID(), role: "assistant", content: "What makes one?", createdAt: Date()), to: id)
            }
            store.append(StoredMessage(id: UUID(), role: "user", content: "Is it?", createdAt: Date()), to: id)
            let model = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                      sessionIdProvider: { "session-luna" }, store: store)
            #expect(model.phase == .failed(reason: "\(name)'s reply was interrupted.", isRetryable: true))
            #expect(model.host.name == name)
        }
    }

    /// What an older build does with "luna", said with a name this one has
    /// never heard.
    @Test("A speaker this build doesn't know still loads, as Merc")
    func unknownSpeaker() {
        let store = InMemoryChatStore()
        let id = store.createConversation(mode: .discussion)
        store.append(StoredMessage(id: UUID(), role: "user", content: "Is it?", createdAt: Date()), to: id)
        store.append(StoredMessage(id: UUID(), role: "assistant", content: "Why?", createdAt: Date(),
                                   meta: Data(#"{"v":1,"helper":"somebody_new"}"#.utf8)), to: id)
        let model = ChatViewModel(chatClient: CoachStreamClient(), modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-luna" }, store: store)
        #expect(model.messages.map(\.content) == ["Is it?", "Why?"])
        #expect(model.messages.last?.speaker == .merc)
    }

    @Test("Help lines are Merc's: the reply, the page, and every reply after it", arguments: [ChatMode.discussion, .debate])
    func crisis(_ mode: ChatMode) async {
        let talk = await Talk(mode)
        await talk.ask("an invented hard message")
        await talk.answer("I'm glad you told me. You can call or text 988, or text HOME to 741741.", safety: .crisis)
        #expect(talk.model.messages.last?.needsSupport == true)
        #expect(talk.model.messages.last?.speaker == .merc && talk.performer == .merc && talk.host == .merc)
        await talk.ask("ok", 1)
        #expect(talk.model.messages.last?.speaker == .merc && talk.host == .merc)
        #expect(!talk.client.options[1].showsLuna && !talk.client.options[1].showsMars)
    }

    /// The specialists are asked for, never guessed from the words.
    @Test("A hint that was asked for is Sol's in a Discussion too, and then it is Luna's again")
    func hint() {
        #expect(CastMember.performing(.discussion, showsHint: true) == .sol)
        #expect(CastMember.performing(.discussion) == .luna)
        #expect(CastMember.performing(.evidence) == .mina && CastMember.performing(.debate) == .mars)
    }

    @Test("Every line that says a name says theirs")
    func words() {
        #expect(AILabel.copy(.luna) == "Luna is an AI" && AILabel.copy(.mars) == "Mars is an AI")
        #expect(AILabel.copy(.merc) == "Merc is an AI")
        #expect(ChatInputBar.askPlaceholder(.luna) == "Ask Luna…" && ChatInputBar.askPlaceholder(.mars) == "Ask Mars…")
        #expect(ChatInputBar.askPlaceholder(.merc) == "Ask Mercurius…")
        #expect(MessageListView.explainMoreHint(.mars).hasPrefix("Asks Mars to "))
        #expect(MessageListView.explainMoreHint(.merc).hasPrefix("Asks Mercurius to "))
        #expect(MercLimits.title(.luna) == "What Luna can't do" && MercLimits.title(.mars) == "What Mars can't do")
        #expect(MercLimits.title == "What Merc can't do")
        #expect(ModeDescription.description(for: .debate).purpose.hasPrefix("Mars "))
        #expect(AskScrollPolicy.News.replied.label(by: .luna) == "Luna replied")
        #expect(ModeDescription.description(for: .discussion).purpose.hasPrefix("Luna "))
        let done = ChatMessage(role: .assistant, content: "What makes one?")
        #expect(ChatAnnouncement.afterPhaseChange(from: .streaming, to: .idle, latest: done, speaker: .luna) == "Luna replied.")
        for wait in [ReplyWait.thinking, .stillThinking, .takingLonger, .writing] {
            #expect(!ReplyWait.line(wait.text, about: .luna).contains("Merc"))
            #expect(!ReplyWait.line(wait.accessibilityLabel, about: .luna).contains("Merc"))
        }
        #if os(macOS)
        #expect(NightModeCopy.chatPlaceholder(messages: [], mode: .discussion, host: .luna) == "Ask Luna…")
        #expect(NightModeCopy.chatPlaceholder(messages: [], mode: .socratic) == "Ask Merc…")
        #expect(NightModeCopy.purpose(.discussion).hasPrefix("Luna ") && NightModeCopy.purpose(.debate).hasPrefix("Mars "))
        #expect(NightReplyCopy.speakerAccessibility(.luna) == "Luna, AI guide.")
        #expect(NightReplyCopy.sourceCaption(domain: nil, by: .luna) == "Cited by Luna")
        #endif
    }

    @Test("On the Mac Luna and Mars have their replies, and everyone else is still shown as Merc")
    func mac() {
        var reply = ChatMessage(role: .assistant, content: "Why?")
        for (helper, shown) in [(CastMember?.none, CastMember.merc), (.mars, .mars), (.mina, .merc), (.luna, .luna)] {
            reply.helper = helper
            #expect(reply.nightSpeaker == shown)
        }
        reply.needsSupport = true
        #expect(reply.nightSpeaker == .merc)
    }

    @Test("On the Mac a name heads the first reply, and every reply that isn't the last speaker's")
    func headings() {
        func reply(_ helper: CastMember?, support: Bool = false) -> ChatMessage {
            var message = ChatMessage(role: .assistant, content: "Why?")
            message.helper = helper
            message.needsSupport = support
            return message
        }
        let asks = ChatMessage(role: .user, content: "Is it?")
        // Merc's from before her, hers twice, then help lines and a reply after them.
        let thread = [asks, reply(nil), asks, reply(.luna), asks, reply(.luna), asks, reply(.luna, support: true), asks, reply(nil)]
        let headed = MessageListView.nightLabelled(in: thread)
        #expect(thread.indices.filter { headed.contains(thread[$0].id) } == [1, 3, 7])
        #expect(MessageListView.nightLabelled(in: [asks]).isEmpty)
    }
}
