import Testing
import Foundation
@testable import ChatFeature
@testable import NetworkingKit

// Spec R2 Pass 1, end to end on the client: a ChatViewModel driven by the
// frames the real server sent (tests/fixtures/spec-r2/wire/pass1-transcript.json,
// recorded by tests/specR2WireContract.test.js). Each request the model makes
// is answered with the next recorded step's frames, with {{rid}} set to the
// model's own request id (as the server echoes it). What it proves: the model
// sends back exactly the ids, turn and token the server minted (the next
// recorded request's `coach`), shows the answer before and apart from the
// card, moves the same card on, takes a new question at once while a card is
// open (§5.6 "Moving on"), sends a typed "Just show me the steps" as a new
// turn (not as the card's answer), and says nothing about a card that couldn't
// be written. "Retry question" is for an older server's `unavailable` only,
// and stops at the server's cap.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/ChatFeature/Tests
    .deletingLastPathComponent()   // …/Packages/ChatFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum Replay {
    static let steps: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass1-transcript.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["steps"] as? [[String: Any]]
    }()

    static func step(_ name: String) -> [String: Any]? {
        steps?.first { $0["name"] as? String == name }
    }

    static func request(_ name: String) -> [String: Any]? {
        step(name)?["request"] as? [String: Any]
    }

    /// The text of the recorded request's last (visible) user turn.
    static func lastUserText(_ name: String) -> String? {
        (request(name)?["messages"] as? [[String: String]])?.last?["content"]
    }

    static func coach(_ name: String) -> [String: Any]? {
        request(name)?["coach"] as? [String: Any]
    }

    static func complete(_ name: String) -> [String: Any]? {
        (step(name)?["frames"] as? [Any])?.compactMap { $0 as? [String: Any] }.first { $0["type"] as? String == "complete" }
    }

    static func events(_ name: String, requestId: String) throws -> [ChatStreamEvent] {
        let frames = try #require(step(name)?["frames"] as? [Any], "no frames for \(name)")
        var out: [ChatStreamEvent] = []
        for frame in frames {
            guard let object = frame as? [String: Any] else { continue } // "[DONE]"
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            let text = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: "{{rid}}", with: requestId)
            if let event = try parseChatEvent(from: text) { out.append(event) }
        }
        return out
    }
}

/// Answers each request with the next recorded step, in the order given.
private final class TranscriptClient: ChatStreaming, @unchecked Sendable {
    struct Served {
        let step: String
        let options: ChatRequestOptions
        let messages: [ChatMessageDTO]
        let responseMode: ResponseMode
    }

    private let lock = NSLock()
    private var queue: [(step: String, coach: CoachEvent?)] = []
    private(set) var served: [Served] = []

    var count: Int { lock.withLock { served.count } }

    /// `coach`: sent in place of the recorded `coach` frame (what an older
    /// server said there).
    func next(_ step: String, coach: CoachEvent? = nil) { lock.withLock { queue.append((step, coach)) } }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        streamChat(messages: messages, sessionId: sessionId, responseMode: responseMode, imageId: imageId, options: .none)
    }

    func streamChat(messages: [ChatMessageDTO], sessionId: String, responseMode: ResponseMode,
                    imageId: String?, options: ChatRequestOptions) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let next: (step: String, coach: CoachEvent?)? = lock.withLock {
            let next = queue.isEmpty ? nil : queue.removeFirst()
            if let next {
                served.append(Served(step: next.step, options: options, messages: messages, responseMode: responseMode))
            }
            return next
        }
        return AsyncThrowingStream { continuation in
            guard let next else {
                Issue.record("an unexpected request")
                continuation.finish(throwing: APIError.server(status: 500))
                return
            }
            do {
                for event in try Replay.events(next.step, requestId: options.requestId ?? "") {
                    if case .coach = event, let coach = next.coach { continuation.yield(.coach(coach)) } else { continuation.yield(event) }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

/// What a server before the R2 fixes sent for a card it couldn't read.
private let unavailable = CoachEvent(requestId: nil, messageId: "{{mid:9}}", status: .unavailable(reason: "malformed"),
                                     retryToken: "{{rtok:1}}")

/// "Retry question" answered from a recorded body (or nothing: the cap).
private final class TranscriptRetrier: CoachRetrying, @unchecked Sendable {
    var body: String?
    private(set) var calls: [(messageId: String, retryToken: String?)] = []

    func retryCoachQuestion(sessionId: String, messageId: String, retryToken: String?, question: String,
                            answer: String) async throws -> CoachEvent? {
        calls.append((messageId, retryToken))
        guard let body, let data = Replay.step(body)?["body"].flatMap({ try? JSONSerialization.data(withJSONObject: $0) }),
              let raw = try? JSONDecoder().decode(CoachFrames.Raw.self, from: data) else { return nil }
        return CoachFrames.coachEvent(from: raw)
    }
}

/// "Retry question" that fails before the server sees it, then answers.
private final class OfflineRetrier: CoachRetrying, @unchecked Sendable {
    var failures = 0
    private(set) var calls = 0
    func retryCoachQuestion(sessionId: String, messageId: String, retryToken: String?, question: String,
                            answer: String) async throws -> CoachEvent? {
        calls += 1
        if failures > 0 { failures -= 1; throw APIError.offline }
        return nil
    }
}

@MainActor
private func until(_ condition: @MainActor () -> Bool, _ what: String) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for \(what)")
}

@Suite("ChatViewModel replays the recorded server transcript", .enabled(if: Replay.steps != nil))
@MainActor
struct CoachWireReplayTests {

    /// The reply the model sent matches the recorded request's `coach`
    /// (every field the server minted; the submission id is the model's own).
    private func expectReply(_ served: TranscriptClient.Served, matches name: String) throws {
        let want = try #require(Replay.coach(name), "no coach in \(name)")
        let got = try #require(served.options.coach, "\(name): the model sent no card reply")
        #expect(got.messageId == want["messageId"] as? String, "\(name) messageId")
        #expect(got.cardId == want["cardId"] as? String, "\(name) cardId")
        #expect(got.turn == want["turn"] as? Int, "\(name) turn")
        #expect(got.token == want["token"] as? String, "\(name) token")
        #expect(got.choiceId == want["choiceId"] as? String, "\(name) choiceId")
        #expect(got.text == want["text"] as? String, "\(name) text")
        #expect(got.submissionId.range(of: #"^[A-Za-z0-9-]{8,64}$"#, options: .regularExpression) != nil)
        #expect(served.options.coachCapable)
        #expect(served.options.tutoring == .answerFirst)
        #expect(served.options.directive == nil)
        #expect(served.messages.last?.content == Replay.lastUserText(name), "\(name): the visible turn")
        #expect(served.responseMode.rawValue == Replay.request(name)?["responseMode"] as? String)
    }

    /// A new question: no card reply, the thread's style, a request id.
    private func expectQuestion(_ served: TranscriptClient.Served, matches name: String) {
        let want = Replay.request(name)
        #expect(served.options.coach == nil, "\(name): a new question, not a card reply")
        #expect(served.options.coachCapable)
        #expect(served.options.tutoring?.rawValue == want?["tutoring"] as? String, "\(name) tutoring")
        #expect(served.options.directive?.rawValue == want?["directive"] as? String, "\(name) directive")
        #expect(served.options.requestId != nil)
        #expect(served.messages.last?.content == Replay.lastUserText(name), "\(name): the visible turn")
        #expect(served.responseMode.rawValue == want?["responseMode"] as? String)
    }

    private func id(of message: ChatMessage?) throws -> UUID { try #require(message).id }

    @Test("The §5.6 walk: chemistry, a tapped reply, moving on to calculus, typed steps, replies to the limit, a typed direct request, cards that couldn't be written")
    func walk() async throws {
        let client = TranscriptClient()
        let retrier = TranscriptRetrier()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-wire-replay" })
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst }, retrier: retrier)

        func ask(_ step: String) async throws {
            client.next(step)
            let before = client.count
            model.draft = try #require(Replay.lastUserText(step))
            #expect(model.composerReplyTarget == nil, "\(step): a new question")
            model.send()
            await until({ client.count == before + 1 && model.phase == .idle
                && model.messages.last?.coach?.status != .pending }, step)
        }

        // 1. Chemistry: the answer is saved and the composer free before the
        // card; then exactly one open card under it.
        try await ask("chemistry")
        expectQuestion(client.served[0], matches: "chemistry")
        let chem = try id(of: model.messages.last)
        #expect(model.messages.last?.content == Replay.complete("chemistry")?["reply"] as? String)
        #expect(model.messages.last?.serverMessageId == "{{mid:1}}")
        let chemCard = try #require(model.messages.last?.coach)
        #expect(chemCard.status == .open)
        #expect(chemCard.card?.choices.map(\.label) == ["Increase", "Decrease", "Stay the same"],
                "in the server's order: it mixes the options")
        #expect(chemCard.token == "{{tok:1}}")
        #expect(model.activeCoachMessageId == chem)

        // 2. A tapped choice: bound to the card, sent once, moves the SAME card.
        client.next("chemistry-reply-choice")
        #expect(model.answerCard(messageId: chem, choiceId: "a"))
        #expect(!model.answerCard(messageId: chem, choiceId: "a"), "a second tap does nothing")
        await until({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.card?.turn == 1 }, "reply")
        try expectReply(client.served[1], matches: "chemistry-reply-choice")
        let afterReply = try #require(model.messages.first { $0.id == chem }?.coach)
        #expect(afterReply.status == .open)
        #expect(afterReply.token == "{{tok:2}}")
        // R2 fixes: the wrong tap gets a smaller question (it was the same one again, to answer in words).
        #expect(afterReply.card?.prompt == "After the first step is done, which given value is still left over?")
        #expect(afterReply.card?.choices.map(\.label) == ["The first value", "The second value"])
        #expect(model.messages.filter { $0.coach?.card != nil }.count == 1, "never a second card")

        // 3. Moving on: a calculus question while the chemistry card is open.
        try await ask("calculus-while-chemistry-open")
        expectQuestion(client.served[2], matches: "calculus-while-chemistry-open")
        let calc = try id(of: model.messages.last)
        #expect(model.messages.first { $0.id == chem }?.coach?.status == .released, "chemistry stays readable, inert")
        #expect(model.messages.last?.coach?.status == .open)
        #expect(model.activeCoachMessageId == calc)

        // 4. "Just show me the steps" typed while the calculus card is open is
        // a new turn the server answers directly: no card, not a reply.
        try await ask("steps-typed-new-question")
        expectQuestion(client.served[3], matches: "steps-typed-new-question")
        #expect(model.messages.last?.coach == nil)

        // 5–7. Back to the calculus card (an explicit tap), "I'm not sure",
        // then two typed replies from the composer: the third closes it.
        model.reactivateCard(messageId: calc)
        #expect(model.activeCoachMessageId == calc)
        client.next("calculus-reply-unsure")
        #expect(model.answerCard(messageId: calc, choiceId: CoachChoice.unsureId))
        await until({ model.phase == .idle && model.messages.first { $0.id == calc }?.coach?.card?.turn == 1 }, "unsure")
        try expectReply(client.served[4], matches: "calculus-reply-unsure")
        // Pass 2: "I'm not sure" gets a clue and a smaller question with
        // fewer choices, on the SAME card.
        let unsureCard = model.messages.first { $0.id == calc }?.coach?.card
        #expect(unsureCard?.kind == .singleChoice)
        #expect(unsureCard?.choices.count == 2)
        #expect(unsureCard?.prompt == "Which part of the problem runs out first?")

        for (index, step) in [(5, "calculus-reply-typed"), (6, "calculus-reply-third-explained")] {
            client.next(step)
            model.draft = try #require(Replay.lastUserText(step))
            #expect(model.composerReplyTarget == calc, "\(step): a short reply binds to the open card")
            model.send()
            await until({ client.count == index + 1 && model.phase == .idle }, step)
            try expectReply(client.served[index], matches: step)
        }
        #expect(model.messages.first { $0.id == calc }?.coach?.status == .explained)
        #expect(model.activeCoachMessageId == nil)
        // Pass 2: the worked explanation ends with a fresh practice action.
        #expect(model.practiceLaunch(for: calc)?.source == .tryOnYourOwn)
        #expect(model.practiceLaunch(for: calc)?.skill.skill == "Chain rule")

        // 8. The chemistry card again; a typed "just show me the steps" in the
        // card's own field is that card's reply, answered directly, closed.
        model.reactivateCard(messageId: chem)
        client.next("chemistry-reply-typed-direct")
        #expect(model.answerCard(messageId: chem, text: "just show me the steps"))
        await until({ model.phase == .idle && model.messages.first { $0.id == chem }?.coach?.status == .explained }, "direct")
        try expectReply(client.served[7], matches: "chemistry-reply-typed-direct")

        // 9–10. Two cards that couldn't be written (broken, unknown fields; two
        // tries each). R2 fixes: the student reads the answer and nothing
        // else, no "couldn't load" row and no Retry (it was both).
        for step in ["malformed-card", "unknown-fields-card"] {
            try await ask(step)
            let answer = try #require(model.messages.last)
            #expect(answer.content == Replay.complete(step)?["reply"] as? String, "\(step): the answer is untouched")
            #expect(answer.coach == nil && answer.status == .idle, "\(step): no card, no error")
            #expect(!model.canRetryCardQuestion(answer.id))
            #expect(model.activeCoachMessageId == nil && model.phase == .idle)
        }
        #expect(retrier.calls.isEmpty, "nothing was asked again behind the student's back")

        // 11. A clarification: no card.
        try await ask("clarification-no-card")
        #expect(model.messages.last?.coach == nil)

        // 12. The "Show steps" chip: a directive, no card.
        client.next("show-steps-chip")
        #expect(model.requestDirectHelp(.showSteps))
        await until({ client.count == 12 && model.phase == .idle }, "chip")
        expectQuestion(client.served[11], matches: "show-steps-chip")
        #expect(model.messages.last?.coach == nil)

        // 13. "Guide me first" on this thread: today's frames, no card.
        #expect(await model.setTutoring(.guideFirst))
        try await ask("guide-me-first-thread")
        expectQuestion(client.served[12], matches: "guide-me-first-thread")
        #expect(model.messages.last?.coach == nil)
        #expect(model.messages.last?.content == Replay.complete("guide-me-first-thread")?["reply"] as? String)

        #expect(client.served.map(\.step) == [
            "chemistry", "chemistry-reply-choice", "calculus-while-chemistry-open", "steps-typed-new-question",
            "calculus-reply-unsure", "calculus-reply-typed", "calculus-reply-third-explained",
            "chemistry-reply-typed-direct", "malformed-card", "unknown-fields-card", "clarification-no-card",
            "show-steps-chip", "guide-me-first-thread",
        ])
    }
}

extension CoachWireReplayTests {
    /// A chat whose first answer came from an older server, without its card.
    private func olderServerChat(_ retrier: CoachRetrying) async throws -> (ChatViewModel, UUID) {
        let client = TranscriptClient()
        let model = ChatViewModel(chatClient: client, modeClient: FakeModeClient(),
                                  sessionIdProvider: { "session-wire-older" })
        model.configureCoach(isEnabled: { true }, tutoringDefault: { .answerFirst }, retrier: retrier)
        client.next("malformed-card", coach: unavailable)
        model.draft = try #require(Replay.lastUserText("malformed-card"))
        model.send()
        await until({ model.phase == .idle && model.messages.last?.coach?.status == .unavailable }, "unavailable")
        return (model, try #require(model.messages.last?.id))
    }

    @Test("An older server's 'unavailable': 'Retry question' sends its token back and opens the card")
    func olderServerRetry() async throws {
        let retrier = TranscriptRetrier()
        let (model, id) = try await olderServerChat(retrier)
        #expect(model.messages.last?.content == Replay.complete("malformed-card")?["reply"] as? String)
        #expect(model.canRetryCardQuestion(id))
        retrier.body = "retry-question-1"
        await model.retryCardQuestion(messageId: id)
        #expect(retrier.calls.last?.messageId == "{{mid:9}}")
        #expect(retrier.calls.last?.retryToken == "{{rtok:1}}")
        #expect(model.messages.last?.coach?.status == .open)
        #expect(model.activeCoachMessageId == id)
    }

    @Test("The older server gives 'Retry question' twice per answer (then 429 retry_limit): the action goes away")
    func olderServerRetryCap() async throws {
        let (model, id) = try await olderServerChat(TranscriptRetrier())
        await model.retryCardQuestion(messageId: id)
        #expect(model.canRetryCardQuestion(id))
        await model.retryCardQuestion(messageId: id)
        #expect(!model.canRetryCardQuestion(id))
        #expect(model.messages.last?.content.isEmpty == false, "the answer is untouched")
    }

    @Test("A 'Retry question' that never reached the server (offline) doesn't use up the server's two tries")
    func offlineRetriesDontCount() async throws {
        let retrier = OfflineRetrier()
        retrier.failures = 3
        let (model, id) = try await olderServerChat(retrier)
        for _ in 0..<3 { await model.retryCardQuestion(messageId: id) }
        #expect(model.canRetryCardQuestion(id), "offline tries don't count")
        await model.retryCardQuestion(messageId: id)
        await model.retryCardQuestion(messageId: id)
        #expect(!model.canRetryCardQuestion(id))
        #expect(retrier.calls == 5)
    }
}

/// lib/coach/intent.js, when the package is built inside the repo.
private let intentSource: String? = try? String(
    contentsOf: repoRoot.appendingPathComponent("lib/coach/intent.js"), encoding: .utf8)
private let serverSource: String? = try? String(
    contentsOf: repoRoot.appendingPathComponent("server.js"), encoding: .utf8)

@Suite("Spec R2 contract with lib/coach/intent.js and server.js", .enabled(if: intentSource != nil && serverSource != nil))
@MainActor
struct CoachIntentContractTests {

    private func pattern(_ name: String) throws -> String {
        let source = try #require(intentSource)
        let regex = try NSRegularExpression(pattern: "^const \(name) = /(.*)/u?;$", options: [.anchorsMatchLines])
        let match = try #require(regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)))
        return try #require(Range(match.range(at: 1), in: source).map { String(source[$0]) })
    }

    @Test("The composer reads direct, guided and greeting turns with the server's own patterns")
    func patternsMatchTheServer() throws {
        #expect(try pattern("SHOW_STEPS_RE") == CoachIntent.showStepsPattern)
        #expect(try pattern("EXPLAIN_SIMPLY_RE") == CoachIntent.explainSimplyPattern)
        #expect(try pattern("JUST_ANSWER_RE") == CoachIntent.justAnswerPattern)
        #expect(try pattern("GUIDE_RE") == CoachIntent.guidePattern)
        #expect(try pattern("GREETING_RE") == CoachIntent.greetingPattern)
        for p in [CoachIntent.showStepsPattern, CoachIntent.explainSimplyPattern, CoachIntent.justAnswerPattern,
                  CoachIntent.guidePattern, CoachIntent.greetingPattern] {
            #expect((try? NSRegularExpression(pattern: p)) != nil, "compiles: \(p.prefix(40))")
        }
    }

    @Test("Direct, guided and greeting turns typed while a card is open are new turns, not the card's answer",
          arguments: ["Just show me the steps", "just the answer", "explain it simply", "step by step please",
                      "let me figure it out", "don\u{2019}t tell me the answer", "hint only", "thanks!", "ok"])
    func turnsOfTheirOwn(_ text: String) {
        #expect(CoachIntent.isTurnOfItsOwn(text))
        #expect(!CoachReplyClassifier.looksLikeReply(text))
    }

    @Test("Short answers still read as the card's answer", arguments: ["oxygen", "3x", "subtract one", "It stays the same"])
    func answersStillBind(_ text: String) {
        #expect(!CoachIntent.isTurnOfItsOwn(text))
        #expect(CoachReplyClassifier.looksLikeReply(text))
    }

    @Test("'Retry question' stops at the server's per-answer cap")
    func retryCap() throws {
        let source = try #require(serverSource)
        #expect(source.contains("const COACH_RETRY_MAX = \(ChatViewModel.cardRetryLimit);"))
    }
}
