import Testing
import Foundation
@testable import NetworkingKit

// Retention audit, finding 19, over real sockets: chat turns on one client
// reuse one TCP connection. Each turn used to run on a URLSession of its own,
// and a session never shares its connections, so every message opened a new
// connection (and, in production, a new TLS handshake). The server below
// answers every request on a connection with a complete event stream and
// keeps the connection open, and counts the connections it accepts.

@Suite("APIClient over loopback sockets: chat turns reuse a connection")
struct StreamConnectionReuseTests {

    private func client(port: UInt16) -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]   // never via a system proxy
        return APIClient(
            environment: APIEnvironment(
                baseURL: URL(string: "http://127.0.0.1:\(port)")!,
                requestTimeout: 5,
                streamingTimeout: 5
            ),
            sessionIdentity: SessionIdentity(),
            sessionConfiguration: config,
            pathSatisfied: { true }
        )
    }

    private func turn(_ client: APIClient) async throws -> [ChatStreamEvent] {
        var events: [ChatStreamEvent] = []
        for try await event in client.streamChat(
            messages: [ChatMessageDTO(role: "user", content: "hi")], sessionId: "sid"
        ) {
            events.append(event)
        }
        return events
    }

    @Test("Three turns in a row: three replies, one connection")
    func turnsShareAConnection() async throws {
        let server = try KeepAliveStreamServer()
        defer { server.stop() }
        let client = client(port: server.port)

        for _ in 0..<3 {
            let events = try await turn(client)
            #expect(events.count == 2)
            #expect(events.first == .delta(text: "Hi"))
        }
        #expect(server.requestCount == 3)
        #expect(server.acceptedConnections == 1, "accepted \(server.acceptedConnections) connections")
    }
}

/// A TCP listener on 127.0.0.1 that answers every HTTP/1.1 request on a
/// connection with a short, complete event stream (with a Content-Length, so
/// the connection can carry the next request) and keeps the connection open.
private final class KeepAliveStreamServer: @unchecked Sendable {
    struct SocketError: Error { let step: String; let code: Int32 }

    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var open: [Int32] = []
    private var stopped = false
    private var accepted = 0
    private var requests = 0

    var acceptedConnections: Int { locked { accepted } }
    var requestCount: Int { locked { requests } }

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError(step: "socket", code: errno) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw SocketError(step: "bind", code: errno) }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard listen(fd, 16) == 0 else { throw SocketError(step: "listen", code: errno) }
        listener = fd
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in acceptLoop() }
    }

    func stop() {
        let fds: [Int32] = locked {
            stopped = true
            let all = open
            open = []
            return all
        }
        fds.forEach { close($0) }
        close(listener)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private var isStopped: Bool { locked { stopped } }

    private func acceptLoop() {
        while !isStopped {
            var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 100) > 0, !isStopped else { continue }
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            locked {
                accepted += 1
                open.append(connection)
            }
            Thread.detachNewThread { [self] in serve(connection) }
        }
    }

    /// Answer requests on one connection until the client closes it.
    private func serve(_ connection: Int32) {
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while !isStopped {
            // One whole request: headers, then a Content-Length body.
            guard let headerEnd = pending.range(of: Data("\r\n\r\n".utf8)) else {
                let count = read(connection, &chunk, chunk.count)
                guard count > 0 else { return }
                pending.append(contentsOf: chunk[0..<count])
                continue
            }
            let head = String(decoding: pending[pending.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            let bodyLength = head.split(separator: "\r\n")
                .first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            let requestEnd = headerEnd.upperBound + bodyLength
            guard pending.count >= requestEnd - pending.startIndex else {
                let count = read(connection, &chunk, chunk.count)
                guard count > 0 else { return }
                pending.append(contentsOf: chunk[0..<count])
                continue
            }
            pending = Data(pending[requestEnd...])
            locked { requests += 1 }

            let body = #"data: {"type":"delta","text":"Hi"}"# + "\n\n"
                + #"data: {"type":"complete","reply":"Hi","mode":"socratic"}"# + "\n\n"
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
                + "Content-Length: \(body.utf8.count)\r\nConnection: keep-alive\r\n\r\n" + body
            let bytes = Array(response.utf8)
            let written = bytes.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
            guard written == bytes.count else { return }
        }
    }
}
