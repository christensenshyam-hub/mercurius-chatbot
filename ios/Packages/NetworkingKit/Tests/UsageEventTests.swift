import Foundation
import Testing
@testable import NetworkingKit

@Suite("Content-free usage events")
struct UsageEventTests {
    private let on = UsageEventPolicy(flagOn: true, consented: true, ageBand: .teen, switchedOn: true)

    private func fields(_ event: UsageEvent) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(event))
        return try #require(object as? [String: Any])
    }

    /// The vocabulary block in docs/r2-fixes/EVENTS.md.
    private func documented() throws -> [String: [String: [String]]] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("docs/r2-fixes/EVENTS.md"), encoding: .utf8)
        let block = try #require(text.components(separatedBy: "```json\n").dropFirst().first?
            .components(separatedBy: "```").first)
        return try JSONDecoder().decode([String: [String: [String]]].self, from: Data(block.utf8))
    }

    @Test("Every event encodes to listed words only: no payload can hold message text")
    func scanEveryPayload() throws {
        let vocabulary = try documented()
        for event in UsageEvent.all {
            var fields = try fields(event)
            let first = fields.removeValue(forKey: "e") as? String
            let name = try #require(first)
            let allowed = try #require(vocabulary[name], "\(name) is not in EVENTS.md")
            #expect(Set(fields.keys) == Set(allowed.keys), "\(name)")
            for (key, value) in fields {
                let word = try #require(value as? String)
                #expect(allowed[key]?.contains(word) == true, "\(name).\(key)=\(word)")
                #expect(word.range(of: "^[a-z0-9_]{1,13}$", options: .regularExpression) != nil)
            }
        }
    }

    @Test("The list is complete: every name, and every documented value, comes up")
    func complete() throws {
        #expect(UsageEvent.all.count == 51)
        #expect(Set(UsageEvent.all).count == 51)
        #expect(Set(UsageEvent.all.map(\.name)) == Set(UsageEvent.Name.allCases))
        let vocabulary = try documented()
        #expect(Set(vocabulary.keys) == Set(UsageEvent.Name.allCases.map(\.rawValue)))
        var sent: [String: [String: Set<String>]] = [:]
        for event in UsageEvent.all {
            for (key, value) in try fields(event) where key != "e" {
                sent[event.name.rawValue, default: [:]][key, default: []].insert(value as? String ?? "")
            }
        }
        for (name, keys) in vocabulary {
            for (key, values) in keys { #expect(sent[name]?[key] == Set(values), "\(name).\(key)") }
        }
    }

    @Test("Every detail an event carries is a fixed list: no String, number, id or date inside")
    func onlyFixedLists() {
        func check(_ value: Any, in event: UsageEvent) {
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .tuple {
                mirror.children.forEach { check($0.value, in: event) }
            } else {
                #expect(value is any CaseIterable, "\(event) carries \(type(of: value))")
            }
        }
        for event in UsageEvent.all {
            Mirror(reflecting: event).children.forEach { check($0.value, in: event) }
        }
    }

    @Test("The body is the documented shape")
    func body() throws {
        let batch = UsageEventBatch(events: [.questionSent(input: .typed, mode: .ask), .answerShown(latency: .from2to5s)])
        let expected = #"{"events":[{"e":"question_sent","input":"typed","mode":"ask"},{"e":"answer_shown","latency":"2_5s"}],"v":1}"#
        #expect(String(decoding: try batch.body(), as: UTF8.self) == expected)
        let longest = UsageEvent.questionSent(input: .typed, mode: .discussion)
        let full = UsageEventBatch(events: Array(repeating: longest, count: UsageEventBatch.maxEvents))
        #expect(try full.body().count < 5_000)
    }

    static let buckets: [(Double, UsageEvent.Latency)] = [
        (0, UsageEvent.Latency.under2s), (1.99, .under2s), (2, .from2to5s), (5, .from5to10s), (10, .from10to20s),
        (20, .from20to45s), (45, .over45s), (900, .over45s), (-3, .under2s),
    ]

    @Test("Latency buckets", arguments: buckets)
    func latency(seconds: Double, bucket: UsageEvent.Latency) {
        #expect(UsageEvent.Latency(seconds: seconds) == bucket)
    }

    @Test("Weeks since the first open")
    func weeks() {
        #expect(UsageEvent.WeeksSince(weeks: 0) == .w0)
        #expect(UsageEvent.WeeksSince(weeks: 12) == .w12)
        #expect(UsageEvent.WeeksSince(weeks: 13) == .over12)
        #expect(UsageEvent.WeeksSince(weeks: -1) == .w0, "the clock was moved back")
    }

    @Test("Nothing without the flag, consent, a band of 13 or over, and the switch")
    func policy() {
        for flag in [true, false] {
            for consent in [true, false] {
                for band in [UsageEventPolicy.AgeBand.unknown, .under13, .teen, .adult] {
                    for switched in [true, false] {
                        let policy = UsageEventPolicy(flagOn: flag, consented: consent, ageBand: band, switchedOn: switched)
                        let expected = flag && consent && switched && (band == .teen || band == .adult)
                        var queue = UsageEventQueue()
                        queue.record(.cardShown, policy: policy)
                        #expect(policy.allows == expected)
                        #expect(queue.waiting.isEmpty == !expected)
                    }
                }
            }
        }
    }

    @Test("Turning events off throws away what was waiting, on every call")
    func offClears() {
        var off = on
        off.switchedOn = false
        var full = UsageEventQueue()
        full.record(.cardShown, policy: on)
        let batch = UsageEventBatch(events: [.cardFailed])

        var queue = full
        queue.record(.reviewDone, policy: off)
        #expect(queue.waiting.isEmpty)
        queue = full
        #expect(queue.nextBatch(policy: off) == nil)
        #expect(queue.waiting.isEmpty)
        queue = full
        queue.restore(batch, policy: off)
        #expect(queue.waiting.isEmpty)
    }

    @Test("The queue is bounded, sends in order, and can take a batch back")
    func bounded() throws {
        var queue = UsageEventQueue()
        queue.record(.firstOpen, policy: on)
        for _ in 0..<UsageEventQueue.limit { queue.record(.cardShown, policy: on) }
        #expect(queue.waiting.count == UsageEventQueue.limit)
        #expect(!queue.waiting.contains(.firstOpen), "the oldest goes first")

        queue.clear()
        queue.record(.firstOpen, policy: on)
        for _ in 0..<60 { queue.record(.cardShown, policy: on) }
        let taken = queue.nextBatch(policy: on)
        let batch = try #require(taken)
        #expect(batch.events.count == 50)
        #expect(batch.events.first == .firstOpen)
        #expect(queue.waiting.count == 11)
        queue.restore(batch, policy: on)
        #expect(queue.waiting.count == 61)
        #expect(queue.waiting.first == .firstOpen)
        queue.clear()
        #expect(queue.nextBatch(policy: on) == nil)
    }
}
