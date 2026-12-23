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

    static func client(identity: SessionIdentity) -> APIClient? {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubRelayProtocol.self]
        return APIClient(environment: .local, sessionIdentity: identity, sessionConfiguration: config)
    }

    // MARK: - The card

    typealias JSON = [String: Any]

    static let answer = "**4 mol H₂O**\n\n2 mol O₂ is used up first, and each mole of O₂ makes 2 mol of water."
    static let whyFirst = "Oxygen runs out first, so extra hydrogen has nothing left to react with."
    static let whySecond = "Each mole of O₂ makes 2 mol of water, so 2 mol makes 4 mol."
    static let first: JSON = card("If you added 3 mol more hydrogen and no oxygen, what would happen to the amount of water?",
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
        let one: JSON = ["correctChoiceId": "b", "correctLabel": "It would stay the same", "why": whyFirst]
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

    private static func chat(_ body: JSON) -> [JSON] {
        let id = body["requestId"] as? String ?? ""
        let coach = body["coach"] as? JSON
        let mode = body["mode"] as? String ?? "socratic"
        var frames: [JSON]
        let text: String
        if let coach, let choice = coach["choiceId"] as? String {
            let tapped = tap(choice, turn: coach["turn"] as? Int ?? 0)
            text = tapped.text
            frames = [tapped.state.merging(["requestId": id]) { $1 }]
        } else {
            text = answer
            frames = [["type": "coach", "v": 1, "requestId": id, "messageId": "m1", "status": "open", "token": "t0",
                       "bankEligible": true, "skill": skill,
                       "card": ["cardId": "c1", "turn": 0].merging(first) { $1 }]]
        }
        frames = [["type": "delta", "text": text], ["type": "answer_done", "requestId": id, "messageId": "m1"]] + frames
        return frames + [["type": "complete", "reply": text, "mode": mode, "streak": 1, "requestId": id, "messageId": "m1"]]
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
            return .stream(chat(body).map { (0.15, $0) })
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
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { [self] in
                begin(status, "application/json")
                send(data)
                finish()
            }
        case .stream(let frames):
            begin(200, "text/event-stream")
            var wait: TimeInterval = 0
            for (pause, frame) in frames {
                wait += pause
                let json = (try? JSONSerialization.data(withJSONObject: frame)) ?? Data()
                DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [self] in
                    send(Data("data: ".utf8) + json + Data("\n\n".utf8))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + wait + 0.05) { [self] in
                send(Data("data: [DONE]\n\n".utf8))
                finish()
            }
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
