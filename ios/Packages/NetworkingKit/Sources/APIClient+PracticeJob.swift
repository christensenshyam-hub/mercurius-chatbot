import Foundation

/// Practice as a job (docs/r2-fixes/CONTRACT-PASS1.md section 4). A separate
/// protocol, as the plan form is: a server without the job routes answers 404
/// or 405, and the app asks `/api/practice/items` instead.
public protocol PracticeJobService: PracticeServing {
    /// Start a job. `PracticeError.jobsUnsupported`: this server has no jobs.
    func createJob(_ request: PracticeJobRequest) async throws -> PracticeJobTicket
    /// The job as it is now. `PracticeError.jobNotFound`: gone, or never this
    /// session's.
    func job(id: String, sessionId: String) async throws -> PracticeJobSnapshot
    /// What happens to it from now on, a snapshot first. Ending the stream
    /// doesn't stop the job.
    func events(id: String, sessionId: String) -> AsyncThrowingStream<PracticeJobEvent, Error>
    /// Stop writing questions nobody is waiting for.
    func cancelJob(id: String, sessionId: String) async throws
}

extension APIClient: PracticeJobService {
    private static let jobsPath = "/api/practice/jobs"

    public func createJob(_ request: PracticeJobRequest) async throws -> PracticeJobTicket {
        let raw: PracticeFrames.RawTicket = try await send(
            method: "POST", path: Self.jobsPath, body: request, headers: Self.sessionHeaders(request.sessionId),
            mapError: { status, data in
                status == 404 || status == 405 ? PracticeError.jobsUnsupported
                    : PracticeError.map(statusCode: status, data: data)
            })
        guard Self.jobPath(raw.jobId) != nil else { throw APIError.decoding(underlying: "job id") }
        return PracticeFrames.ticket(raw)
    }

    public func job(id: String, sessionId: String) async throws -> PracticeJobSnapshot {
        guard let path = Self.jobPath(id) else { throw PracticeError.jobNotFound }
        let raw: PracticeFrames.RawJob = try await send(
            method: "GET", path: path, body: Optional<Empty>.none, headers: Self.sessionHeaders(sessionId),
            mapError: Self.jobError)
        guard let job = PracticeFrames.job(raw) else { throw APIError.decoding(underlying: "job status") }
        return job
    }

    public func cancelJob(id: String, sessionId: String) async throws {
        guard let path = Self.jobPath(id) else { throw PracticeError.jobNotFound }
        let _: Empty = try await send(
            method: "POST", path: path + "/cancel", body: Empty(), headers: Self.sessionHeaders(sessionId),
            mapError: Self.jobError)
    }

    /// Runs on `practiceJobSession`: 30 s without a byte (the server sends a
    /// heartbeat every 10 s), 150 s in all (a job is given 120 s).
    public func events(id: String, sessionId: String) -> AsyncThrowingStream<PracticeJobEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let path = Self.jobPath(id),
                  let url = URL(string: path + "/events", relativeTo: environmentBaseURL)?.absoluteURL else {
                continuation.finish(throwing: PracticeError.jobNotFound)
                return
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = environment.practiceJobIdleTimeout
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(UUID().uuidString, forHTTPHeaderField: "x-trace-id")
            request.setValue(sessionId, forHTTPHeaderField: Self.sessionIdHeader)
            let delegate = SSEDataDelegate(continuation: continuation, pathSatisfied: pathSatisfied,
                                           mapError: Self.jobError, parse: { PracticeFrames.jobEvent($0) })
            let task = practiceJobSession.dataTask(with: request)
            practiceJobRouter.register(delegate, for: task)
            task.resume()
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The server's own ids only (`ID_RE`, lib/practice/jobs.js), so nothing
    /// else ever becomes part of a path.
    static func jobPath(_ id: String) -> String? {
        let allowed = id.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"): return true
            default: return false
            }
        }
        return allowed && (1...128).contains(id.utf8.count) ? "\(jobsPath)/\(id)" : nil
    }

    private static let jobError: @Sendable (Int, Data) -> Error? = { status, data in
        status == 404 ? PracticeError.jobNotFound : PracticeError.map(statusCode: status, data: data)
    }
}
