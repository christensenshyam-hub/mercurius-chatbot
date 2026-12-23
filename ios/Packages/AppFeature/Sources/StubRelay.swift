#if DEBUG
import Foundation
import NetworkingKit

/// DEBUG `-StubRelay` (UI tests, screenshots): the whole app on its real
/// `APIClient`, with every request answered on the device by hand-written
/// frames in the shapes of docs/r2-fixes pass 2. No network, no model. It
/// knows one question, its card, the help on it, and two practice problems:
/// the first with an explanation nobody checked, the second with one code
/// checked.
enum StubRelay {
    static let argument = "-StubRelay"
    /// With it: a longer answer, and a card at its fullest, a two-line
    /// question with three two-line choices (`CardFitsUITests`).
    static let fullestCard = "-StubFullestCard"
    private static var isFullest: Bool { ProcessInfo.processInfo.arguments.contains(fullestCard) }
    /// With it: every turn is one the server reads as a crisis, its safety
    /// frame before a long reply that takes seconds.
    static let support = "-StubSupport"
    /// With it: the first turn fails before any text.
    static let failsFirst = "-StubFailsFirst"
    nonisolated(unsafe) private static var chats = 0
    /// What /api/mode was last asked for: a chat request doesn't say.
    nonisolated(unsafe) private static var mode = "socratic"
    /// With it: a real pace. The first word after three seconds, then the
    /// answer a few words at a time, and the card a moment after it.
    static let slow = "-StubSlow"
    fileprivate static var isSlow: Bool { ProcessInfo.processInfo.arguments.contains(slow) }

    /// `frames` at the pace a model writes.
    private static func paced(_ frames: [JSON]) -> [(TimeInterval, JSON)] {
        frames.flatMap { frame -> [(TimeInterval, JSON)] in
            switch frame["type"] as? String {
            case "delta":
                let words = (frame["text"] as? String ?? "").split(separator: " ", omittingEmptySubsequences: false)
                return stride(from: 0, to: words.count, by: 2).map { i in
                    let part = words[i..<min(i + 2, words.count)].joined(separator: " ")
                    return (i == 0 ? 3 : 0.09, ["type": "delta", "text": i + 2 < words.count ? part + " " : part])
                }
            case "coach": return [(0.9, frame)]
            default: return [(0.1, frame)]
            }
        }
    }

    static func client(identity: SessionIdentity) -> APIClient? {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubRelayProtocol.self]
        return APIClient(environment: .local, sessionIdentity: identity, sessionConfiguration: config)
    }

    // MARK: - The card

    typealias JSON = [String: Any]

    static let answer = "**4 mol H₂O**\n\n2 mol O₂ is used up first, and each mole of O₂ makes 2 mol of water."
        + (isFullest ? """


        The balanced equation is 2H₂ + O₂ → 2H₂O, so 2 mol of hydrogen go with each mole of oxygen.

        1. 5 mol of H₂ would need 2.5 mol of O₂, and there are only 2 mol.
        2. 2 mol of O₂ need 2 × 2 = 4 mol of H₂, so 1 mol of H₂ is left over.
        3. The water comes from the oxygen: 2 × 2 = 4 mol.
        """ : "")
    static let whyFirst = "Oxygen runs out first, so extra hydrogen has nothing left to react with."
    static let whySecond = "Each mole of O₂ makes 2 mol of water, so 2 mol makes 4 mol."
    static let first: JSON = isFullest
        ? card("If you added 3 mol more hydrogen and no oxygen, what would happen to the water?",
               ["More water would form, up to one mole for each mole of hydrogen",
                "The same amount would form, with more hydrogen left over",
                "Less water would form, because hydrogen takes up the oxygen"])
        : card("If you added 3 mol more hydrogen and no oxygen, what would happen to the amount of water?",
                                  ["It would increase", "It would stay the same", "It would decrease"])
    static let second: JSON = card("How many moles of water does 1 mol of O₂ make?", ["1 mol", "2 mol", "4 mol"])
    static let skill: JSON = ["subject": "Chemistry", "topic": "Stoichiometry", "skill": "Limiting reactants",
                              "objective": "Find product yield from the starting amounts of two reactants."]

    private static func card(_ prompt: String, _ labels: [String]) -> JSON {
        ["prompt": prompt, "kind": "single_choice", "itemType": "numeric",
         "choices": zip(["a", "b", "c"], labels).map { ["id": $0, "label": $1] }]
    }

    private static func state(_ turn: Int, _ status: String, _ more: JSON = [:]) -> JSON {
        ["type": "coach_state", "v": 1, "messageId": "m1", "cardId": "c1", "turn": turn, "status": status,
         "token": "t\(turn)"].merging(more) { $1 }
    }

    private static func resolution(by: String, _ outcome: String, step: Int, firstTry: Bool = false) -> JSON {
        let one: JSON = ["correctChoiceId": "b", "correctLabel": (first["choices"] as? [JSON])?[1]["label"] ?? "", "why": whyFirst]
        let two: JSON = ["correctChoiceId": "b", "correctLabel": "2 mol", "why": whySecond, "first": one]
        return ["by": by, "outcome": outcome, "checked": false, "firstTry": firstTry].merging(step == 2 ? two : one) { $1 }
    }

    /// Every card's right choice is `b`.
    private static func tap(_ choice: String, turn: Int) -> (text: String, state: JSON) {
        let result = choice == "unsure" ? "unsure" : (choice == "b" ? "correct" : "incorrect")
        let pick: JSON = ["choiceId": choice, "result": result]
        let step = turn == 0 ? 1 : 2
        if choice == "b" {
            return (step == 1 ? whyFirst : whySecond,
                    state(turn + 1, "finished", ["pick": pick, "practiceOffer": ["skill": skill],
                                                 "resolution": resolution(by: "student", "correct", step: step, firstTry: step == 1)]))
        }
        if step == 1 {
            let line = choice == "unsure" ? "That's okay: not being sure is a normal place to start."
                : "That would be true if there were oxygen left over."
            return (line, state(1, "open", ["step": 2, "pick": pick].merging(second) { $1 }))
        }
        return (whySecond + "\n\n" + whyFirst,
                state(2, "explained", ["pick": pick, "practiceOffer": ["skill": skill],
                                       "resolution": resolution(by: "student", "explained", step: 2)]))
    }

    private static let rebuttal = """
        Here is the other side: homework is where practice happens without anyone watching.

        If schools drop it, students who already get help at home keep practicing, and the others stop. \
        How would you make up for that?
        """

    private static func chat(_ body: JSON) -> [JSON] {
        let id = body["requestId"] as? String ?? ""
        let coach = body["coach"] as? JSON
        let mode = Self.mode
        var frames: [JSON]
        let text: String
        if let coach, let choice = coach["choiceId"] as? String {
            let tapped = tap(choice, turn: coach["turn"] as? Int ?? 0)
            text = tapped.text
            frames = [tapped.state.merging(["requestId": id]) { $1 }]
        } else {
            text = mode == "debate" ? rebuttal : answer
            // The server has no card for a debate or a discussion.
            frames = mode != "socratic" ? [] : [["type": "coach", "v": 1, "requestId": id, "messageId": "m1", "status": "open", "token": "t0",
                       "bankEligible": true, "skill": skill,
                       "card": ["cardId": "c1", "turn": 0].merging(first) { $1 }]]
        }
        frames = [["type": "delta", "text": text], ["type": "answer_done", "requestId": id, "messageId": "m1"]] + frames
        return frames + [["type": "complete", "reply": text, "mode": mode, "streak": 1, "requestId": id, "messageId": "m1"]]
    }

    /// CONTRACT-PASS2-3 "Early frame": the frame, the reply, the frame again.
    private static func supportChat(_ body: JSON) -> [(TimeInterval, JSON)] {
        let id = body["requestId"] as? String ?? ""
        let safety: JSON = ["type": "safety", "v": 1, "kind": "crisis"]
        let words = ["I'm really glad you told me. ", "That sounds heavy, and you don't have to carry it alone.\n\n",
                     "You can call or text 988 at any hour. ", "You can also text HOME to 741741. ",
                     "If you might be in danger right now, call 911.\n\n",
                     "Someone you trust can help too: a parent, a school counselor, a coach or a friend's parent. ",
                     "It can be as short as \u{201C}I'm not okay and I need to talk.\u{201D}\n\n",
                     "It's fine to stop reading here and reach out first. ",
                     "The homework will still be here, and none of it matters more than you do.\n\n",
                     "When you feel ready, tell me who you could talk to today."]
        let frames: [(TimeInterval, JSON)] = [(0.15, safety)] + words.map { (0.5, ["type": "delta", "text": $0]) }
        return frames + [(0.3, ["type": "answer_done", "requestId": id, "messageId": "m1"]), (0.1, safety),
                         (0.1, ["type": "complete", "reply": words.joined(), "mode": Self.mode,
                                "streak": 1, "requestId": id, "messageId": "m1", "safety": "crisis"])]
    }

    /// "Show steps" gives the answer away, so the card is over; "Explain
    /// simply" leaves it open.
    private static func help(_ body: JSON) -> JSON {
        let turn = (body["coach"] as? JSON)?["turn"] as? Int ?? 0
        let step = turn == 0 ? 1 : 2
        if body["kind"] as? String == "show_steps" {
            return ["text": "2H₂ + O₂ → 2H₂O.\n\n2 mol O₂ needs 4 mol H₂, and there are 5. Oxygen is used up first.",
                    "checked": false, "resolved": true,
                    "coach_state": state(turn + 1, "explained", ["resolution": resolution(by: "merc", "explained", step: step),
                                                           "practiceOffer": ["skill": skill]])]
        }
        let open = step == 1 ? first : second
        return ["text": "Think of a recipe: when one ingredient is gone, more of the other makes no more food.",
                "checked": false, "resolved": false,
                "coach_state": state(turn, "open", open.merging(["token": "t\(turn)h"]) { $1 })]
    }

    // MARK: - Practice

    /// Jobs made so far: the first problem is the unchecked one.
    nonisolated(unsafe) private static var jobs = 0
    private static let lock = NSLock()

    private static func item(_ job: Int) -> JSON {
        let checked = job > 1
        return ["itemToken": "s1.\(checked ? "checked" : "unchecked")-\(job)", "itemId": "i\(job)", "origin": "practice",
                "responseType": "single_choice", "genVersion": 1, "index": 0,
                "question": checked ? "9 mol H₂ reacts with 3 mol O₂. How much water forms?"
                    : "6 mol H₂ reacts with 2 mol O₂. Which one is used up first?",
                "choices": zip(["a", "b", "c"], checked ? ["3 mol", "6 mol", "9 mol"] : ["H₂", "O₂", "Neither"])
                    .map { ["id": $0, "label": $1] }]
    }

    private static func grade(_ body: JSON) -> JSON {
        let results = (body["submissions"] as? [JSON] ?? []).map { sent -> JSON in
            let checked = (sent["itemToken"] as? String ?? "").contains(".checked")
            let right = (sent["response"] as? JSON)?["choiceId"] as? String == "b"
            var result: JSON = ["submissionId": sent["submissionId"] ?? "", "origin": "practice", "status": "graded",
                                "correct": right, "eligible": true, "solution": checked ? "6 mol" : "O₂", "checked": checked,
                                "explanation": checked ? "3 mol O₂ makes 2 × 3 = 6 mol of water, and there is hydrogen to spare."
                                    : "2 mol O₂ needs 4 mol H₂, and there are 6."]
            if checked { result["steps"] = ["O₂ needs 2 × 3 = 6 mol H₂; there are 9.", "Water: 2 × 3 = 6 mol."] }
            return result
        }
        return ["results": results]
    }

    // MARK: - Routes

    enum Reply {
        case json(Int, JSON)
        /// Each frame after its wait in seconds.
        case stream([(TimeInterval, JSON)])
    }

    static func reply(to path: String, body: JSON) -> Reply {
        switch path {
        case "/api/chat":
            let arguments = ProcessInfo.processInfo.arguments
            let turn = lock.withLock { () -> Int in chats += 1; return chats }
            if turn == 1, arguments.contains(failsFirst) {
                return .stream([(0.3, ["type": "error", "error": "Something went wrong. Please try again."])])
            }
            if arguments.contains(support) { return .stream(supportChat(body)) }
            if isSlow { return .stream(paced(chat(body))) }
            // The fullest card takes a while, as a real one does.
            return .stream(chat(body).map { (isFullest && $0["type"] as? String == "coach" ? 4 : 0.15, $0) })
        case "/api/mode":
            mode = body["mode"] as? String ?? "socratic"
            return .json(200, ["mode": mode, "unlocked": true])
        case "/api/coach/help":
            return .json(200, help(body))
        case "/api/practice/jobs":
            let job = lock.withLock { () -> Int in jobs += 1; return jobs }
            return .json(202, ["jobId": "job-\(job)", "requested": 1, "status": "running"])
        case _ where path.hasPrefix("/api/practice/jobs/") && path.hasSuffix("/events"):
            let job = lock.withLock { jobs }
            let done: JSON = ["jobId": "job-\(job)", "status": "done", "requested": 1, "items": [item(job)], "short": false]
            var frames: [(TimeInterval, JSON)] = [(0.4, ["type": "item", "index": 0, "item": item(job)])]
            if job > 1 {
                frames += [(0.1, ["type": "checking", "index": 0]), (4, ["type": "checking_done", "index": 0])]
            }
            return .stream(frames + [(0.1, done.merging(["type": "done"]) { $1 })])
        case "/api/practice/grade":
            return .json(200, grade(body))
        case "/api/practice/feedback":
            return .json(200, ["verdict": "Not quite: compare how much of each one the reaction needs.",
                               "question": "How much H₂ does 1 mol of O₂ use?", "status": "open", "turn": 1, "token": "f1",
                               "choices": zip(["a", "b", "c"], ["1 mol", "2 mol", "3 mol"]).map { ["id": $0, "label": $1] }])
        case "/api/report":
            return .json(200, ["ok": true])
        default:
            return .json(404, ["error": "not_found"])
        }
    }
}

final class StubRelayProtocol: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { lock.withLock { stopped = true } }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let body = (try? JSONSerialization.jsonObject(with: Self.body(of: request))) as? StubRelay.JSON ?? [:]
        switch StubRelay.reply(to: path, body: body) {
        case .json(let status, let object):
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            // Merc's question after a miss is a model call, and takes its time.
            let pause = StubRelay.isSlow && path == "/api/practice/feedback" ? 2.5 : 0.4
            DispatchQueue.global().asyncAfter(deadline: .now() + pause) { [self] in
                begin(status, "application/json")
                send(data)
                finish()
            }
        case .stream(let frames):
            begin(200, "text/event-stream")
            sendNext(frames.map { pause, frame in
                (pause, (try? JSONSerialization.data(withJSONObject: frame)) ?? Data())
            }[...])
        }
    }

    /// One frame at a time: timers set together can fire out of order (a
    /// long one has seconds of leeway), and a card after `[DONE]` is lost.
    private func sendNext(_ frames: ArraySlice<(TimeInterval, Data)>) {
        guard let (pause, json) = frames.first else {
            send(Data("data: [DONE]\n\n".utf8))
            return finish()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + pause) { [self] in
            send(Data("data: ".utf8) + json + Data("\n\n".utf8))
            sendNext(frames.dropFirst())
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func begin(_ status: Int, _ type: String) {
        guard !isStopped, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": type]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    private func send(_ data: Data) {
        guard !isStopped else { return }
        client?.urlProtocol(self, didLoad: data)
    }

    private func finish() {
        guard !isStopped else { return }
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
#endif
