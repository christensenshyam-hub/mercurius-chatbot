import Foundation
import Observation

/// THE switch for the two questions a lawyer has to answer (docs/r2-fixes/
/// drafts/gate.md): when a student says in chat that they are under 13, does
/// the app lock for good, and what happens to the chats already stored?
/// Change `current` and nothing else.
public enum UnderThirteenPolicy: String, Sendable, CaseIterable {
    /// The stop screen shows until the app is closed. Nothing is recorded:
    /// the next launch opens as before.
    case endChatOnly
    /// The device keeps the under-13 band: the stop screen shows on every
    /// launch, also after a reinstall. Chats stay where they are, on the
    /// device and on the server, out of reach. (Erasing can't be undone.)
    case lockKeepChats
    /// As `lockKeepChats`, and everything on this device is erased, the
    /// anonymous ID included. The server's copy is NOT erased from here:
    /// asking it to would be one more request.
    case lockEraseChats

    public static let current: UnderThirteenPolicy = .lockKeepChats

    var locksDevice: Bool { self != .endChatOnly }
    var erasesDevice: Bool { self == .lockEraseChats }
}

/// Which age band this device holds, and whether the under-13 stop is up.
/// `AppEntryView` shows the stop screen whenever `isStopped` turns true, also
/// in the middle of a chat.
@MainActor
@Observable
public final class AgeLock {
    /// nil: never asked, or an install that agreed before bands existed. Not
    /// a sign of any age.
    public private(set) var band: AgeBand?
    /// `endChatOnly`: stopped until the app is closed.
    private(set) var isStoppedForThisLaunch = false
    /// The student said it together with something that read as a crisis: the
    /// stop screen opens with the help card. For this launch only, never
    /// stored: that a child was in danger isn't ours to keep.
    private(set) var showsSupport = false

    /// The stop screen shows, and nothing may be made or sent.
    public var isStopped: Bool { isStoppedForThisLaunch || band == .under13 }

    /// Whether the stop will still be there after a relaunch: what the stop
    /// screen says depends on it.
    var isStopStored: Bool { band == .under13 && unsaved == nil }

    @ObservationIgnored let policy: UnderThirteenPolicy
    @ObservationIgnored private let store: AgeBandStore
    @ObservationIgnored private let legacyDefaults: UserDefaults
    @ObservationIgnored private let retryDelay: Duration
    /// The Keychain refused a write: tried again by `saveIfNeeded`.
    private var unsaved: AgeBand?
    /// Set by `AppGate`: refuse IDs and requests, drop consent, stop work.
    @ObservationIgnored var onStop: (@MainActor () -> Void)?

    init(store: AgeBandStore, legacyDefaults: UserDefaults,
         policy: UnderThirteenPolicy = .current, retryDelay: Duration = .milliseconds(250)) {
        self.store = store
        self.legacyDefaults = legacyDefaults
        self.policy = policy
        self.retryDelay = retryDelay
    }

    /// The chat feature's one call when a student says that they themselves
    /// are under 13. What it does is `UnderThirteenPolicy`. `needsSupport`:
    /// the same message read as a crisis, so help comes first.
    public func statedUnder13InChat(needsSupport: Bool = false) {
        if needsSupport { showsSupport = true }
        guard !isStopped else { return }
        if policy.locksDevice {
            save(.under13)
        } else {
            isStoppedForThisLaunch = true
        }
        onStop?()
    }

    /// The age screen's answer, already reduced to a band.
    func record(_ band: AgeBand) {
        save(band)
        if isStopped { onStop?() }
    }

    /// Read the band at launch, a few times if the Keychain can't be read
    /// yet. Throws if it still can't: the caller must treat the age as
    /// unknown and try again, and nothing has been written.
    func load(now: Date = Date()) async throws {
        var stored = try await readWithRetries()
        let mark = legacyDefaults.object(forKey: LegacyAgeBlock.storageKey) as? TimeInterval
        if LegacyAgeBlock.isActive(blockedAt: mark, now: now) { stored = .under13 }
        if let stored, stored == .under13, mark != nil {
            save(stored)
        } else if unsaved == nil {
            band = stored
        }
        // An expired mark means "ask again", as it always did. An active one
        // goes only once the band that replaces it is safely stored.
        if mark != nil, unsaved == nil { legacyDefaults.removeObject(forKey: LegacyAgeBlock.storageKey) }
    }

    /// Try a refused write again (each time the app comes forward).
    func saveIfNeeded() {
        if let unsaved { save(unsaved) }
    }

    /// Consent withdrawn: forget a 13-or-over band, so the student is asked
    /// again if they come back. Never forgets the under-13 one.
    func forgetUnlessStopped() {
        guard !isStopped, band != nil else { return }
        band = nil
        unsaved = nil
        // If the Keychain refuses, the next launch still knows the band and
        // doesn't ask: no harm either way.
        try? store.clear()
    }

    private func save(_ band: AgeBand) {
        self.band = band
        do {
            try store.write(band)
            unsaved = nil
        } catch {
            unsaved = band
        }
    }

    private func readWithRetries(attempts: Int = 3) async throws -> AgeBand? {
        let store = store
        var last: Error?
        for attempt in 0..<attempts {
            if attempt > 0 { try? await Task.sleep(for: retryDelay) }
            do {
                return try await Task.detached(priority: .userInitiated) { try store.read() }.value
            } catch {
                last = error
            }
        }
        throw last ?? CancellationError()
    }
}
