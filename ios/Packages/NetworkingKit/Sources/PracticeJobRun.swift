import Foundation

/// How a practice job's stream is picked up again after it drops.
public struct PracticeJobPolicy: Sendable {
    /// Waits before the 1st, 2nd, … reconnect with nothing heard in between;
    /// after the last one the run gives up (the student can try again, and
    /// the same job goes on).
    public var pauses: [Duration]
    /// How long one run follows a job. The server gives a job 120 s.
    public var limit: Duration

    public init(pauses: [Duration] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8)],
                limit: Duration = .seconds(150)) {
        self.pauses = pauses
        self.limit = limit
    }
}

/// One practice job from the app's side: start it, follow it to its end
/// across dropped connections, and stop it. The screens decide what to do
/// with the questions (`PracticeSessionModel` one, `StudySessionModel` a set).
@MainActor
public final class PracticeJobRun {
    public let sessionId: String
    public private(set) var jobId: String?
    /// The server said how it ended, or the caller has what it wanted.
    public private(set) var isOver = false
    public private(set) var isCancelled = false
    private var isSettled = false

    private let service: any PracticeJobService
    private let request: PracticeJobRequest?
    private let policy: PracticeJobPolicy
    /// Whoever waits for the job's id (`open`).
    private var opening: CheckedContinuation<PracticeJobTicket, Error>?
    /// Stops the request, stream or pause `follow` is waiting on.
    private var interrupt: (() -> Void)?
    private var woken = false
    /// The next look starts with a snapshot: always, except right after the
    /// job was made (the stream's first event is one).
    private var asksFirst = false

    /// A new job. `request.requestId` is kept for every try, so a request
    /// whose answer was lost finds the job it made.
    public init(service: any PracticeJobService, request: PracticeJobRequest, policy: PracticeJobPolicy = .init()) {
        self.service = service
        self.request = request
        self.sessionId = request.sessionId
        self.policy = policy
    }

    /// A job made before (the app was closed meanwhile).
    public init(service: any PracticeJobService, jobId: String, sessionId: String, policy: PracticeJobPolicy = .init()) {
        self.service = service
        self.request = nil
        self.jobId = jobId
        self.sessionId = sessionId
        self.policy = policy
        self.asksFirst = true
    }

    /// Make the job, unless it is made. `PracticeError.jobsUnsupported`: this
    /// server has none. If the student leaves before the id comes back, the
    /// job is stopped as soon as it does.
    public func open() async throws {
        guard jobId == nil else { return }
        guard let request else { throw PracticeError.jobNotFound }
        var tries = 0
        while true {
            do {
                let ticket = try await create(request)
                jobId = ticket.jobId
                return
            } catch APIError.connectionLost where tries < 2 {
                try await pause(policy.pauses[min(tries, policy.pauses.count - 1)])
                tries += 1
            }
        }
    }

    /// The request itself isn't cancelled with the student's screen: the
    /// server may have made the job already, and only its id can stop it.
    private func create(_ request: PracticeJobRequest) async throws -> PracticeJobTicket {
        try checkLive()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                opening = continuation
                Task { @MainActor in
                    let result: Result<PracticeJobTicket, Error>
                    do { result = .success(try await service.createJob(request)) } catch { result = .failure(error) }
                    if case .success(let ticket) = result, isCancelled {
                        try? await service.cancelJob(id: ticket.jobId, sessionId: sessionId)
                    }
                    answerOpening(with: result)
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    private func answerOpening(with result: Result<PracticeJobTicket, Error>) {
        opening?.resume(with: result)
        opening = nil
    }

    /// Follow the job until it ends. `onItems` gets every question as it
    /// comes, and those already seen again after a reconnect; false: that is
    /// enough. Returns how the job ended (nil: `onItems` had enough). Throws
    /// when the connection is gone for good or the server refuses; the same
    /// run can then be followed again. `onChecking` gets the questions whose
    /// answers the server is checking right now, whenever that changes: none
    /// once the stream drops or ends.
    public func follow(
        onItems: @escaping @MainActor @Sendable ([PracticeJobItem]) -> Bool,
        onChecking: @escaping @MainActor @Sendable (Set<Int>) -> Void = { _ in }
    ) async throws -> PracticeJobSnapshot? {
        guard let jobId else { throw PracticeError.jobNotFound }
        woken = false
        var heard = Heard()
        var end = ContinuousClock.now + policy.limit
        var drops = 0
        while true {
            try checkLive()
            heard.anything = false
            var failure: Error = APIError.connectionLost   // a stream that closed before the job's end
            do {
                switch try await look(jobId, heard: &heard, onItems: onItems, onChecking: onChecking) {
                case .ended(let snapshot):
                    isOver = true
                    return snapshot
                case .enough:
                    isOver = true
                    return nil
                case .dropped: break
                }
            } catch {
                try checkLive()
                if case PracticeError.jobNotFound = error { isOver = true }
                guard !isOver, !isSettled, woken || Self.isPassing(error) else { throw error }
                failure = error
            }
            try checkLive()
            if isSettled {
                isOver = true
                return nil
            }
            if !woken {
                drops = heard.anything ? 1 : drops + 1
                guard drops <= policy.pauses.count, ContinuousClock.now < end else { throw failure }
                try await pause(policy.pauses[drops - 1])
            }
            if woken {
                // Back in the app: look at once, with the patience of a new run.
                woken = false
                drops = 0
                end = ContinuousClock.now + policy.limit
            }
        }
    }

    /// The app is on screen again: whatever the connection looks like, ask
    /// for the job as it is now.
    public func wake() {
        guard !isOver, !isCancelled, let interrupt else { return }
        woken = true
        interrupt()
    }

    /// The student has every question: `follow` goes on only for the checking
    /// events. A stream that drops now isn't picked up again, and leaving
    /// stops nothing on the server.
    public func settle() { isSettled = true }

    /// The student left or stopped: nobody waits for the rest.
    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        interrupt?()
        answerOpening(with: .failure(CancellationError()))
        guard !isOver, !isSettled, let jobId else { return }
        Task { [service, sessionId] in try? await service.cancelJob(id: jobId, sessionId: sessionId) }
    }

    // MARK: - One connection

    private enum Look: Sendable {
        case ended(PracticeJobSnapshot)
        case enough
        case dropped
    }

    /// What came in, by question, so a job seen again isn't taken for news.
    private struct Heard: Sendable {
        var anything = false
        var items = Set<Int>()
    }

    /// The snapshot (after the first time), then the stream until it ends.
    private func look(_ jobId: String, heard: inout Heard,
                      onItems: @escaping @MainActor @Sendable ([PracticeJobItem]) -> Bool,
                      onChecking: @escaping @MainActor @Sendable (Set<Int>) -> Void) async throws -> Look {
        let sessionId = sessionId
        let service = service
        if asksFirst {
            let now = try await interruptible { try await service.job(id: jobId, sessionId: sessionId) }
            try checkLive()
            if !heard.items.isSuperset(of: now.items.map(\.index)) { heard.anything = true }
            heard.items.formUnion(now.items.map(\.index))
            // Support comes before any question.
            if now.crisis { return .ended(now) }
            if !onItems(now.items) { return .enough }
            if !now.isRunning { return .ended(now) }
        }
        asksFirst = true
        let news = News()
        defer {
            if news.anything { heard.anything = true }
            heard.items.formUnion(news.items)
            if !news.checking.isEmpty { onChecking([]) }
        }
        return try await interruptible {
            for try await event in service.events(id: jobId, sessionId: sessionId) {
                try Task.checkCancellation()
                switch event {
                case .heartbeat:
                    news.anything = true
                case .checking(let index):
                    news.anything = true
                    if news.checking.insert(index).inserted { onChecking(news.checking) }
                case .checkingDone(let index):
                    news.anything = true
                    if news.checking.remove(index) != nil { onChecking(news.checking) }
                case .item(let item):
                    news.anything = true
                    news.items.insert(item.index)
                    if !onItems([item]) { return .enough }
                case .snapshot(let now), .done(let now):
                    news.items.formUnion(now.items.map(\.index))
                    if now.crisis { return .ended(now) }
                    if !onItems(now.items) { return .enough }
                    if !now.isRunning { return .ended(now) }
                }
            }
            return .dropped
        }
    }

    @MainActor
    private final class News {
        var anything = false
        var items = Set<Int>()
        var checking = Set<Int>()
    }

    private func pause(_ duration: Duration) async throws {
        do {
            try await interruptible { try await Task.sleep(for: duration) }
        } catch {
            try checkLive()
            guard woken else { throw error }
        }
    }

    /// Run `work` so that `wake` and `cancel` can end it.
    private func interruptible<Value: Sendable>(
        _ work: @escaping @MainActor @Sendable () async throws -> Value
    ) async throws -> Value {
        let task = Task { @MainActor in try await work() }
        interrupt = { task.cancel() }
        defer { interrupt = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func checkLive() throws {
        if isCancelled { throw CancellationError() }
        try Task.checkCancellation()
    }

    /// Worth another try without asking the student.
    static func isPassing(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        switch error {
        case .offline, .connectionLost, .unreachableOnThisNetwork, .timeout, .server, .rateLimited, .unknown, .decoding:
            return true
        case .serviceUnavailable(let code, _, _):
            return code == ServerRefusalCode.busy.rawValue || code == ServerRefusalCode.restarting.rawValue
        default: return false
        }
    }
}
