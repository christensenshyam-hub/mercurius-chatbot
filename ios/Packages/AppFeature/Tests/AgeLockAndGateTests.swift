import Foundation
import Testing
@testable import AppFeature
@testable import NetworkingKit
import ChatFeature
import CurriculumFeature
@testable import DailyDebateFeature
import EngagementFeature
import PersistenceKit
import SettingsFeature

// The age screen, the under-13 stop and "Not now", driven through the same
// `AppGate` / `AgeLock` calls the buttons make, on the app's real composition
// root, with every request it would send recorded.

/// A Keychain that can refuse, as a locked one does before the first unlock.
final class FlakyKeychain: KeychainStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    private var refusals = 0
    private(set) var writes = 0
    private var writesRefused = false

    static let locked = Keychain.KeychainError.unhandled(status: -25308)

    var values: [String: String] { lock.withLock { items } }

    func refuse(next count: Int) { lock.withLock { refusals = count } }

    func refuseWrites(_ refuse: Bool) { lock.withLock { writesRefused = refuse } }

    private func check() throws {
        guard refusals > 0 else { return }
        refusals -= 1
        throw Self.locked
    }

    func set(_ value: String, for key: String) throws {
        try lock.withLock {
            try check()
            if writesRefused { throw Self.locked }
            items[key] = value
            writes += 1
        }
    }

    func get(_ key: String) throws -> String {
        try lock.withLock {
            try check()
            guard let value = items[key] else { throw Keychain.KeychainError.itemNotFound }
            return value
        }
    }

    func delete(_ key: String) throws {
        try lock.withLock { try check(); items[key] = nil }
    }
}

/// Records every request the app's client starts, and fails it at once: no
/// test here touches a network. One host per test world, so parallel suites
/// never mix.
final class RecordingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [String: [String]] = [:]
    nonisolated(unsafe) private static var sent: [String: [(path: String, headers: [String: String], body: Data)]] = [:]
    nonisolated(unsafe) private static var chatReplies: [String: String] = [:]
    nonisolated(unsafe) private static var refusals: [String: String] = [:]

    static func requests(to host: String) -> [String] { lock.withLock { seen[host] ?? [] } }

    /// What was sent to one path: headers and body.
    static func bodies(to host: String, path: String) -> [(headers: [String: String], body: Data)] {
        lock.withLock { (sent[host] ?? []).filter { $0.path == path }.map { ($0.headers, $0.body) } }
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return data
    }

    /// What POST /api/chat on `host` streams back. Anything else still fails.
    static func answerChat(on host: String, with stream: String) { lock.withLock { chatReplies[host] = stream } }

    /// What any other POST on `host` is refused with (503).
    static func refuse(on host: String, with body: String) { lock.withLock { refusals[host] = body } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        if let url = request.url, let host = url.host {
            let body = Self.body(of: request)
            Self.lock.withLock {
                Self.seen[host, default: []].append("\(request.httpMethod ?? "?") \(url.path)")
                Self.sent[host, default: []].append((url.path, request.allHTTPHeaderFields ?? [:], body))
            }
        }
        if let url = request.url, url.path == "/api/chat", let host = url.host,
           let stream = Self.lock.withLock({ Self.chatReplies[host] }),
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                          headerFields: ["Content-Type": "text/event-stream"]) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(stream.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let url = request.url, request.httpMethod == "POST", let host = url.host,
           let body = Self.lock.withLock({ Self.refusals[host] }),
           let response = HTTPURLResponse(url: url, statusCode: 503, httpVersion: "HTTP/1.1",
                                          headerFields: ["Content-Type": "application/json"]) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
    }
}

/// One device: its Keychain items, its defaults, and the app launched on it.
@MainActor
final class Device {
    let host = "gate-\(UUID().uuidString.lowercased()).test"
    let sessionKeychain = FlakyKeychain()
    let ageKeychain = FlakyKeychain()
    private(set) var defaults = freshDefaults("gate")
    let chatStore = InMemoryChatStore()
    var policy = UnderThirteenPolicy.current
    var flags = R2Flags()
    private(set) var app: AppEnvironment!

    init() { relaunch() }

    /// The app is closed and opened again.
    func relaunch() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        app = AppEnvironment(
            environment: APIEnvironment(baseURL: URL(string: "https://\(host)")!),
            chatStore: chatStore, studyStore: nil,
            seams: .init(sessionConfiguration: configuration, sessionKeychain: sessionKeychain,
                         ageKeychain: ageKeychain, gateDefaults: defaults, policy: policy,
                         ageRetryDelay: .zero, flags: flags))
    }

    /// The app is deleted and installed again: its defaults go, the Keychain
    /// items stay (as on iOS).
    func reinstall() {
        defaults = freshDefaults("gate")
        relaunch()
    }

    var gate: AppGate { app.gate }
    var requests: [String] { RecordingURLProtocol.requests(to: host) }
    var sessionID: String? { sessionKeychain.values["session_id"] }

    /// What the stop screen shows a parent, and only there.
    var idForParent: String? { gate.idKeptBehindStop }

    var showsStop: Bool {
        OnboardingFlow.initialStep(for: .full, band: gate.ageLock.band, consentCurrent: gate.consentIsCurrent)
            == .underThirteen
    }

    var showsGate: Bool {
        AppEntryView.gateShowsAtLaunch(defaults: defaults, isStopped: gate.ageLock.isStopped)
    }

    /// The age screen's Continue, as `AgeStep.submit` and `OnboardingFlow`
    /// run it: the typed text becomes a band, and only the band goes on.
    func type(age: String) -> OnboardingFlow.Step? {
        guard let band = AgeEntry.band(from: age) else { return nil }
        gate.ageLock.record(band)
        return OnboardingFlow.step(afterAge: band)
    }

    /// Everything in the app that talks to the server on its own, plus what a
    /// student could set off, all tried at once.
    func tryEveryRequest() async {
        let app = app!
        await app.seedStreakIfNeeded()
        await app.reseedStreakIfStale()
        await app.progressSync.pullOnLaunch()
        await app.coachFlag.refresh(using: { try await app.apiClient.coachConfig() })
        await app.lessonPlayerFlag.refresh(using: { try await app.apiClient.lessonPlayerConfig() })
        try? await app.apiClient.deleteSession(sessionId: "test-session-id-0001")
        _ = try? await app.apiClient.dailyDebateToday(sessionId: "test-session-id-0001", timeZone: "America/New_York")
        _ = try? await app.apiClient.startDailyDebate(sessionId: "test-session-id-0001", puzzleNumber: 1, side: .for,
                                                      timeZone: "America/New_York")
        _ = try? await app.apiClient.submitDailyDebateRound(sessionId: "test-session-id-0001", puzzleNumber: 1, round: 1,
                                                            argument: "hello", timeZone: "America/New_York")
        await app.apiClient.tallyDailyDebate(.viewed, timeZone: "America/New_York")
        for try await _ in app.apiClient.streamChat(
            messages: [ChatMessageDTO(role: "user", content: "hello")], sessionId: "test-session-id-0001",
            responseMode: .balanced, imageId: nil).swallowingErrors() {}
    }

    /// Every value this test's stores hold, for scanning.
    var storedValues: [String] {
        Array(ageKeychain.values.values) + defaults.dictionaryRepresentation()
            .filter { ["consentVersion", "hasSeenOnboarding", "ageBlockedAt"].contains($0.key) || $0.key.contains("age_") }
            .filter { $0.key != "consentVersion" }
            .map { "\($0.value)" }
    }
}

private extension AsyncThrowingStream where Failure == Error, Element: Sendable {
    func swallowingErrors() -> AsyncStream<Element> {
        AsyncStream { continuation in
            Task {
                do { for try await element in self { continuation.yield(element) } } catch {}
                continuation.finish()
            }
        }
    }
}

@Suite("Age entry: what counts as an age")
struct AgeEntryTests {

    @Test("The bands' edges", arguments: [
        ("1", AgeBand.under13), ("12", .under13), ("13", .teen13to17), ("17", .teen13to17),
        ("18", .adult18plus), ("120", .adult18plus),
    ])
    func edges(typed: String, band: AgeBand) {
        #expect(AgeEntry.band(from: typed) == band)
    }

    @Test("Not an age: a neutral error, never a band", arguments: [
        "", " ", "0", "121", "300", "-5", "12.5", "12,5", "twelve", "1 5", "\u{FF11}\u{FF12}a", "99999999999999999999999", "½", "Ⅻ",
    ])
    func rejected(typed: String) {
        #expect(AgeEntry.band(from: typed) == nil)
    }

    @Test("Digits of other scripts, spaces around, leading zeros and direction marks are fine", arguments: [
        ("١٥", AgeBand.teen13to17), ("۱۲", .under13), ("१६", .teen13to17), ("２０", .adult18plus),
        (" 15 \n", .teen13to17), ("015", .teen13to17), ("\u{200F}15\u{200E}", .teen13to17),
    ])
    func otherScripts(typed: String, band: AgeBand) {
        #expect(AgeEntry.band(from: typed) == band)
    }

    @Test("Continue waits only for something typed, whatever it is")
    func emptiness() {
        #expect(AgeEntry.isEmpty(""))
        #expect(AgeEntry.isEmpty("  "))
        #expect(!AgeEntry.isEmpty("7"))
        #expect(!AgeEntry.isEmpty("x"))
    }

    @Test("What is stored is a word: no digit, for any band")
    func storedValues() {
        for band in AgeBand.allCases {
            #expect(band.storedValue.rangeOfCharacter(from: .decimalDigits) == nil)
            #expect(AgeBand(storedValue: band.storedValue) == band)
        }
        #expect(AgeBand(storedValue: "15") == nil)
    }
}

@Suite("Under 13, Not now, and agreeing: IDs and requests")
@MainActor
struct GateSilenceTests {

    @Test("An age under 13: the stop, no ID and no request, also after a relaunch and a reinstall")
    func underThirteen() async {
        let device = Device()
        await device.gate.start()
        #expect(device.showsGate)
        #expect(device.type(age: "12") == .underThirteen)
        #expect(device.gate.ageLock.isStopped && device.gate.ageLock.isStopStored)

        for step in ["now", "relaunch", "reinstall", "relaunch again"] {
            if step.hasPrefix("relaunch") { device.relaunch() }
            if step == "reinstall" { device.reinstall() }
            if step != "now" { await device.gate.start() }
            #expect(device.showsStop && device.showsGate, "\(step)")
            await device.tryEveryRequest()
            #expect(device.requests.isEmpty, "\(step): \(device.requests)")
            #expect(device.sessionID == nil, "\(step)")
            #expect(device.idForParent == nil, "no ID, so no note to a parent (\(step))")
            #expect(device.sessionKeychain.writes == 0, "\(step)")
            #expect(!device.gate.agree(), "no way past the stop (\(step))")
            #expect(!device.gate.consentIsCurrent, "\(step)")
        }
    }

    @Test("Before anything is answered: no ID and no request")
    func freshInstall() async {
        let device = Device()
        await device.gate.start()
        await device.tryEveryRequest()
        #expect(device.requests.isEmpty)
        #expect(device.sessionID == nil)
        #expect(device.ageKeychain.writes == 0, "reading the band writes nothing")
    }

    @Test("Not now: no ID and no request, and the agreement can still be given later")
    func notNow() async {
        let device = Device()
        await device.gate.start()
        #expect(device.type(age: "15") == .disclosure)
        device.gate.notNow()
        await device.tryEveryRequest()
        #expect(device.requests.isEmpty)
        #expect(device.sessionID == nil)

        device.relaunch()
        await device.gate.start()
        await device.tryEveryRequest()
        #expect(device.requests.isEmpty)
        #expect(device.sessionID == nil)
        #expect(OnboardingFlow.stepAfterMeet(band: device.gate.ageLock.band) == .disclosure, "not asked again")

        #expect(device.gate.agree())
        #expect(device.sessionID != nil)
    }

    @Test("Agreeing makes an ID, records consent and lets requests out; the ID survives a relaunch")
    func agree() async throws {
        let device = Device()
        await device.gate.start()
        #expect(device.type(age: "15") == .disclosure)
        #expect(device.sessionID == nil, "an age alone makes no ID")
        #expect(device.gate.agree())
        let id = try #require(device.sessionID)
        #expect(SessionIdentity.isValid(id))
        #expect(device.gate.consentIsCurrent)
        // The recorder works: the same calls that were silent above now land.
        await device.tryEveryRequest()
        #expect(!device.requests.isEmpty)

        device.relaunch()
        await device.gate.start()
        #expect(device.sessionID == id)
        #expect(try device.app.sessionIdentity.current() == id)
    }

    @Test("The number typed is stored nowhere", arguments: ["7", "12", "13", "16", "18", "45"])
    func numberIsNeverStored(typed: String) async {
        let device = Device()
        await device.gate.start()
        _ = device.type(age: typed)
        #expect(device.ageKeychain.values.count == 1)
        for value in device.storedValues {
            #expect(!value.contains(typed), "\(value)")
            #expect(value.rangeOfCharacter(from: .decimalDigits) == nil, "\(value)")
        }
    }

    @Test("An install that agreed before bands existed keeps its ID, isn't asked and isn't stopped")
    func existingInstall() async throws {
        let device = Device()
        try device.sessionKeychain.set("existing-session-id-0001", for: "session_id")
        device.defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        device.defaults.set(true, forKey: OnboardingFlow.storageKey)
        await device.gate.start()
        #expect(!device.showsGate)
        #expect(device.gate.ageLock.band == nil)
        #expect(device.ageKeychain.writes == 0)
        #expect(try device.app.sessionIdentity.current() == "existing-session-id-0001")
    }

    @Test("An ID already on the device when an age under 13 is typed stays put, unused, for a parent to copy")
    func existingIDUnderThirteen() async throws {
        let id = "existing-session-id-0001"
        let device = Device()
        try device.sessionKeychain.set(id, for: "session_id")
        await device.gate.start()
        #expect(device.idForParent == nil, "only behind the stop")
        _ = device.type(age: "9")

        for step in ["now", "relaunch", "reinstall"] {
            if step == "relaunch" { device.relaunch() }
            if step == "reinstall" { device.reinstall() }
            if step != "now" { await device.gate.start() }
            #expect(device.sessionID == id, "\(step)")
            #expect(device.idForParent == id, "\(step)")
            #expect(throws: SessionIdentity.IdentityError.notPermitted) { try device.app.sessionIdentity.current() }
            await device.tryEveryRequest()
            #expect(device.requests.isEmpty, "\(step): \(device.requests)")
        }
    }

    @Test("An ID the Keychain couldn't read when the stop came up is found when the app comes forward")
    func unreadableIDBehindStop() async throws {
        let device = Device()
        try device.sessionKeychain.set("existing-session-id-0001", for: "session_id")
        await device.gate.start()
        device.gate.readIDKeptBehindStop()
        #expect(device.idForParent == nil, "only behind the stop")
        device.sessionKeychain.refuse(next: 1)
        _ = device.type(age: "9")
        #expect(device.idForParent == nil)
        device.gate.readIDKeptBehindStop()
        #expect(device.idForParent == "existing-session-id-0001")
        #expect(device.sessionKeychain.writes == 1, "reading writes nothing")
    }

    @Test("Withdrawing forgets a 13-or-over range, so coming back asks again")
    func withdrawalForgetsBand() async {
        let device = Device()
        await device.gate.start()
        _ = device.type(age: "15")
        #expect(device.gate.agree())
        device.gate.withdrawConsent()
        #expect(device.gate.ageLock.band == nil)
        #expect(device.ageKeychain.values.isEmpty)
        #expect(!device.gate.consentIsCurrent)
        #expect(!device.app.sessionIdentity.isPermitted)
    }

    @Test("If the ID can't be stored, agreeing records nothing and says why")
    func agreeFails() async {
        let device = Device()
        await device.gate.start()
        _ = device.type(age: "15")
        device.sessionKeychain.refuse(next: 1)
        #expect(!device.gate.agree())
        #expect(device.gate.failure == AppGate.idUnavailable)
        #expect(!device.gate.consentIsCurrent)
        #expect(!device.app.sessionIdentity.isPermitted)
        // Trying again works.
        await device.gate.start()
        #expect(device.gate.failure == nil)
        #expect(device.gate.agree())
    }
}

@Suite("The age range's Keychain item")
@MainActor
struct AgeLockStoreTests {

    @Test("It has its own service and account, apart from the session ID")
    func ownItem() {
        #expect(AgeBandStore.service == "com.mayoailiteracy.mercurius.age")
        #expect(AgeBandStore.key == "age_band")
    }

    @Test("A Keychain that can't be read is unknown, not an adult: nothing opens, nothing is written, a retry works")
    func unreadable() async throws {
        let device = Device()
        try device.sessionKeychain.set("existing-session-id-0001", for: "session_id")
        device.defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        try device.ageKeychain.set(AgeBand.under13.storedValue, for: AgeBandStore.key)
        let writes = device.ageKeychain.writes
        device.ageKeychain.refuse(next: 3)
        await device.gate.start()
        #expect(device.gate.failure == AppGate.ageUnreadable)
        #expect(device.gate.ageLock.band == nil)
        await device.tryEveryRequest()
        #expect(device.requests.isEmpty)
        #expect(device.ageKeychain.writes == writes)

        await device.gate.start()
        #expect(device.gate.failure == nil)
        #expect(device.gate.ageLock.band == .under13)
        #expect(!device.app.sessionIdentity.isPermitted)
    }

    @Test("One refused read is retried without bothering the student")
    func retries() async throws {
        let device = Device()
        try device.ageKeychain.set(AgeBand.teen13to17.storedValue, for: AgeBandStore.key)
        device.ageKeychain.refuse(next: 2)
        await device.gate.start()
        #expect(device.gate.failure == nil)
        #expect(device.gate.ageLock.band == .teen13to17)
    }

    @Test("A value no version wrote asks again; it never opens the app")
    func unknownValue() async throws {
        let device = Device()
        try device.ageKeychain.set("21", for: AgeBandStore.key)
        await device.gate.start()
        #expect(device.gate.ageLock.band == nil)
        #expect(OnboardingFlow.stepAfterMeet(band: device.gate.ageLock.band) == .age)
    }

    @Test("A stop the Keychain refuses to store still holds, says so honestly, and is stored on the next try")
    func refusedWrite() async {
        let device = Device()
        await device.gate.start()
        device.ageKeychain.refuse(next: 1)
        _ = device.type(age: "10")
        #expect(device.gate.ageLock.isStopped)
        #expect(!device.gate.ageLock.isStopStored)
        device.gate.ageLock.saveIfNeeded()
        #expect(device.gate.ageLock.isStopStored)
        #expect(device.ageKeychain.values[AgeBandStore.key] == AgeBand.under13.storedValue)
    }

    @Test("A 7-day stop from an older version still in force becomes the under-13 band")
    func migratesActiveBlock() async {
        let device = Device()
        device.defaults.set(Date().timeIntervalSince1970 - 3600, forKey: LegacyAgeBlock.storageKey)
        device.defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        await device.gate.start()
        #expect(device.gate.ageLock.isStopStored)
        #expect(device.ageKeychain.values[AgeBandStore.key] == AgeBand.under13.storedValue)
        #expect(device.defaults.object(forKey: LegacyAgeBlock.storageKey) == nil)
        #expect(!device.gate.consentIsCurrent)
        #expect(!device.app.sessionIdentity.isPermitted)
    }

    @Test("The old marker stays until the band that replaces it is stored")
    func migrationWaitsForTheWrite() async {
        let device = Device()
        device.defaults.set(Date().timeIntervalSince1970, forKey: LegacyAgeBlock.storageKey)
        device.ageKeychain.refuseWrites(true)
        await device.gate.start()
        #expect(device.gate.ageLock.isStopped)
        #expect(device.defaults.object(forKey: LegacyAgeBlock.storageKey) != nil)

        device.ageKeychain.refuseWrites(false)
        device.relaunch()
        await device.gate.start()
        #expect(device.gate.ageLock.isStopStored)
        #expect(device.defaults.object(forKey: LegacyAgeBlock.storageKey) == nil)
    }

    @Test("An old stop that ran out asks again and leaves nothing behind")
    func expiredBlock() async {
        let device = Device()
        device.defaults.set(Date().timeIntervalSince1970 - 8 * 24 * 3600, forKey: LegacyAgeBlock.storageKey)
        await device.gate.start()
        #expect(device.gate.ageLock.band == nil)
        #expect(!device.gate.ageLock.isStopped)
        #expect(device.ageKeychain.writes == 0)
        #expect(device.defaults.object(forKey: LegacyAgeBlock.storageKey) == nil)
    }

    @Test("When an old stop is in force: through 7 days, and with the clock set back")
    func legacyWindow() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let mark = at.timeIntervalSince1970
        #expect(!LegacyAgeBlock.isActive(blockedAt: nil, now: at))
        #expect(!LegacyAgeBlock.isActive(blockedAt: 0, now: at))
        #expect(LegacyAgeBlock.isActive(blockedAt: mark, now: at.addingTimeInterval(LegacyAgeBlock.coolOff - 1)))
        #expect(!LegacyAgeBlock.isActive(blockedAt: mark, now: at.addingTimeInterval(LegacyAgeBlock.coolOff)))
        #expect(LegacyAgeBlock.isActive(blockedAt: mark, now: at.addingTimeInterval(-3600)))
    }
}

@Suite("Said in chat: UnderThirteenPolicy")
@MainActor
struct StatedUnderThirteenTests {

    /// A student using the app, with a chat stored.
    private func deviceInUse(_ policy: UnderThirteenPolicy) async throws -> (Device, UUID) {
        let device = Device()
        device.policy = policy
        device.relaunch()
        await device.gate.start()
        _ = device.type(age: "15")
        #expect(device.gate.agree())
        device.defaults.set(true, forKey: OnboardingFlow.storageKey)
        let chat = device.chatStore.createConversation(mode: .socratic)
        device.chatStore.append(StoredMessage(id: UUID(), role: "user", content: "hello", createdAt: Date()), to: chat)
        #expect(!device.showsGate)
        return (device, chat)
    }

    private func expectStopped(_ device: Device, sent before: Int) async {
        #expect(device.gate.ageLock.isStopped)
        #expect(device.showsGate, "the stop screen replaces the running app")
        #expect(AppEntryView.reminderReplan(consentVersion: ConsentGate.currentVersion, clearedThisLaunch: true,
                                            isStopped: device.gate.ageLock.isStopped) == .cancel)
        await device.tryEveryRequest()
        #expect(device.requests.count == before, "nothing more goes out")
    }

    @Test("The default locks the device and keeps the chats")
    func defaultPolicy() {
        #expect(UnderThirteenPolicy.current == .lockKeepChats)
    }

    @Test("endChatOnly: stopped until the app is closed, nothing recorded")
    func endChatOnly() async throws {
        let (device, chat) = try await deviceInUse(.endChatOnly)
        let id = device.sessionID
        let sent = device.requests.count
        device.gate.ageLock.statedUnder13InChat()
        await expectStopped(device, sent: sent)
        #expect(!device.gate.ageLock.isStopStored)
        #expect(device.ageKeychain.values[AgeBandStore.key] == AgeBand.teen13to17.storedValue)

        device.relaunch()
        await device.gate.start()
        #expect(!device.showsGate)
        #expect(device.sessionID == id)
        #expect(device.chatStore.loadMessages(conversationId: chat).count == 1)
    }

    @Test("lockKeepChats: stopped for good, the chats and the ID stay but can't be used")
    func lockKeepChats() async throws {
        let (device, chat) = try await deviceInUse(.lockKeepChats)
        let id = device.sessionID
        let sent = device.requests.count
        device.gate.ageLock.statedUnder13InChat()
        await expectStopped(device, sent: sent)
        #expect(device.gate.ageLock.isStopStored)

        for reinstalls in [false, true] {
            if reinstalls { device.reinstall() } else { device.relaunch() }
            await device.gate.start()
            await expectStopped(device, sent: sent)
        }
        #expect(device.chatStore.loadMessages(conversationId: chat).count == 1)
        #expect(device.sessionID == id)
        #expect(device.idForParent == id, "a parent can still ask for the server's copy to go")
    }

    @Test("lockEraseChats: stopped for good, and this device's chats and ID are gone")
    func lockEraseChats() async throws {
        let (device, _) = try await deviceInUse(.lockEraseChats)
        device.app.reminderStore.weeklyEnabled = true
        let sent = device.requests.count
        device.gate.ageLock.statedUnder13InChat()
        await expectStopped(device, sent: sent)
        #expect(device.gate.ageLock.isStopStored)
        #expect(device.chatStore.listConversations().isEmpty)
        #expect(device.sessionID == nil)
        #expect(device.idForParent == nil)
        #expect(!device.app.reminderStore.weeklyEnabled)

        device.relaunch()
        await device.gate.start()
        await expectStopped(device, sent: sent)
    }

    @Test("Said in a Daily Debate: the app's own stop, and the debate shuts with it (D9)", arguments: UnderThirteenPolicy.allCases)
    func saidInDebate(_ policy: UnderThirteenPolicy) async throws {
        let (device, _) = try await deviceInUse(policy)
        device.app.reminderStore.debateEnabled = true
        await device.app.dailyDebate.activate(true)
        #expect(device.requests.contains("GET /api/daily-debate/today"))
        let sent = device.requests.count
        device.app.dailyDebate.didSeeUnderThirteen(puzzleNumber: 1)
        #expect(device.app.dailyDebate.isAgeBlocked && !device.app.dailyDebate.isVisible)
        #expect(device.gate.ageLock.isStopStored == policy.locksDevice)
        #expect(device.app.reminderStore.debateEnabled == !policy.erasesDevice)
        await device.app.dailyDebate.refresh()
        await device.app.dailyDebate.foreground()
        await expectStopped(device, sent: sent)
    }

    @Test("The stop from chat or the age screen shuts Daily Debate too")
    func stopShutsDebate() async throws {
        let (device, _) = try await deviceInUse(.lockKeepChats)
        #expect(!device.app.dailyDebate.isAgeBlocked)
        device.gate.ageLock.statedUnder13InChat()
        #expect(device.app.dailyDebate.isAgeBlocked)
        await device.app.dailyDebate.activate(true)
        await expectStopped(device, sent: device.requests.count)
        #expect(!device.requests.contains { $0.contains("daily-debate") })
    }

    @Test("Saying it twice changes nothing more")
    func idempotent() async throws {
        let (device, _) = try await deviceInUse(.lockKeepChats)
        device.gate.ageLock.statedUnder13InChat()
        let writes = device.ageKeychain.writes
        device.gate.ageLock.statedUnder13InChat()
        #expect(device.ageKeychain.writes == writes)
    }

    // MARK: - From the frame on the wire

    /// Send `text` in a real chat whose server answers with `frames`, and
    /// wait for the stop.
    private func say(_ text: String, on device: Device, frames: [String]) async -> ChatViewModel {
        RecordingURLProtocol.answerChat(
            on: device.host, with: (frames + ["[DONE]"]).map { "data: \($0)\n\n" }.joined())
        let app = device.app!
        let model = ChatViewModel(apiClient: app.apiClient, sessionIdentity: app.sessionIdentity,
                                  store: device.chatStore, streakStore: app.streakStore,
                                  achievementStore: app.achievementStore)
        model.configureTelemetry(app.coachTelemetry)
        model.startNewConversation()
        model.draft = text
        model.send()
        for _ in 0..<1000 where !(device.gate.ageLock.isStopped && model.isClosedForAge) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return model
    }

    private static let fixedReply = #"{"type":"delta","text":"Mercurius is for ages 13 and up."}"#
    private static let complete =
        #"{"type":"complete","reply":"Mercurius is for ages 13 and up.","mode":"socratic","streak":3"#

    @Test("under_13 on the wire: stop screen, the turn is gone, and nothing is sent after the frame",
          arguments: [true, false])
    func frameStopsTheApp(hasFrame: Bool) async throws {
        let (device, chat) = try await deviceInUse(.lockKeepChats)
        let earned = device.app.achievementStore.earned
        let questions = device.app.coachTelemetry.count(.newQuestion)
        // With and without the frame: `complete` alone says it too.
        let frame = hasFrame ? [#"{"type":"safety","v":1,"kind":"under_13"}"#] : []
        let model = await say("I'm 11", on: device,
                              frames: [Self.fixedReply] + frame + [Self.complete + #","safety":"under_13"}"#])
        #expect(device.requests.filter { $0 == "POST /api/chat" }.count == 1)
        let sent = device.requests.count
        await expectStopped(device, sent: sent)
        #expect(device.gate.ageLock.isStopStored)
        #expect(!device.gate.ageLock.showsSupport)

        #expect(model.isClosedForAge)
        #expect(model.messages.isEmpty)
        #expect(model.draft.isEmpty)
        model.draft = "hello?"
        model.send()
        model.retry()
        #expect(await model.switchMode(to: .debate) == false)
        #expect(model.messages.isEmpty)
        #expect(device.requests.count == sent, "\(device.requests)")

        let stored = device.chatStore.listConversations().flatMap { device.chatStore.loadMessages(conversationId: $0.id) }
        #expect(stored.map(\.content) == ["hello"], "only what was there before")
        #expect(device.chatStore.loadMessages(conversationId: chat).count == 1)
        #expect(device.app.achievementStore.earned == earned)
        #expect(device.app.coachTelemetry.count(.newQuestion) == questions)

        device.relaunch()
        await device.gate.start()
        await expectStopped(device, sent: sent)
    }

    @Test("A crisis from a student under 13: the stop screen opens with the help card, this launch only")
    func crisisUnder13() async throws {
        let (device, _) = try await deviceInUse(.lockKeepChats)
        _ = await say("hard message, I'm 11", on: device, frames: [
            Self.fixedReply,
            #"{"type":"safety","v":1,"kind":"crisis","under13":true}"#,
            Self.complete + #","safety":"crisis"}"#,
        ])
        #expect(device.gate.ageLock.showsSupport)
        await expectStopped(device, sent: device.requests.count)
        #expect(!device.storedValues.contains { $0.contains("crisis") || $0.contains("support") })

        device.relaunch()
        await device.gate.start()
        #expect(!device.gate.ageLock.showsSupport)
        #expect(device.gate.ageLock.isStopped)
    }

    @Test("Said in a typed answer outside chat: the same stop, with the help card when it is both; a crisis alone stops nothing",
          arguments: [
            (#"{"error":"under_13","message":"Made for ages 13 and up.","under13":true}"#, true, false),
            (#"{"error":"crisis","message":"Call or text 988.","crisis":true,"under13":true}"#, true, true),
            (#"{"error":"crisis","message":"Call or text 988.","crisis":true}"#, false, false),
          ])
    func outsideChat(body: String, stops: Bool, support: Bool) async throws {
        let (device, _) = try await deviceInUse(.lockKeepChats)
        RecordingURLProtocol.refuse(on: device.host, with: body)
        _ = try? await device.app.apiClient.checkLessonResponse(
            sessionId: "test-session-id-0001", lessonId: "u1_l3", contentVersion: 1, stepId: "transfer",
            rubricId: "u1_l3.transfer.v1", answer: "invented")
        try await Task.sleep(for: .milliseconds(100))
        #expect(device.gate.ageLock.isStopped == stops)
        #expect(device.gate.ageLock.showsSupport == support)
        if stops { await expectStopped(device, sent: device.requests.count) }
    }

    @Test("A crisis alone, a refusal and an unknown kind stop nothing", arguments: ["crisis", "refused", "later"])
    func otherKindsDoNotStop(kind: String) async throws {
        let (device, _) = try await deviceInUse(.lockKeepChats)
        RecordingURLProtocol.answerChat(on: device.host, with: [
            #"{"type":"delta","text":"Hi."}"#, #"{"type":"safety","v":1,"kind":"\#(kind)"}"#,
            #"{"type":"complete","reply":"Hi.","mode":"socratic","streak":1,"safety":"\#(kind)"}"#, "[DONE]",
        ].map { "data: \($0)\n\n" }.joined())
        for await _ in device.app.apiClient.streamChat(
            messages: [ChatMessageDTO(role: "user", content: "hello")], sessionId: "test-session-id-0001",
            responseMode: .balanced, imageId: nil).swallowingErrors() {}
        try await Task.sleep(for: .milliseconds(50))
        #expect(!device.gate.ageLock.isStopped)
        #expect(!device.showsGate)
    }
}
