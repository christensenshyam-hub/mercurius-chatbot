import Testing
import Foundation
@testable import AppFeature
@testable import NetworkingKit

// Spec R2 Pass 4: what the first run's bounded wait does with every
// `GET /api/coach/config` body it can meet
// (tests/fixtures/spec-r2/wire/pass4-config-cases.json; server-on and
// server-off are the real server's bodies, checked by
// tests/specR2Pass4WireContract.test.js). Each case is served through the
// REAL APIClient (its status mapping, the captive-portal check, its decoder)
// into `CoachFlag.refresh`, from a fresh install and from a cached on/off,
// and then into the landing decision `OnboardingFlow.exit` makes after
// "Got it": Ask with coaching on, Your path otherwise.

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // …/AppFeature/Tests
    .deletingLastPathComponent()   // …/Packages/AppFeature
    .deletingLastPathComponent()   // …/ios/Packages
    .deletingLastPathComponent()   // …/ios
    .deletingLastPathComponent()   // the repo root

private enum ConfigCases {
    static let cases: [[String: Any]]? = {
        let url = repoRoot.appendingPathComponent("tests/fixtures/spec-r2/wire/pass4-config-cases.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["cases"] as? [[String: Any]]
    }()
}

/// Answers `/api/coach/config` with the current case.
final class ConfigCaseURLProtocol: URLProtocol, @unchecked Sendable {
    static let host = "pass4-config.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: [String: Any] = [:]
    nonisolated(unsafe) private static var paths: [String] = []

    static func serve(_ value: [String: Any]) { lock.withLock { current = value; paths = [] } }
    static var requested: [String] { lock.withLock { paths } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let value = Self.lock.withLock { () -> [String: Any] in
            Self.paths.append("\(request.httpMethod ?? "?") \(url.path)")
            return Self.current
        }
        let data: Data
        if let raw = value["raw"] as? String {
            data = Data(raw.utf8)
        } else if let body = value["body"] {
            data = (try? JSONSerialization.data(withJSONObject: body, options: [.fragmentsAllowed])) ?? Data()
        } else {
            data = Data()
        }
        let contentType = value["contentType"] as? String ?? "application/json; charset=utf-8"
        let response = HTTPURLResponse(url: url, statusCode: value["status"] as? Int ?? 500, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Pass 4: coach config bodies → the cached switch → where the first run lands",
       .serialized, .enabled(if: ConfigCases.cases != nil))
@MainActor
struct CoachConfigFixtureTests {

    private func makeAPIClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConfigCaseURLProtocol.self]
        return APIClient(environment: APIEnvironment(baseURL: URL(string: "https://\(ConfigCaseURLProtocol.host)")!,
                                                     requestTimeout: 5, streamingTimeout: 5),
                         sessionIdentity: SessionIdentity(), sessionConfiguration: config,
                         pathSatisfied: { true })
    }

    /// A flag whose last known answer is `start` (nil: a fresh install).
    private func flag(cached start: Bool?) async -> CoachFlag {
        let flag = CoachFlag(preferences: InMemoryPreferenceStore(), arguments: [])
        if let start { await flag.refresh(using: { CoachConfig(enabled: start) }) }
        return flag
    }

    @Test("Every case: what decodes, what stays cached, Ask or Your path")
    func everyCase() async throws {
        let cases = try #require(ConfigCases.cases)
        #expect(cases.count >= 10)
        let api = makeAPIClient()
        for value in cases {
            let name = value["name"] as? String ?? "?"
            let expect = try #require(value["expect"] as? [String: Any], "\(name): expect")
            let decodes = expect["decodes"] as? Bool       // nil: not read
            let refresh = try #require(expect["refresh"] as? String, "\(name): refresh")
            ConfigCaseURLProtocol.serve(value)

            // The client's own call.
            do {
                let config = try await api.coachConfig()
                #expect(decodes == config.enabled, "\(name): read enabled=\(config.enabled)")
            } catch {
                #expect(decodes == nil, "\(name): expected enabled=\(String(describing: decodes)), got \(error)")
                if refresh == "off" {
                    #expect(CoachFlag.isNotServed(error), "\(name): only a missing route turns it off")
                }
            }
            #expect(ConfigCaseURLProtocol.requested == ["GET /api/coach/config"], "\(name): one GET, no session")

            // From a fresh install and from each cached answer.
            for start in [nil, true, false] as [Bool?] {
                let flag = await flag(cached: start)
                await flag.refresh(using: { try await api.coachConfig() }, isNotServed: CoachFlag.isNotServed)
                let want: Bool? = switch refresh {
                case "on": true
                case "off": false
                default: start
                }
                #expect(flag.cached?.enabled == want, "\(name) from \(String(describing: start))")

                // The landing after "Got it" (iOS; the Mac never declares coaching).
                let coachOn = CoachFlag.resolve(platformRenders: true, clientAllowed: CoachFlag.clientAllowed,
                                                debugOverride: nil, cached: flag.cached)
                let landsOnAsk = AppEntryView.landsOnAsk(platformRenders: true, coachOn: coachOn)
                #expect(landsOnAsk == (want == true), "\(name) from \(String(describing: start)): landing")
                #expect(OnboardingFlow.exit(afterLimitsIn: .full, landsOnAsk: landsOnAsk)
                        == (want == true ? .ask : .step(.path)), "\(name): Ask or Your path")
                #expect(!AppEntryView.landsOnAsk(platformRenders: false, coachOn: coachOn),
                        "\(name): the Mac keeps its own shell")
            }
        }
    }

    @Test("A malformed `version` never hides `enabled` (a rollback still lands)")
    func versionIsTolerant() throws {
        let off = try JSONDecoder().decode(CoachConfig.self, from: Data(#"{"enabled":false,"version":"1"}"#.utf8))
        #expect(off == CoachConfig(enabled: false, version: nil))
        let on = try JSONDecoder().decode(CoachConfig.self, from: Data(#"{"enabled":true,"version":1,"x":{}}"#.utf8))
        #expect(on == CoachConfig(enabled: true, version: 1))
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(CoachConfig.self, from: Data(#"{"enabled":"false"}"#.utf8))
        }
        // The cache round-trips through the same coding.
        let data = try JSONEncoder().encode(CoachConfig(enabled: true, version: 1))
        #expect(try JSONDecoder().decode(CoachConfig.self, from: data) == CoachConfig(enabled: true, version: 1))
    }
}
