import Foundation
import NetworkingKit

/// The only thing kept about a student's age: which of three ranges it fell
/// in, on this device. Never the number, never sent, never logged.
public enum AgeBand: Sendable, Equatable, CaseIterable {
    case under13
    case teen13to17
    case adult18plus

    /// What is written to the Keychain: words, so no stored value holds a
    /// number at all.
    var storedValue: String {
        switch self {
        case .under13: return "child"
        case .teen13to17: return "teen"
        case .adult18plus: return "adult"
        }
    }

    init?(storedValue: String) {
        guard let band = Self.allCases.first(where: { $0.storedValue == storedValue }) else { return nil }
        self = band
    }
}

/// Reads what the student typed on the age screen. The number exists only
/// inside `band(from:)`; callers get the band.
enum AgeEntry {
    static let plausibleAges = 1...120

    /// The band for a typed whole number, or nil when it isn't an age
    /// (letters, a decimal, 0, 300). Any script's decimal digits count, and
    /// the invisible direction marks some keyboards add are ignored.
    static func band(from typed: String) -> AgeBand? {
        guard let age = wholeNumber(in: typed), plausibleAges.contains(age) else { return nil }
        switch age {
        case ..<13: return .under13
        case 13..<18: return .teen13to17
        default: return .adult18plus
        }
    }

    /// Whether anything was typed: all Continue waits for.
    static func isEmpty(_ typed: String) -> Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func wholeNumber(in typed: String) -> Int? {
        let scalars = typed.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
            .filter { $0.properties.generalCategory != .format }
        guard !scalars.isEmpty else { return nil }
        var value = 0
        for scalar in scalars {
            guard scalar.properties.generalCategory == .decimalNumber,
                  let digit = scalar.properties.numericValue else { return nil }
            value = value * 10 + Int(digit)
            // Past any plausible age: stop before a long entry can overflow.
            guard value <= plausibleAges.upperBound else { return nil }
        }
        return value
    }
}

/// The band's Keychain item. Its own service, apart from the session ID, so
/// erasing one never touches the other. `Keychain` writes it as
/// `AfterFirstUnlockThisDeviceOnly` and never marks it synchronizable: it
/// stays on this device and out of iCloud. On iOS a Keychain item outlives
/// the app, so reinstalling doesn't ask again. (On a Mac it is in the login
/// keychain, which a deleted app also leaves behind; see `Keychain`.)
struct AgeBandStore: Sendable {
    static let service = "com.mayoailiteracy.mercurius.age"
    static let key = "age_band"

    let keychain: KeychainStore

    /// nil: nothing stored (or a value no version wrote). Throws when the
    /// Keychain can't be read, as before the first unlock after a restart:
    /// the band is then unknown, never "adult". Reading writes nothing.
    func read() throws -> AgeBand? {
        do {
            return AgeBand(storedValue: try keychain.get(Self.key))
        } catch Keychain.KeychainError.itemNotFound {
            return nil
        }
    }

    func write(_ band: AgeBand) throws {
        try keychain.set(band.storedValue, for: Self.key)
    }

    func clear() throws {
        try keychain.delete(Self.key)
    }
}

/// The marker versions 2.3.0 to 2.3.2 left in `UserDefaults` for an under-13
/// answer: when it happened, holding for 7 days. Only read, to carry a stop
/// still in force into the band; then removed.
enum LegacyAgeBlock {
    static let storageKey = "ageBlockedAt"
    static let coolOff: TimeInterval = 7 * 24 * 60 * 60

    /// A clock set back to before the block keeps it in force.
    static func isActive(blockedAt: TimeInterval?, now: Date) -> Bool {
        guard let blockedAt, blockedAt > 0 else { return false }
        return now.timeIntervalSince1970 - blockedAt < coolOff
    }
}
