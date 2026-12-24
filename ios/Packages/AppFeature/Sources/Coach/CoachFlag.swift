import Foundation
import Observation
import NetworkingKit
import SettingsFeature

/// Spec R2 "answer first + Merc asks" switch (docs/spec-r2/DESIGN.md §1),
/// modelled on `LessonPlayerFlag`.
///
/// On only when ALL hold:
/// - this build allows it (`clientAllowed`, compile time),
/// - this platform draws the card (`platformRenders`: iOS/iPadOS; the Mac
///   doesn't yet, so it never declares `coach_v1` and keeps today's
///   Socratic chat — PROGRESS.md decision 15), and
/// - the server says so (`GET /api/coach/config`, from `COACH_ENABLED`).
///
/// The server's answer is cached, so the last known value holds offline; an
/// app that has never heard from the server treats it as off. Turning the
/// server flag off needs no app release: from the next turn the server
/// ignores `coach_v1`, and from the next refresh (launch) the app stops
/// declaring it. Nothing on the device is deleted either way: threads keep
/// their recorded style, cards stay readable.
///
/// DEBUG builds can force it with the launch argument `-Coach YES` (or
/// `NO`), which wins over the server (not over `platformRenders`).
@MainActor
@Observable
public final class CoachFlag {
    /// The compile-time half of the gate. True so the server flag can turn
    /// coaching on remotely; set false to compile it out of a build (the
    /// full UI rollback).
    public static let clientAllowed = true

    /// Whether this platform renders the "Merc asks" card.
    public static var platformRenders: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    static let cacheKey = "com.mayoailiteracy.mercurius.coach.serverConfig"
    static let debugArgument = "-Coach"

    @ObservationIgnored private let preferences: PreferenceStore
    @ObservationIgnored private let debugOverride: Bool?
    private(set) var cached: CoachConfig?

    public init(preferences: PreferenceStore, arguments: [String]) {
        self.preferences = preferences
        self.debugOverride = Self.override(in: arguments)
        if let raw = preferences.string(for: Self.cacheKey), let data = raw.data(using: .utf8) {
            cached = try? JSONDecoder().decode(CoachConfig.self, from: data)
        }
    }

    /// Whether coaching is on for this device now.
    public var isOn: Bool {
        Self.resolve(platformRenders: Self.platformRenders, clientAllowed: Self.clientAllowed,
                     debugOverride: debugOverride, cached: cached)
    }

    /// What the server last said. Nil: it has never answered this install
    /// (nothing is asked before the agreement).
    var known: Bool? { debugOverride ?? cached?.enabled }

    /// Pure, for tests.
    nonisolated static func resolve(platformRenders: Bool, clientAllowed: Bool, debugOverride: Bool?,
                                    cached: CoachConfig?) -> Bool {
        guard platformRenders else { return false }
        if let debugOverride { return debugOverride }
        return clientAllowed && cached?.enabled == true
    }

    /// Fetch the server's answer. A network failure keeps the last known
    /// value; a server without the route (`isNotServed`, a 404 after a
    /// revert) means coaching is gone: the cache turns off.
    public func refresh(using fetch: () async throws -> CoachConfig,
                        isNotServed: (Error) -> Bool = { _ in false }) async {
        guard Self.clientAllowed else { return }
        let config: CoachConfig
        do {
            config = try await fetch()
        } catch {
            guard isNotServed(error) else { return }
            config = .off
        }
        cached = config
        if let data = try? JSONEncoder().encode(config) {
            preferences.set(String(decoding: data, as: UTF8.self), for: Self.cacheKey)
        }
    }

    /// The config route isn't there (a server from before Spec R2): off.
    nonisolated static func isNotServed(_ error: Error) -> Bool {
        (error as? APIError) == .unknown(underlying: "HTTP 404")
    }

    /// `-Coach YES|NO` in DEBUG builds only (`testHookArguments` is empty in
    /// Release).
    static func override(in arguments: [String]) -> Bool? {
        guard let i = arguments.firstIndex(of: debugArgument), i + 1 < arguments.count else { return nil }
        switch arguments[i + 1].uppercased() {
        case "YES", "1", "TRUE": return true
        case "NO", "0", "FALSE": return false
        default: return nil
        }
    }
}
