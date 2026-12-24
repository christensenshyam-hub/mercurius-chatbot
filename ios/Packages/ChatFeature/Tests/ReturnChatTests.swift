import Foundation
import Testing
@testable import ChatFeature
@testable import NetworkingKit
import DesignSystem

@Suite("What Merc can't do, under the first answer")
@MainActor
struct FirstAnswerLimitsTests {
    private func message(_ role: ChatMessage.Role, _ text: String = "text", status: ChatMessage.Status = .idle,
                         needsSupport: Bool = false) -> ChatMessage {
        var message = ChatMessage(role: role, content: text, status: status)
        message.needsSupport = needsSupport
        return message
    }

    private func host(_ stored: String, _ messages: [ChatMessage], isIdle: Bool = true) -> UUID? {
        FirstAnswerLimits.host(stored: stored, messages: messages, isIdle: isIdle)
    }

    @Test("On the first finished answer, once")
    func once() {
        let answer = message(.assistant)
        let first = [message(.user), answer]
        #expect(host("due", first) == answer.id)
        // Shown, and still there after leaving and coming back.
        #expect(host(answer.id.uuidString, first) == answer.id)
        #expect(host("done", first) == nil)
        // The next question ends it, and no later chat brings it back.
        #expect(host(answer.id.uuidString, first + [message(.user), message(.assistant)]) == nil)
        #expect(host(answer.id.uuidString, [message(.user), message(.assistant)]) == nil)
        // An install from the four screens never has it.
        #expect(host("", first) == nil)
    }

    @Test("Not while it is being written, after a failure, or where the help card is")
    func waits() {
        #expect(host("due", [message(.user), message(.assistant)], isIdle: false) == nil)
        #expect(host("due", [message(.user), message(.assistant, status: .failed(reason: "x"))]) == nil)
        #expect(host("due", [message(.user), message(.assistant, needsSupport: true)]) == nil)
        #expect(host("due", []) == nil)
    }

    @Test("Agreeing again doesn't bring it back")
    func due() throws {
        let defaults = try #require(UserDefaults(suiteName: "limits-\(UUID().uuidString)"))
        FirstAnswerLimits.makeDue(in: defaults)
        #expect(defaults.string(forKey: FirstAnswerLimits.storageKey) == "due")
        defaults.set("done", forKey: FirstAnswerLimits.storageKey)
        FirstAnswerLimits.makeDue(in: defaults)
        #expect(defaults.string(forKey: FirstAnswerLimits.storageKey) == "done")
    }

    @Test("The rows still send a student in crisis to a person")
    func rows() {
        let text = MercLimits.rows.map(\.text).joined(separator: " ")
        #expect(text.contains("988") && text.contains("741741") && text.contains("can be wrong"))
    }
}

@Suite("Identity copy")
struct IdentityCopyTests {
    @Test("Ask and Guide me first lead with their own line; Debate and Discussion keep theirs")
    func leads() {
        #expect(lead(.socratic, answersFirst: true)?.title == "Get the answer. Check it. Prove you know it.")
        #expect(lead(.socratic, answersFirst: false)?.title == "Guided, not given")
        #expect(lead(.debate, answersFirst: false) == nil)
        #expect(lead(.discussion, answersFirst: true) == nil)
    }

    private func lead(_ mode: ChatMode, answersFirst: Bool, hasCamera: Bool = true) -> IdentityCopy.Lead? {
        IdentityCopy.lead(mode: mode, answersFirst: answersFirst, hasCamera: hasCamera)
    }

    @Test("\"Snap a photo\" only beside a camera button", arguments: [true, false])
    func camera(answersFirst: Bool) throws {
        let with = try #require(lead(.socratic, answersFirst: answersFirst)).detail
        let without = try #require(lead(.socratic, answersFirst: answersFirst, hasCamera: false)).detail
        #expect(with.hasPrefix("Type a question or snap a photo. "))
        #expect(without.hasPrefix("Type a question or attach a photo. "))
        #expect(!without.contains("snap"))
    }

    @Test("Onboarding never promises the answer where every chat is guided")
    func welcome() {
        for coaching in [Bool?.none, true, false] {
            #expect(IdentityCopy.welcome(canAnswerFirst: false, coaching: coaching).title == "Guided, not given")
        }
        #expect(IdentityCopy.welcome(canAnswerFirst: true, coaching: false).title == IdentityCopy.eitherLine)
        #expect(!IdentityCopy.eitherLine.contains("Get the answer"))
        #expect(IdentityCopy.welcome(canAnswerFirst: true, coaching: true).title == IdentityCopy.line)
        // A first run: the server hasn't been asked yet (section 9 item 4).
        #expect(IdentityCopy.welcome(canAnswerFirst: true, coaching: nil).title == IdentityCopy.line)
    }
}

@Suite("Usage events from the chat's own record")
@MainActor
struct CoachUsageTests {
    private func state(_ status: CoachStateEvent.Status, turn: Int = 1, offer: Bool = false,
                       invalidated: Bool = false, pick: CoachPick.Result? = nil,
                       by: CoachResolution.Resolver? = nil) -> CoachStateEvent {
        CoachStateEvent(requestId: nil, messageId: nil, cardId: "c1", turn: turn, status: status,
                        practiceOffer: offer ? CoachSkill(subject: "Math", topic: "T", skill: "S", objective: "") : nil,
                        invalidated: invalidated, pick: pick.map { CoachPick(choiceId: "a", result: $0) },
                        resolution: by.map {
                            CoachResolution(by: $0, outcome: .explained,
                                            answer: .init(correctChoiceId: "a", correctLabel: "A", why: "Because."))
                        })
    }

    @Test("A question and its card become events; everything else about them is dropped")
    func mapping() {
        #expect(CoachTelemetry.usage(for: .newQuestion, ["photo": "yes", "mode": "ask", "surface": "chat"])
                == .questionSent(input: .photo, mode: .ask))
        #expect(CoachTelemetry.usage(for: .newQuestion, ["photo": "no", "mode": "debate"])
                == .questionSent(input: .typed, mode: .debate))
        #expect(CoachTelemetry.usage(for: .cardDisplayed, [:]) == .cardShown)
        #expect(CoachTelemetry.usage(for: .eligibleAnswer, ["card": "none"]) == .cardFailed)
        #expect(CoachTelemetry.usage(for: .eligibleAnswer, ["card": "shown"]) == nil)
        #expect(CoachTelemetry.usage(for: .commitShown, [:]) == .commit(.shown))
        #expect(CoachTelemetry.usage(for: .commitAbandoned, [:]) == .commit(.abandoned))
        #expect(CoachTelemetry.usage(for: .commitTapped, [:]) == nil)
        let taps = CommitPrompt.Choice.allCases.map { CoachTelemetry.usage(for: .commitTapped, ["commit": $0.rawValue]) }
        #expect(taps == [.commit(.haveAnswer), .commit(.quickGuess), .commit(.noIdea)])
    }

    @Test("`once` holds within a run, and a reset is passed on")
    func onceAndReset() throws {
        let telemetry = CoachTelemetry(defaults: try #require(UserDefaults(suiteName: "usage-\(UUID().uuidString)")),
                                       sink: nil)
        var heard: [UsageEvent] = []
        var resets = 0
        telemetry.onUsage = { heard.append($0) }
        telemetry.onReset = { resets += 1 }
        telemetry.report(.cardShown, once: "a")
        telemetry.report(.cardShown, once: "a")
        telemetry.report(.cardShown, once: "b")
        #expect(heard == [.cardShown, .cardShown])
        telemetry.reset()
        #expect(resets == 1)
    }

    @Test("Only the first reply says how the card went")
    func cardResult() {
        let math = CoachSkill(subject: "Math", topic: "T", skill: "S", objective: "")
        func result(_ choice: String?, _ state: CoachStateEvent, skill: CoachSkill? = math) -> UsageEvent.CardResult? {
            UsageEvent.CardResult(choiceId: choice, skill: skill, state: state)
        }
        #expect(result("a", state(.open)) == .wrong)
        #expect(result("a", state(.finished, offer: true)) == .right)
        #expect(result(CoachChoice.unsureId, state(.open)) == .notSure)
        #expect(result(nil, state(.explained)) == .notSure)
        #expect(result("a", state(.open, turn: 2)) == nil)
        #expect(result("a", state(.finished)) == nil)
        #expect(result("a", state(.finished, offer: true, invalidated: true)) == nil)
        // No skill, no offer: a right answer couldn't be told, so a miss isn't counted either.
        #expect(result("a", state(.finished), skill: nil) == nil)
        #expect(result("a", state(.open), skill: nil) == nil)
        #expect(result(CoachChoice.unsureId, state(.open), skill: nil) == nil)
    }

    @Test("The server's own word for a tap comes first, on a card with no skill too")
    func cardResultFromPick() {
        func result(_ state: CoachStateEvent) -> UsageEvent.CardResult? {
            UsageEvent.CardResult(choiceId: "a", skill: nil, state: state)
        }
        #expect(result(state(.finished, pick: .correct, by: .student)) == .right)
        #expect(result(state(.open, pick: .incorrect)) == .wrong)
        // The card closed on the miss: no second question could be made.
        #expect(result(state(.explained, pick: .incorrect, by: .student)) == .wrong)
        #expect(result(state(.open, pick: .unsure)) == .notSure)
        // The second question, an answer Merc took back, and help that gave it away.
        #expect(result(state(.finished, turn: 2, pick: .correct)) == nil)
        #expect(result(state(.finished, invalidated: true, pick: .correct)) == nil)
        #expect(result(state(.explained, pick: .correct, by: .merc)) == nil)
    }
}
