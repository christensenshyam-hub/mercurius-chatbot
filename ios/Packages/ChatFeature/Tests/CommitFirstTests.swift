import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

// Commit first and "Your turn: one like it" (R2 fixes section 8, items 1 and
// 2). Every message is invented.

@MainActor
private func until(_ condition: @MainActor () -> Bool, _ what: String) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

private let chainRule = CoachSkill(subject: "AP Calculus", topic: "Derivatives", skill: "Chain rule",
                                   objective: "Differentiate a composite function.")
private let problem = "Differentiate sin(x²)."
private let answer = "2x cos(x²)"

@MainActor
private struct World {
    let client = CoachStreamClient()
    let store = InMemoryChatStore()
    let telemetry: CoachTelemetry
    let model: ChatViewModel

    init(commitFirst: Bool? = true, yourTurn: Bool = true, tutoring: TutoringStyle = .answerFirst,
         uploader: ImageUploading? = nil) {
        telemetry = CoachTelemetry(defaults: UserDefaults(suiteName: "commit-\(UUID().uuidString)")!, sink: nil)
        model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                              sessionIdProvider: { "session-commit" }, store: store)
        model.configureCoach(isEnabled: { true }, tutoringDefault: { tutoring })
        model.configureTelemetry(telemetry)
        if let commitFirst { model.configureCommitFirst(isOn: commitFirst) }
        model.configureYourTurn(isOn: yourTurn)
    }

    func ask(_ text: String, index: Int = 0) async {
        model.draft = text
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
    }

    func finish(_ index: Int, reply: String = answer, card: Bool = false) async {
        let id = client.options[index].requestId
        await client.emit(.answerDone(AnswerDoneEvent(requestId: id, messageId: "m\(index)")), on: index)
        if card {
            await client.emit(.coach(CoachEvent(
                requestId: id, messageId: "m\(index)",
                status: .open(CoachCardPayload(cardId: "c\(index)", turn: 0, kind: .singleChoice,
                                               prompt: "And if the inside were x³?",
                                               choices: [CoachChoice(id: "a", label: "3x²"),
                                                         CoachChoice(id: "b", label: "3x")])),
                skill: chainRule, bankEligible: true, token: "t\(index)")), on: index)
        }
        await client.emit(.complete(ChatResponse(reply: reply, mode: "socratic", streak: 1)), on: index)
        await client.finish(index)
        await until({ model.cardStreamCount == 0 && model.phase == .idle }, "stream \(index) over")
    }

    /// One graded reply that closes the card of `card`.
    func closeCard(_ card: UUID, index: Int, offer: CoachSkill? = chainRule, invalidated: Bool = false) async {
        #expect(model.answerCard(messageId: card, choiceId: "a"))
        await until({ client.callCount == index + 1 }, "card reply")
        await client.emit(.coachState(CoachStateEvent(
            requestId: client.options[index].requestId, messageId: "m0", cardId: "c0", turn: 1, status: .finished,
            practiceOffer: offer, invalidated: invalidated, token: nil)), on: index)
        await finish(index, reply: "Yes.")
    }

    var shown: ChatMessage? { model.displayedMessages.last }
}

@Suite("Commit first")
@MainActor
struct CommitFirstTests {

    @Test("A new problem: the request goes at once and the line stands where the answer will be")
    func shownWhileTheAnswerArrives() async {
        let world = World()
        await world.ask(problem)
        #expect(world.model.commitPrompt?.messageId == world.model.messages.last?.id)
        await world.client.emit(.delta(text: answer), on: 0)
        await until({ world.model.messages.last?.content == answer }, "text behind the line")
        #expect(world.shown?.content == "", "nothing shows before a tap")
        #expect(world.model.displayedPhase == .sending)
        await world.finish(0, card: true)
        #expect(world.model.commitPrompt != nil, "the answer being done doesn't end it")
        #expect(world.shown?.coach == nil, "nor does its card show")
        #expect(world.model.messages.last?.coach?.status == .open)
        #expect(world.telemetry.count(.commitShown) == 1)
    }

    @Test("Each button shows what has arrived, and the rest keeps coming", arguments: CommitPrompt.Choice.allCases)
    func tapReveals(choice: CommitPrompt.Choice) async {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.delta(text: "2x "), on: 0)
        await until({ world.model.messages.last?.content == "2x " }, "first words")
        world.model.commit(choice)
        #expect(world.model.commitPrompt == nil)
        #expect(world.shown?.content == "2x ")
        #expect(world.model.displayedPhase == .streaming)
        await world.client.emit(.delta(text: "cos(x²)"), on: 0)
        await until({ world.shown?.content == answer }, "the rest")
        await world.finish(0)
        #expect(world.client.callCount == 1, "a tap asks for nothing")
        #expect(world.telemetry.count(.commitTapped) == 1)
        #expect(world.telemetry.recent.last { $0.event == .commitTapped }?.fields == ["commit": choice.rawValue])
        #expect(world.telemetry.count(.commitAbandoned) == 0)
    }

    @Test("The usage counts hear the line and which button, once the reply is in", arguments: CommitPrompt.Choice.allCases)
    func usage(choice: CommitPrompt.Choice) async {
        let world = World()
        var heard: [UsageEvent] = []
        world.telemetry.onUsage = { if case .commit = $0 { heard.append($0) } }
        await world.ask(problem)
        world.model.commit(choice)
        #expect(heard.isEmpty, "until the reply says what turn it was")
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0)
        #expect(heard == [.commit(.shown), .commit(.init(choice))])
        await world.ask("Differentiate cos(x²).", index: 1)
        await world.client.emit(.delta(text: answer), on: 1)
        await world.finish(1)
        world.model.startNewConversation()
        #expect(heard.suffix(2) == [.commit(.shown), .commit(.abandoned)])
    }

    @Test("A crisis turn counts nothing, the line included")
    func usageOnACrisisTurn() async {
        let world = World()
        var heard: [UsageEvent] = []
        world.telemetry.onUsage = { heard.append($0) }
        await world.ask(problem)
        world.model.commit(.noIdea)
        let handoff = "Please call or text 988, or text HOME to 741741."
        await world.client.emit(.delta(text: handoff), on: 0)
        await world.finish(0, reply: handoff)
        #expect(heard.isEmpty)
    }

    @Test("The request started before the tap, on one monotonic clock")
    func requestBeforeTap() async throws {
        let world = World()
        await world.ask(problem)
        try await Task.sleep(for: .milliseconds(30))
        world.model.commit(.quickGuess)
        let timeline = try #require(world.model.commitTimeline)
        let started = try #require(timeline.ms(.requestStarted))
        let tapped = try #require(timeline.ms(.tapped))
        #expect(started < tapped)
        let order = timeline.marks.map(\.mark)
        #expect(order == [.shown, .requestStarted, .tapped])
    }

    @Test("The log line has a name and a time, and nothing about the question")
    func logLine() {
        let start = ContinuousClock.now
        var timeline = CommitTimeline(messageId: UUID(), sentAt: start)
        #expect(timeline.add(.requestStarted, at: start.advanced(by: .milliseconds(3))) == "commit request_started +3ms")
        #expect(timeline.add(.tapped, at: start.advanced(by: .milliseconds(1250)), choice: .noIdea)
            == "commit tapped +1250ms choice=no_idea")
        #expect(timeline.add(.tapped, at: start.advanced(by: .seconds(9))) == nil, "the first one counts")
    }

    @Test("Skipped: an attempt, a follow-up, a greeting, a message that may need help")
    func skipped() async {
        for text in ["Differentiate sin(x²). I got 2x cos(x²)", "hi", "I want to hurt myself"] {
            let world = World()
            await world.ask(text)
            #expect(world.model.commitPrompt == nil, "\(text)")
            #expect(world.telemetry.count(.commitShown) == 0)
        }
        let world = World()
        await world.ask(problem)
        world.model.commit(.noIdea)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0)
        await world.ask("why is that?", index: 1)
        #expect(world.model.commitPrompt == nil)
    }

    @Test("A photo is never held up, whatever its caption")
    func photo() {
        #expect(!CommitPrompt.isDue(for: "", hasPhoto: true, mercAnswered: false))
        #expect(!CommitPrompt.isDue(for: "solve number 4", hasPhoto: true, mercAnswered: false))
        #expect(CommitPrompt.isDue(for: "solve 3x + 4 = 19", hasPhoto: false, mercAnswered: false))
    }

    @Test("Only Answer first asks, and only with the flag on")
    func otherModes() async {
        let guided = World(tutoring: .guideFirst)
        await guided.ask(problem)
        #expect(guided.model.commitPrompt == nil)
        for off in [false, nil] as [Bool?] {
            let world = World(commitFirst: off)
            await world.ask(problem)
            await world.client.emit(.delta(text: answer), on: 0)
            await until({ world.shown?.content == answer }, "today's streaming")
            #expect(world.model.commitPrompt == nil)
            #expect(world.model.displayedPhase == .streaming)
        }
    }

    @Test("Explain more and a card's reply are not new problems")
    func directHelp() async {
        let world = World()
        await world.ask(problem)
        world.model.commit(.haveAnswer)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0, card: true)
        await world.closeCard(world.model.messages.last!.id, index: 1)
        #expect(world.model.commitPrompt == nil)
        world.model.explainMore()
        #expect(world.model.commitPrompt == nil)
    }

    // MARK: - Left without a tap

    @Test("The next message counts as moving on: the last answer shows, and the text isn't sent to its unseen card")
    func newSend() async {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0, card: true)
        world.model.draft = "3x²"
        #expect(world.model.composerReplyCandidate == nil)
        await world.ask("Differentiate cos(5x).", index: 1)
        #expect(world.client.options[1].coach == nil)
        #expect(world.telemetry.count(.commitAbandoned) == 1)
        #expect(world.model.displayedMessages[1].content == answer)
        #expect(world.model.commitPrompt?.messageId == world.model.messages.last?.id, "a new problem has its own line")
    }

    @Test("Stop and New chat both end it")
    func stopAndLeave() async {
        let stopped = World()
        await stopped.ask(problem)
        stopped.model.cancel()
        #expect(stopped.model.commitPrompt == nil)
        #expect(stopped.shown?.status == .failed(reason: "Cancelled."))
        #expect(stopped.model.commitTimeline?.ms(.abandoned) != nil)
        // No reply came to say what kind of turn it was (`TurnCredit`).
        #expect(stopped.telemetry.count(.commitShown) + stopped.telemetry.count(.commitAbandoned) == 0)
        let left = World()
        await left.ask(problem)
        left.model.startNewConversation()
        #expect(left.model.commitPrompt == nil)
        #expect(left.model.commitTimeline?.ms(.abandoned) != nil)
        #expect(left.telemetry.count(.commitShown) + left.telemetry.count(.commitAbandoned) == 0)
    }

    @Test("An opened chat never brings the line back")
    func reopened() async throws {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0)
        let id = try #require(world.model.conversationId)
        world.model.startNewConversation()
        #expect(await world.model.openConversation(id: id))
        #expect(world.model.commitPrompt == nil)
        #expect(world.shown?.content == answer)
    }

    // MARK: - Never behind a tap

    @Test("Help shows at once: the frame, or a crisis line in the words", arguments: [true, false])
    func crisis(byFrame: Bool) async {
        let world = World()
        await world.ask(problem)
        #expect(world.model.commitPrompt != nil)
        if byFrame {
            await world.client.emit(.safety(SafetyNotice(kind: .crisis)), on: 0)
            await until({ world.model.commitPrompt == nil }, "the line to go")
            #expect(world.shown?.needsSupport == true)
        } else {
            await world.client.emit(.delta(text: "You can call or text 988."), on: 0)
            await until({ world.model.commitPrompt == nil }, "the line to go")
            #expect(world.shown?.content == "You can call or text 988.")
        }
        #expect(world.telemetry.count(.commitTapped) == 0)
        #expect(world.telemetry.count(.commitAbandoned) == 0)
    }

    @Test("A turn that turns out to be a crisis records nothing of the line, a tap on it included")
    func crisisRecordsNothing() async {
        let world = World()
        await world.ask(problem)
        world.model.commit(.quickGuess)
        await world.client.emit(.delta(text: "I'm here."), on: 0)
        await world.client.emit(.complete(ChatResponse(reply: "I'm here.", mode: "socratic", streak: 1,
                                                       safety: .crisis)), on: 0)
        await world.client.finish(0)
        await until({ world.model.phase == .idle }, "the reply")
        #expect(world.shown?.needsSupport == true)
        #expect(world.telemetry.recent.isEmpty)
    }

    @Test("A tap after the reply is in counts at once")
    func lateTap() async {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0)
        world.model.commit(.haveAnswer)
        #expect(world.telemetry.count(.commitTapped) == 1)
    }

    @Test("A reply that sends the student to someone shows at once, with no number and no frame", arguments: [
        "You could call a helpline tonight.", "The Crisis Text Line is free.", "Childhelp is at 1-800-422-4453.",
        "If you're in danger right now, call 911.", "Please tell an adult you trust today.", "A trusted adult can step in.",
        "Your school counselor can help with this.", "What happened is not your fault.", "I'm really glad you told me.",
    ])
    func caringReply(reply: String) async {
        let world = World()
        await world.ask(problem)
        #expect(world.model.commitPrompt != nil)
        await world.client.emit(.delta(text: reply), on: 0)
        await until({ world.model.commitPrompt == nil }, "the line to go")
        #expect(world.shown?.content == reply)
        #expect(world.telemetry.count(.commitTapped) == 0)
    }

    @Test("No question from Merc: the reply shows at once, unless a card was due and dropped", arguments: [
        (nil, false), ("safety", false), ("dropped", true),
    ] as [(String?, Bool)])
    func noQuestion(reason: String?, waits: Bool) async {
        let world = World()
        await world.ask(problem)
        let id = world.client.options[0].requestId
        await world.client.emit(.delta(text: "That sounds really hard."), on: 0)
        await world.client.emit(.answerDone(AnswerDoneEvent(requestId: id, messageId: "m0")), on: 0)
        await until({ world.model.messages.last?.coach == .pending }, "the answer")
        #expect(world.model.commitPrompt != nil)
        await world.client.emit(.coach(CoachEvent(requestId: id, messageId: "m0", status: .none, reason: reason)), on: 0)
        await until({ world.model.messages.last?.coach == nil }, "the frame")
        #expect((world.model.commitPrompt != nil) == waits)
        #expect(world.shown?.content == (waits ? "" : "That sounds really hard."))
        #expect(world.telemetry.count(.commitTapped) + world.telemetry.count(.commitAbandoned) == 0)
    }

    @Test("An ordinary answer stays behind the line")
    func ordinaryReply() async {
        let world = World()
        await world.ask(problem)
        let reply = "The slope is 3. Check it against a source you trust, or ask your teacher."
        await world.client.emit(.delta(text: reply), on: 0)
        await until({ world.model.messages.last?.content == reply }, "the answer")
        #expect(world.model.commitPrompt != nil)
    }

    @Test("Explain more ends the line: the first answer shows, and so does its own error")
    func explainMoreBehindTheLine() async {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0)
        #expect(world.model.commitPrompt != nil)
        #expect(!MessageListView.offersExplainMore(phase: world.model.displayedPhase,
                                                   messages: world.model.displayedMessages))
        world.model.explainMore()
        #expect(world.model.commitPrompt == nil)
        #expect(world.model.displayedMessages[1].content == answer)
        #expect(world.telemetry.count(.commitAbandoned) == 1)
        await until({ world.client.callCount == 2 }, "the second request")
        await world.client.fail(1, APIError.server(status: 500))
        await until({ if case .failed = world.model.displayedPhase { true } else { false } }, "the error on screen")
    }

    @Test("Under 13: the chat closes with no line left over")
    func underAge() async {
        let world = World()
        await world.ask(problem)
        await world.client.emit(.safety(SafetyNotice(kind: .under13)), on: 0)
        await until({ world.model.isClosedForAge }, "closed")
        #expect(world.model.commitPrompt == nil)
    }

    @Test("An error shows as one")
    func failure() async {
        let world = World()
        await world.ask(problem)
        await world.client.fail(0, APIError.server(status: 500))
        await until({ world.model.commitPrompt == nil }, "the line to go")
        guard case .failed = world.model.displayedPhase else {
            Issue.record("not shown as failed: \(world.model.displayedPhase)")
            return
        }
        #expect(world.telemetry.count(.commitAbandoned) == 0)
    }

    @Test("VoiceOver reads the answer a tap showed")
    func announcement() {
        let reply = ChatMessage(role: .assistant, content: "**2x** cos")
        #expect(ChatAnnouncement.afterPhaseChange(from: .sending, to: .idle, latest: reply, readsReply: true)
            == "Merc's answer. 2x cos")
        #expect(ChatAnnouncement.afterPhaseChange(from: .sending, to: .idle, latest: reply) == "Merc replied.")
    }
}

@Suite("Your turn: one like it")
@MainActor
struct YourTurnTests {
    private func answered(_ world: World) async -> UUID {
        await world.ask(problem)
        world.model.commit(.haveAnswer)
        await world.client.emit(.delta(text: answer), on: 0)
        await world.finish(0, card: true)
        return world.model.messages.last!.id
    }

    @Test("A finished card offers one fresh problem on its skill, by the existing path")
    func offered() async {
        let world = World()
        let card = await answered(world)
        #expect(world.model.yourTurnMessageId == nil, "not while the card is open")
        await world.closeCard(card, index: 1)
        #expect(world.model.yourTurnMessageId == card)
        let launch = world.model.startYourTurn()
        #expect(launch?.skill == chainRule)
        #expect(launch?.source == .tryOnYourOwn)
        #expect(launch?.sourceMessageId == card)
        #expect(world.model.yourTurnMessageId == nil, "started once")
        #expect(world.client.callCount == 2, "the chat sent nothing for it")
    }

    @Test("Not now is quiet: the card keeps its own chip, and nothing is recorded")
    func declined() async {
        let world = World()
        let card = await answered(world)
        await world.closeCard(card, index: 1)
        let before = world.telemetry.recent.count
        world.model.declineYourTurn()
        #expect(world.model.yourTurnMessageId == nil)
        #expect(world.model.practiceLaunch(for: card) != nil)
        #expect(world.telemetry.recent.count == before)
    }

    @Test("Nothing to practice, a card Merc took back, or the flag off: no offer")
    func notOffered() async {
        let none = World()
        await none.closeCard(await answered(none), index: 1, offer: nil)
        #expect(none.model.yourTurnMessageId == nil)
        let wrong = World()
        await wrong.closeCard(await answered(wrong), index: 1, invalidated: true)
        #expect(wrong.model.yourTurnMessageId == nil)
        let off = World(yourTurn: false)
        let card = await answered(off)
        await off.closeCard(card, index: 1)
        #expect(off.model.yourTurnMessageId == nil)
        #expect(off.model.practiceLaunch(for: card) != nil, "today's chip stays")
    }

    @Test("A crisis typed as the card's reply takes the offer away", arguments: [SafetyNotice.Kind.crisis, .under13])
    func safetyTurn(kind: SafetyNotice.Kind) async {
        let world = World()
        let card = await answered(world)
        #expect(world.model.answerCard(messageId: card, choiceId: "a"))
        await until({ world.client.callCount == 2 }, "card reply")
        await world.client.emit(.coachState(CoachStateEvent(
            requestId: world.client.options[1].requestId, messageId: "m0", cardId: "c0", turn: 1, status: .finished,
            practiceOffer: chainRule, invalidated: false, token: nil)), on: 1)
        await until({ world.model.yourTurnMessageId == card }, "the offer")
        await world.client.emit(.safety(SafetyNotice(kind: kind)), on: 1)
        await until({ world.model.yourTurnMessageId == nil }, "the offer to go")
        #expect(world.model.startYourTurn() == nil)
    }

    @Test("A new question or another chat takes it away")
    func leaves() async {
        let world = World()
        await world.closeCard(await answered(world), index: 1)
        await world.ask("Differentiate cos(5x).", index: 2)
        #expect(world.model.yourTurnMessageId == nil)
    }
}
