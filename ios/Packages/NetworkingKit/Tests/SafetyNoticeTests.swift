import Foundation
import Testing
@testable import NetworkingKit

/// `safety_v1`: the frame and `complete.safety`, however they arrive.
@Suite("Safety frame")
struct SafetyNoticeTests {

    private func notice(_ payload: String) throws -> SafetyNotice? {
        guard let event = try parseChatEvent(from: payload) else { return nil }
        guard case .safety(let notice) = event else { Issue.record("not a safety event: \(event)"); return nil }
        return notice
    }

    @Test("Each kind the contract names")
    func kinds() throws {
        let crisis = try #require(try notice(#"{"type":"safety","v":1,"kind":"crisis"}"#))
        #expect(crisis.needsSupport)
        #expect(!crisis.saysUnder13)
        let young = try #require(try notice(#"{"type":"safety","v":1,"kind":"under_13"}"#))
        #expect(!young.needsSupport)
        #expect(young.saysUnder13)
        let refused = try #require(try notice(#"{"type":"safety","v":1,"kind":"refused"}"#))
        #expect(refused == SafetyNotice(kind: .refused))
        #expect(!refused.needsSupport)
        #expect(!refused.saysUnder13)
    }

    @Test("Crisis from a student who also said they are under 13")
    func both() throws {
        let both = try #require(try notice(#"{"type":"safety","v":1,"kind":"crisis","under13":true}"#))
        #expect(both.needsSupport)
        #expect(both.saysUnder13)
        // Beside anything else the flag means nothing.
        #expect(try notice(#"{"type":"safety","v":1,"kind":"refused","under13":true}"#)?.saysUnder13 == false)
    }

    @Test("A frame that can't be read, or a kind from a newer server, is skipped, never thrown", arguments: [
        #"{"type":"safety"}"#,
        #"{"type":"safety","v":1,"kind":null}"#,
        #"{"type":"safety","v":1,"kind":7}"#,
        #"{"type":"safety","v":1,"kind":["crisis"]}"#,
        #"{"type":"safety","v":1,"kind":"worried"}"#,
        #"{"type":"safety","v":1,"kind":"CRISIS"}"#
    ])
    func badFrames(_ payload: String) throws {
        #expect(try notice(payload) == nil)
    }

    @Test("Fields of the wrong type and unknown ones don't lose a crisis")
    func lenient() throws {
        let odd = #"{"type":"safety","v":"two","kind":"crisis","under13":"yes","more":{"a":1}}"#
        #expect(try notice(odd) == SafetyNotice(kind: .crisis))
    }

    @Test("complete.safety is read, and a bad one keeps the reply", arguments: [
        (#""crisis""#, SafetyNotice.Kind.crisis),
        (#""under_13""#, .under13),
        (#""refused""#, .refused),
        (#""later""#, nil),
        ("3", nil),
        ("null", nil),
        (#"{"kind":"crisis"}"#, nil)
    ] as [(String, SafetyNotice.Kind?)])
    func complete(_ raw: String, _ kind: SafetyNotice.Kind?) throws {
        let payload = #"{"type":"complete","reply":"Hi.","mode":"socratic","safety":"# + raw + "}"
        guard case .complete(let response)? = try parseChatEvent(from: payload) else {
            Issue.record("no reply"); return
        }
        #expect(response.reply == "Hi.")
        #expect(response.safety == kind)
    }

    @Test("A server from before safety_v1 says nothing")
    func olderServer() throws {
        guard case .complete(let response)? = try parseChatEvent(
            from: #"{"type":"complete","reply":"Hi.","mode":"debate","streak":2}"#) else {
            Issue.record("no reply"); return
        }
        #expect(response.safety == nil)
    }

    @Test("Declared on every chat request, with and without coaching")
    func capability() {
        #expect(ClientCapabilities.tokens(coach: false).contains("safety_v1"))
        #expect(ClientCapabilities.tokens(coach: true).contains("safety_v1"))
    }
}
