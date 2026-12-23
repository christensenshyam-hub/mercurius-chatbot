import Foundation
import Testing
@testable import AppFeature
@testable import NetworkingKit
import ChatFeature
import PersistenceKit

@Suite("Usage events: when, and what reaches the wire")
@MainActor
struct UsageEventReporterTests {
    private actor Sender: UsageEventSending {
        var batches: [UsageEventBatch] = []
        var next: UsageEventDelivery = .done
        func answer(_ delivery: UsageEventDelivery) { next = delivery }
        func sendEvents(_ batch: UsageEventBatch) async -> UsageEventDelivery {
            batches.append(batch)
            return next
        }
        var events: [UsageEvent] { batches.flatMap(\.events) }
    }

    /// One install, whose age, agreement and clock the test sets.
    @MainActor
    private final class Install {
        let sender = Sender()
        let defaults = freshDefaults("usage")
        var band: AgeBand? = .teen13to17
        var consented = true
        // Tuesday 22 December 2026, 12:00 UTC.
        var now = Date(timeIntervalSince1970: 1_797_940_800)
        private(set) var reporter: UsageEventReporter!

        init(flagOn: Bool = true) { open(flagOn: flagOn) }

        func open(flagOn: Bool = true) {
            reporter = UsageEventReporter(flagOn: flagOn, sender: sender, defaults: defaults,
                                          band: { [unowned self] in band }, consented: { [unowned self] in consented },
                                          now: { [unowned self] in now }, delay: .seconds(3600))
        }

        func sent() async -> [UsageEvent] {
            await reporter.flush()
            return await sender.events
        }
    }

    private static let question = UsageEvent.questionSent(input: .typed, mode: .ask)

    enum Silence: CaseIterable { case flag, consent, under13, unknownAge, switchedOff }

    @Test("Without all four, nothing is kept for later or sent", arguments: Silence.allCases)
    func silent(why: Silence) async {
        let install = Install(flagOn: why != .flag)
        switch why {
        case .flag: break
        case .consent: install.consented = false
        case .under13: install.band = .under13
        case .unknownAge: install.band = nil
        case .switchedOff: install.reporter.setOn(false)
        }
        install.reporter.agreed(isFirstRun: true)
        install.reporter.report(Self.question)
        #expect(install.reporter.queue.waiting.isEmpty)
        // Allowed later: what happened before stays unsaid.
        install.band = .adult18plus
        install.consented = true
        if why == .switchedOff { install.reporter.setOn(true) }
        #expect(await install.sent().isEmpty)
        #expect(install.defaults.object(forKey: "usageEvents.firstWeek") == nil)
    }

    @Test("Turning it off drops what waits, and stays off after a relaunch and Delete my data")
    func offSwitch() async {
        let install = Install()
        install.reporter.report(Self.question)
        install.reporter.setOn(false)
        #expect(await install.sent().isEmpty)
        install.reporter.erase()
        install.open()
        #expect(!install.reporter.isSwitchedOn)
    }

    @Test("Weeks: once each, counted from the first open, on Mondays UTC")
    func weeks() async {
        let install = Install()
        install.reporter.agreed(isFirstRun: true)
        install.reporter.agreed(isFirstRun: true)
        install.reporter.report(Self.question)
        install.reporter.report(Self.question)
        #expect(await install.sent() == [.firstOpen, .onboardingStep(.agreed), .activeWeek(since: .w0),
                                         Self.question, Self.question])
        install.open()
        install.reporter.report(.reviewDone)
        #expect(await install.sent().suffix(1) == [.reviewDone])
        // Sunday night, then Monday, UTC.
        install.now = Date(timeIntervalSince1970: 1_797_940_800 + 5 * 86_400 + 11 * 3600)
        install.reporter.report(.practiceFinished)
        #expect(await install.sent().suffix(1) == [.practiceFinished])
        install.now.addTimeInterval(2 * 3600)
        install.reporter.report(.cardShown)
        install.reporter.report(.practiceFinished)
        #expect(await install.sent().suffix(3) == [.cardShown, .activeWeek(since: .w1), .practiceFinished])
    }

    @Test("An install from before events, and one that deleted its data, say so")
    func beforeEvents() async {
        let install = Install()
        install.reporter.agreed(isFirstRun: false)
        install.reporter.report(Self.question)
        #expect(await install.sent() == [.activeWeek(since: .beforeEvents), Self.question])
        install.reporter.erase()
        #expect(install.defaults.object(forKey: "usageEvents.lastWeek") == nil)
        install.reporter.report(Self.question)
        #expect(await install.sent().suffix(2) == [.activeWeek(since: .beforeEvents), Self.question])
    }

    @Test("Certainly not stored: it goes again, week included. Anything else: once")
    func retry() async {
        let install = Install()
        await install.sender.answer(.notStored)
        install.reporter.report(Self.question)
        await install.reporter.flush()
        #expect(install.reporter.queue.waiting == [.activeWeek(since: .beforeEvents), Self.question])
        #expect(install.defaults.object(forKey: "usageEvents.lastWeek") == nil)
        await install.sender.answer(.done)
        await install.reporter.flush()
        #expect(install.reporter.queue.waiting.isEmpty)
        #expect(await install.sender.batches.count == 2)
        #expect(install.defaults.object(forKey: "usageEvents.lastWeek") != nil)
    }

    // MARK: - On the wire, through the app's own composition root

    private static let secret = "invented essay about my grandmother Odalys"
    private static let reply = "Photosynthesis turns light into sugar."

    private func device(age: String = "15") async -> Device {
        let device = Device()
        await device.gate.start()
        _ = device.type(age: age)
        #expect(device.gate.agree())
        device.app.usage.agreed(isFirstRun: true)
        return device
    }

    private func ask(_ device: Device, safety: String? = nil, photo: Data? = nil) async -> ChatViewModel {
        let kind = safety.map { #","safety":"\#($0)""# } ?? ""
        RecordingURLProtocol.answerChat(on: device.host, with: [
            #"{"type":"delta","text":"\#(Self.reply)"}"#,
            #"{"type":"complete","reply":"\#(Self.reply)","mode":"socratic","streak":1\#(kind)}"#, "[DONE]",
        ].map { "data: \($0)\n\n" }.joined())
        let app = device.app!
        let model = ChatViewModel(apiClient: app.apiClient, sessionIdentity: app.sessionIdentity,
                                  store: device.chatStore, streakStore: app.streakStore,
                                  achievementStore: app.achievementStore)
        model.configureTelemetry(app.coachTelemetry)
        model.startNewConversation()
        model.draft = Self.secret
        model.send()
        _ = await eventually { model.phase == .idle && model.messages.count >= 2 }
        return model
    }

    @Test("No event body holds a message, topic, subject, photo or id")
    func wire() async throws {
        let device = await device()
        _ = await ask(device)
        // Saved topics, a test date and a photo question are in play too.
        device.app.studyBank.setSaving(true)
        // (The Mac has no Study: there the event is reported by hand.)
        if let reviews = device.app.studyLauncher.reviews {
            reviews.setTest(subject: "Biology", on: Date().addingTimeInterval(10 * 86_400))
        } else {
            device.app.coachTelemetry.report(.testDateSet)
        }
        device.app.coachTelemetry.record(.newQuestion, ["photo": "yes", "mode": "ask", "topic": "Mitosis"])
        device.app.coachTelemetry.report(.practiceStarted)
        await device.app.usage.flush()

        let sent = RecordingURLProtocol.bodies(to: device.host, path: "/api/events")
        #expect(!sent.isEmpty)
        let id = try #require(device.sessionID)
        for request in sent {
            let text = String(decoding: request.body, as: UTF8.self)
            #expect(text.contains(#""e":"question_sent""#) && text.contains(#""input":"photo""#))
            #expect(text.contains("test_date_set"))
            for word in Self.secret.split(separator: " ") + Self.reply.split(separator: " ") where word.count > 5 {
                #expect(!text.localizedCaseInsensitiveContains(word), "\(word)")
            }
            for private_ in ["Biology", "Mitosis", id, "2026"] { #expect(!text.contains(private_)) }
            // Only what the vocabulary allows.
            let body = try #require(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
            #expect(Set(body.keys) == ["v", "events"])
            #expect(!request.headers.keys.contains { ["x-session-id", "cookie", "x-request-id", "x-trace-id"].contains($0.lowercased()) })
            #expect(!request.headers.values.contains { $0.contains(id) })
        }
    }

    @Test("A crisis or an under-13 turn sends no event about itself", arguments: ["crisis", "under_13", "refused"])
    func safetyTurns(kind: String) async {
        let device = await device()
        await device.app.usage.flush()
        let before = RecordingURLProtocol.bodies(to: device.host, path: "/api/events").count
        #expect(before == 1)
        _ = await ask(device, safety: kind)
        await device.app.usage.flush()
        let sent = RecordingURLProtocol.bodies(to: device.host, path: "/api/events")
        // The recorder refuses connections, so the first batch comes back
        // once: nothing new may be in it.
        #expect(!sent.dropFirst(before).contains { String(decoding: $0.body, as: UTF8.self).contains("question_sent") })
        #expect(!sent.contains { String(decoding: $0.body, as: UTF8.self).contains("answer_shown") })
    }

    @Test("Before the agreement nothing is recorded; under 13, nothing ever is")
    func gate() async {
        let device = Device()
        await device.gate.start()
        device.app.usage.report(Self.question)
        await device.app.usage.flush()
        #expect(device.requests.isEmpty && device.app.usage.queue.waiting.isEmpty)
        _ = device.type(age: "11")
        device.app.usage.report(Self.question)
        await device.app.usage.flush()
        #expect(device.requests.isEmpty)
        #expect(!device.app.usage.isOffered)
    }
}
