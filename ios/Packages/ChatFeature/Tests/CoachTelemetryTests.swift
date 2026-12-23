import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit
@testable import PersistenceKit

/// Spec R2 §10: the local pilot recorder. No network, no ids, no text;
/// retries and replays deduplicated; an ignored card records no failure.
@Suite("CoachTelemetry: local pilot events")
@MainActor
struct CoachTelemetryTests {

    private final class MemorySink: CoachTelemetrySink, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [CoachTelemetryRecord] = []
        var records: [CoachTelemetryRecord] { lock.withLock { stored } }
        func write(_ record: CoachTelemetryRecord) { lock.withLock { stored.append(record) } }
    }

    private static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "coach-pilot-\(UUID().uuidString)")!
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static let day0 = Date(timeIntervalSince1970: 1_797_000_000)   // a fixed instant

    private static func at(day: Int, hour: Int = 0) -> Date {
        utc.date(byAdding: DateComponents(day: day, hour: hour), to: utc.startOfDay(for: day0))!
    }

    // MARK: - The recorder

    @Test("Only allowlisted keys and values survive: subjects, skills, grades, text and ids are dropped")
    func sanitized() {
        let kept = CoachTelemetry.sanitized([
            "mode": "ask", "photo": "no", "day": "7", "card_live": "yes",
            "subject": "chemistry",                                    // not an allowed key
            "skill": "limiting_reactants",                             // not an allowed key
            "grade": "incorrect",                                      // not an allowed key
            "answer": "4 mol H2O",                                     // not an allowed key
            "message": "3F2504E0-4F89-11D3-9A0C-0305E82C3301",          // not an allowed key
            "Mode": "ask",                                             // a capital key: dropped
        ])
        #expect(kept == ["mode": "ask", "photo": "no", "day": "7", "card_live": "yes"])
        // An allowed key never carries a value outside its list.
        #expect(CoachTelemetry.sanitized(["mode": "chemistry"]).isEmpty)
        #expect(CoachTelemetry.sanitized(["outcome": "incorrect"]).isEmpty)
        #expect(CoachTelemetry.sanitized(["source": "limiting_reactants"]).isEmpty)
        #expect(CoachTelemetry.sanitized(["card": "Shown"]).isEmpty)
        // Counts are one or two digits only.
        #expect(CoachTelemetry.sanitized(["day": "99", "turns": "3", "size": "5"]).count == 3)
        #expect(CoachTelemetry.sanitized(["day": "100"]).isEmpty)
        #expect(CoachTelemetry.sanitized(["size": "-1"]).isEmpty)
        #expect(CoachTelemetry.sanitized(["turns": ""]).isEmpty)
        #expect(CoachTelemetry.isAllowed(key: "source", value: "quick_review"))
        #expect(!CoachTelemetry.isAllowed(key: "source", value: "H₂O"))
    }

    @Test("`once` keys deduplicate within the run; the sink and the list get each event once")
    func dedupe() {
        let sink = MemorySink()
        let telemetry = CoachTelemetry(defaults: Self.defaults(), sink: sink)
        #expect(telemetry.record(.cardDisplayed, once: "c1", ["active": "yes"]))
        #expect(!telemetry.record(.cardDisplayed, once: "c1", ["active": "yes"]))
        // The same key on another event is a different event.
        #expect(telemetry.record(.firstCoachReply, once: "c1", ["reply": "choice"]))
        #expect(telemetry.record(.cardDisplayed, once: "c2"))
        #expect(telemetry.count(.cardDisplayed) == 2)
        #expect(sink.records.count == 3)
        // No key: every call counts.
        telemetry.record(.dismissed)
        telemetry.record(.dismissed)
        #expect(telemetry.count(.dismissed) == 2)
    }

    @Test("The in-memory list keeps only the newest events")
    func recentIsCapped() {
        let telemetry = CoachTelemetry(defaults: Self.defaults(), sink: nil)
        for _ in 0..<(CoachTelemetry.recentLimit + 25) { telemetry.record(.newQuestion) }
        #expect(telemetry.recent.count == CoachTelemetry.recentLimit)
    }

    @Test("first_question once per install (across launches); new_question every time")
    func firstQuestionOnce() {
        let defaults = Self.defaults()
        let first = CoachTelemetry(defaults: defaults, sink: nil, calendar: Self.utc, now: { Self.at(day: 0) })
        first.questionAsked(mode: "ask", hasPhoto: true, cardWasLive: false)
        first.questionAsked(mode: "ask", hasPhoto: false, cardWasLive: true)
        #expect(first.count(.firstQuestion) == 1)
        #expect(first.count(.newQuestion) == 2)
        #expect(first.recent.first == CoachTelemetryRecord(event: .firstQuestion, fields: ["mode": "ask", "photo": "yes"]))
        #expect(first.recent.last?.fields["card_live"] == "yes")

        // A relaunch: a new recorder on the same device keeps the day, not an id.
        let second = CoachTelemetry(defaults: defaults, sink: nil, calendar: Self.utc, now: { Self.at(day: 2) })
        second.questionAsked(mode: "guide", hasPhoto: false, cardWasLive: false)
        #expect(second.count(.firstQuestion) == 0)
        #expect(second.count(.newQuestion) == 1)
        // Only calendar days are stored (no identifiers).
        let stored = defaults.dictionaryRepresentation().keys.filter { $0.contains("coach.pilot") }
        #expect(Set(stored) == Set(CoachTelemetry.allKeys))
    }

    @Test("return_session: a later day after the first question, with its day index; one per day")
    func returnSession() {
        let defaults = Self.defaults()
        var now = Self.at(day: 0, hour: 9)
        let telemetry = CoachTelemetry(defaults: defaults, sink: nil, calendar: Self.utc, now: { now })
        // Nothing before a first question.
        telemetry.sessionBegan()
        #expect(telemetry.count(.returnSession) == 0)

        telemetry.questionAsked(mode: "ask", hasPhoto: false, cardWasLive: false)
        now = Self.at(day: 0, hour: 22)
        telemetry.sessionBegan()                       // the same day: not a return
        #expect(telemetry.count(.returnSession) == 0)

        now = Self.at(day: 1, hour: 8)
        telemetry.sessionBegan()
        telemetry.sessionBegan()                       // twice that day: once
        #expect(telemetry.count(.returnSession) == 1)
        #expect(telemetry.recent.last?.fields == ["day": "1", "within_week": "yes"])

        now = Self.at(day: 7, hour: 18)
        telemetry.sessionBegan()
        #expect(telemetry.recent.last?.fields == ["day": "7", "within_week": "yes"])

        now = Self.at(day: 10)
        telemetry.sessionBegan()
        #expect(telemetry.recent.last?.fields == ["day": "10", "within_week": "no"])
        #expect(telemetry.count(.returnSession) == 3)
    }

    @Test("Delete my data forgets the stored days, the dedupe keys and the list")
    func reset() {
        let defaults = Self.defaults()
        let telemetry = CoachTelemetry(defaults: defaults, sink: nil, calendar: Self.utc, now: { Self.at(day: 0) })
        telemetry.questionAsked(mode: "ask", hasPhoto: false, cardWasLive: false)
        telemetry.record(.cardDisplayed, once: "c1")
        telemetry.reset()
        #expect(telemetry.recent.isEmpty)
        for key in CoachTelemetry.allKeys { #expect(defaults.object(forKey: key) == nil) }
        // A new learner: their first question is a first question again.
        telemetry.questionAsked(mode: "ask", hasPhoto: false, cardWasLive: false)
        #expect(telemetry.count(.firstQuestion) == 1)
        #expect(telemetry.record(.cardDisplayed, once: "c1"))
    }

    // MARK: - From the chat

    @Test("A coached question, its card, a tapped reply and the close record one of each, with no text")
    func coachedExchange() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)

        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1")
        #expect(events(telemetry) == [.firstQuestion, .newQuestion, .answerRendered, .eligibleAnswer, .cardDisplayed])
        #expect(telemetry.recent[1].fields == ["mode": "ask", "photo": "no", "card_live": "no"])
        #expect(telemetry.recent[2].fields == ["card": "expected"])
        #expect(telemetry.recent[3].fields == ["card": "shown"])
        #expect(telemetry.recent[4].fields == ["active": "yes", "retried": "no"])

        let cardMessage = model.messages.last!.id
        #expect(model.answerCard(messageId: cardMessage, choiceId: CoachChoice.unsureId))
        await until({ client.callCount == 2 }, "reply request")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "Here is the idea."), on: 1)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m2")), on: 1)
        await client.emit(.coachState(CoachStateEvent(requestId: rid, messageId: "m2", cardId: "c1", turn: 1,
                                                      status: .finished, token: "tok2")), on: 1)
        // A replayed close changes nothing.
        await client.emit(.coachState(CoachStateEvent(requestId: rid, messageId: "m2", cardId: "c1", turn: 1,
                                                      status: .finished, token: "tok2")), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Here is the idea.", mode: "socratic", streak: 4)), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle && model.cardStreamCount == 0 }, "reply done")

        #expect(telemetry.count(.firstCoachReply) == 1)
        #expect(telemetry.recent.first { $0.event == .firstCoachReply }?.fields == ["reply": "unsure"])
        #expect(telemetry.recent.filter { $0.event == .cardReply }.map(\.fields) == [["reply": "unsure", "step": "1"]])
        #expect(telemetry.count(.exchangeFinished) == 1)
        #expect(telemetry.recent.first { $0.event == .exchangeFinished }?.fields
                == ["outcome": "finished", "turns": "1", "invalidated": "no", "by": "student"])
        // A card reply is not a question and its answer is not a new answer.
        #expect(telemetry.count(.newQuestion) == 1)
        #expect(telemetry.count(.answerRendered) == 1)
        #expect(noTextLogged(telemetry))
    }

    @Test("Ignoring the card: the next question just counts as a question (card_live), no failure, no nag")
    func ignoredCard() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)
        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1")
        await askAndAnswer(model, client, index: 1, messageId: "m2", card: "c2")
        #expect(telemetry.count(.firstQuestion) == 1)
        #expect(telemetry.count(.newQuestion) == 2)
        #expect(telemetry.recent.filter { $0.event == .newQuestion }.map { $0.fields["card_live"] } == ["no", "yes"])
        #expect(telemetry.count(.cardDisplayed) == 2)
        #expect(telemetry.count(.firstCoachReply) == 0)
        #expect(telemetry.count(.dismissed) == 0)
        #expect(telemetry.count(.exchangeFinished) == 0)
    }

    @Test("Move on records one dismissal; a second Move on and a duplicate card frame record nothing")
    func dismissalAndDuplicates() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)
        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1", duplicateCard: true)
        #expect(telemetry.count(.cardDisplayed) == 1)
        #expect(telemetry.count(.eligibleAnswer) == 1)
        let cardMessage = model.messages.last!.id
        model.dismissCard(messageId: cardMessage)
        model.dismissCard(messageId: cardMessage)
        #expect(telemetry.count(.dismissed) == 1)
    }

    @Test("A card that never comes is still an eligible answer, with no card shown")
    func missingCard() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)
        model.draft = "How many moles of water?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "**6 mol H₂O**"), on: 0)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m1")), on: 0)
        await client.finish(0)
        await until({ model.messages.last?.coach?.status == .unavailable }, "card unavailable")
        #expect(telemetry.count(.answerRendered) == 1)
        #expect(telemetry.count(.eligibleAnswer) == 1)
        #expect(telemetry.recent.first { $0.event == .eligibleAnswer }?.fields == ["card": "missing"])
        #expect(telemetry.count(.cardDisplayed) == 0)
    }

    @Test("Coaching off: questions and answers are still counted, as the Socratic chat")
    func coachOff() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client, coach: false)
        model.draft = "How does an LLM work?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        await client.emit(.delta(text: "What do you think it predicts?"), on: 0)
        await client.emit(.complete(ChatResponse(reply: "What do you think it predicts?", mode: "socratic", streak: 1)),
                          on: 0)
        await client.finish(0)
        await until({ model.phase == .idle }, "idle")
        #expect(events(telemetry) == [.firstQuestion, .newQuestion, .answerRendered])
        #expect(telemetry.recent[1].fields["mode"] == "socratic")
        #expect(telemetry.recent[2].fields == ["card": "none"])
    }

    @Test("A tapped in-reply check ([Q] pick) is not a new question")
    func quickReplyIsNotAQuestion() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client, coach: false)
        model.sendQuickReply("I picked B) a token")
        await until({ client.callCount == 1 }, "request")
        #expect(telemetry.count(.newQuestion) == 0)
        #expect(telemetry.count(.firstQuestion) == 0)
    }

    @Test("'Merc was wrong' closes the exchange with invalidated=yes (server: coach_reply_total{invalidated})")
    func invalidatedClose() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)
        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1")
        #expect(model.answerCard(messageId: model.messages.last!.id, text: "I think your answer is wrong"))
        await until({ client.callCount == 2 }, "reply request")
        let rid = client.options[1].requestId
        await client.emit(.delta(text: "You're right, I rechecked it."), on: 1)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m2")), on: 1)
        await client.emit(.coachState(CoachStateEvent(requestId: rid, messageId: "m2", cardId: "c1", turn: 1,
                                                      status: .finished, invalidated: true, token: "tok2")), on: 1)
        await client.emit(.complete(ChatResponse(reply: "You're right, I rechecked it.", mode: "socratic",
                                                 streak: 4)), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle && model.cardStreamCount == 0 }, "reply done")
        #expect(telemetry.recent.filter { $0.event == .exchangeFinished }.map(\.fields)
                == [["outcome": "finished", "turns": "1", "invalidated": "yes", "by": "student"]])
        #expect(telemetry.recent.first { $0.event == .firstCoachReply }?.fields == ["reply": "typed"])
    }

    @Test("A retried card is displayed with retried=yes (server: coach_retry_total{open}, not coach_card_total)")
    func retriedCard() async {
        let client = CoachStreamClient()
        let retrier = StubCoachRetrier()
        let (model, telemetry) = makeModel(client, retrier: retrier)
        model.draft = "Why does ice float?"
        model.send()
        await until({ client.callCount == 1 }, "request")
        let rid = client.options[0].requestId
        await client.emit(.delta(text: "Ice is less dense."), on: 0)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: "m1")), on: 0)
        await client.emit(.coach(CoachEvent(requestId: rid, messageId: "m1",
                                            status: .unavailable(reason: "malformed"), retryToken: "rt")), on: 0)
        await client.finish(0)
        let id = model.messages.last!.id
        await until({ model.messages.last?.coach?.status == .unavailable }, "unavailable")
        retrier.result = CoachEvent(
            requestId: nil, messageId: "m1",
            status: .open(CoachCardPayload(cardId: "c9", turn: 0, kind: .singleChoice, prompt: "Which is denser?",
                                           choices: [CoachChoice(id: "a", label: "Ice"),
                                                     CoachChoice(id: "b", label: "Water")])),
            bankEligible: true, token: "tok")
        await model.retryCardQuestion(messageId: id)
        #expect(model.messages.last?.coach?.status == .open)
        #expect(telemetry.recent.filter { $0.event == .eligibleAnswer }.map(\.fields) == [["card": "unavailable"]])
        #expect(telemetry.recent.filter { $0.event == .cardDisplayed }.map(\.fields)
                == [["active": "yes", "retried": "yes"]])
    }

    @Test("Directive answers ('Show steps') are not answer_rendered; only counted questions are")
    func directiveIsNotAnAnswerToAQuestion() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client)
        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1")
        #expect(telemetry.count(.answerRendered) == 1)
        #expect(model.requestDirectHelp(.showSteps))
        await until({ client.callCount == 2 }, "directive request")
        await client.emit(.delta(text: "Step 1: write the outer derivative."), on: 1)
        await client.emit(.complete(ChatResponse(reply: "Step 1: write the outer derivative.", mode: "socratic",
                                                 streak: 4)), on: 1)
        await client.finish(1)
        await until({ model.phase == .idle && model.cardStreamCount == 0 }, "directive done")
        #expect(model.messages.last?.content == "Step 1: write the outer derivative.")
        #expect(telemetry.count(.answerRendered) == 1, "the directive's answer is not a question's answer")
        #expect(telemetry.count(.newQuestion) == 1)
    }

    @Test("A [Q] pick's answer is not answer_rendered")
    func quickReplyAnswerIsNotRendered() async {
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client, coach: false)
        model.sendQuickReply("I picked B) a token")
        await until({ client.callCount == 1 }, "request")
        await client.emit(.delta(text: "Right: a token."), on: 0)
        await client.emit(.complete(ChatResponse(reply: "Right: a token.", mode: "socratic", streak: 1)), on: 0)
        await client.finish(0)
        await until({ model.phase == .idle }, "idle")
        #expect(model.messages.last?.content == "Right: a token.")
        #expect(telemetry.count(.answerRendered) == 0)
    }

    @Test("A reply cut off by a relaunch is not a second first_coach_reply in the next run")
    func firstReplyOnceAcrossRelaunch() async {
        let store = InMemoryChatStore()
        let client = CoachStreamClient()
        let (model, telemetry) = makeModel(client, store: store)
        await askAndAnswer(model, client, index: 0, messageId: "m1", card: "c1")
        // Typed: a choice cut off like this can only go again as it was.
        #expect(model.answerCard(messageId: model.messages.last!.id, text: "the inside"))
        await until({ client.callCount == 2 }, "reply")
        // Counted once Merc's reply is in (`TurnCredit`): a safety turn isn't.
        #expect(telemetry.count(.firstCoachReply) == 0)

        // The app is killed mid-reply; the next run has a fresh recorder.
        let relaunchClient = CoachStreamClient()
        let (reopened, nextRun) = makeModel(relaunchClient, store: store)
        let cardMessage = reopened.messages.first { $0.role == .assistant }!.id
        #expect(reopened.messages.first { $0.id == cardMessage }?.coach?.status == .open)
        #expect(reopened.answerCard(messageId: cardMessage, choiceId: "b"))
        await until({ relaunchClient.callCount == 1 }, "reply after relaunch")
        #expect(nextRun.count(.firstCoachReply) == 0, "a reply sent again is never the first")
    }

    // MARK: - Helpers

    private func makeModel(_ client: CoachStreamClient, coach: Bool = true, store: ChatStore? = nil,
                           retrier: CoachRetrying? = nil) -> (ChatViewModel, CoachTelemetry) {
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-pilot" }, store: store)
        model.configureCoach(isEnabled: { coach }, tutoringDefault: { .answerFirst }, retrier: retrier)
        let telemetry = CoachTelemetry(defaults: Self.defaults(), sink: nil)
        model.configureTelemetry(telemetry)
        return (model, telemetry)
    }

    private func askAndAnswer(_ model: ChatViewModel, _ client: CoachStreamClient, index: Int, messageId: String,
                              card: String, duplicateCard: Bool = false) async {
        model.draft = "Differentiate sin(x²)."
        model.send()
        await until({ client.callCount == index + 1 }, "request \(index)")
        let rid = client.options[index].requestId
        let frame = ChatStreamEvent.coach(CoachEvent(
            requestId: rid, messageId: messageId,
            status: .open(CoachCardPayload(cardId: card, turn: 0, kind: .singleChoice,
                                           prompt: "If the inside changed to x³, what goes in front?",
                                           choices: [CoachChoice(id: "a", label: "3x²"),
                                                     CoachChoice(id: "b", label: "3x")])),
            bankEligible: true, token: "tok"))
        await client.emit(.delta(text: "**Answer**  2x cos(x²)"), on: index)
        await client.emit(.answerDone(AnswerDoneEvent(requestId: rid, messageId: messageId)), on: index)
        await client.emit(frame, on: index)
        if duplicateCard { await client.emit(frame, on: index) }
        await client.emit(.complete(ChatResponse(reply: "**Answer**  2x cos(x²)", mode: "socratic", streak: 4)),
                          on: index)
        await client.finish(index)
        await until({ model.messages.last?.coach?.status == .open }, "card \(card) open")
        await until({ model.phase == .idle && model.cardStreamCount == 0 }, "stream \(index) done")
    }

    private func events(_ telemetry: CoachTelemetry) -> [CoachTelemetryEvent] {
        telemetry.recent.map(\.event)
    }

    private func noTextLogged(_ telemetry: CoachTelemetry) -> Bool {
        telemetry.recent.allSatisfy { record in
            record.fields.allSatisfy { CoachTelemetry.isAllowed(key: $0.key, value: $0.value) }
        }
    }

    private func until(_ condition: @MainActor () -> Bool, _ what: String) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out waiting for \(what)")
    }
}
