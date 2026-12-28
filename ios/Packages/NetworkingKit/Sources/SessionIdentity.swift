import Foundation

/// Owns the per-device session identifier used by the Mercurius backend.
///
/// Constraints imposed by the server (`isValidSessionId` in server.js):
/// - length between 1 and 64
/// - characters limited to `[a-zA-Z0-9_-]`
///
/// We pick a cryptographically random 32-character identifier (URL-safe
/// base64 of 24 bytes, stripped of padding and `+`/`/`) and persist it in the
/// Keychain, which survives app reinstalls on iOS: what we want for streak
/// continuity.
///
/// **No ID before the agreement.** The app builds this with
/// `permitted: false`. Until `permit()` (the student agreed, or agreed in an
/// earlier launch and the age check doesn't stop them), `current()` throws
/// instead of making or handing out an ID, and `APIClient` sends nothing.
/// `existing()` only ever reads.
public final class SessionIdentity: @unchecked Sendable {
    public enum IdentityError: Error, Equatable {
        /// No current agreement (or the age stop is up): no ID, no request.
        case notPermitted
    }

    private let keychain: KeychainStore
    private let key = SessionIdentity.keychainKey
    /// The Keychain item's key (a DEBUG launch hook seeds an in-memory one).
    public static let keychainKey = "session_id"
    private let lock = NSLock()
    private var cached: String?
    private var permitted: Bool

    public init(keychain: KeychainStore = Keychain(), permitted: Bool = true) {
        self.keychain = keychain
        self.permitted = permitted
    }

    /// Whether an ID may be made and requests may go out.
    public var isPermitted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return permitted
    }

    /// The agreement is in force: IDs and requests are allowed from here.
    public func permit() {
        lock.lock()
        defer { lock.unlock() }
        permitted = true
    }

    /// No agreement, or the age stop: `current()` throws and `APIClient`
    /// refuses to send. An ID already stored stays where it is.
    public func forbid() {
        lock.lock()
        defer { lock.unlock() }
        permitted = false
    }

    /// The stored session id, or nil when there is none. Never makes one.
    /// Throws when the Keychain can't be read.
    public func existing() throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return try stored()
    }

    /// Returns the current session id, generating and persisting one on
    /// first use. Thread-safe. Throws `notPermitted` without an agreement,
    /// and the Keychain's error when it can't be read (nothing is made then).
    public func current() throws -> String {
        lock.lock()
        defer { lock.unlock() }

        guard permitted else { throw IdentityError.notPermitted }
        if let id = try stored() { return id }

        let fresh = Self.generate()
        try keychain.set(fresh, for: key)
        cached = fresh
        return fresh
    }

    /// Deletes the current session id. Used only when the user explicitly
    /// resets their identity (e.g. "Start over" in settings).
    public func reset() throws {
        lock.lock()
        defer { lock.unlock() }
        try keychain.delete(key)
        cached = nil
    }

    /// Consent withdrawn: delete the id and make no new one until the
    /// student agrees again. One step, so nothing can mint in between.
    public func withdraw() throws {
        lock.lock()
        defer { lock.unlock() }
        try keychain.delete(key)
        cached = nil
        permitted = false
    }

    /// Call with `lock` held.
    private func stored() throws -> String? {
        if let cached { return cached }
        do {
            let value = try keychain.get(key)
            guard Self.isValid(value) else { return nil }
            cached = value
            return value
        } catch Keychain.KeychainError.itemNotFound {
            return nil
        }
    }

    // MARK: - Generation

    static func generate() -> String {
        // 24 bytes = 32 chars base64 (4 * ceil(24/3)).
        var bytes = [UInt8](repeating: 0, count: 24)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            // Fallback — unlikely in practice but we must not crash.
            bytes = (0..<24).map { _ in UInt8.random(in: 0...255) }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func isValid(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
