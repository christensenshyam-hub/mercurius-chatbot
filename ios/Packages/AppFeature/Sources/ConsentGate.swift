import Foundation

/// The versioned data-use agreement. `storageKey` holds the version the user
/// last agreed to (0 = never) in `UserDefaults.standard`, so a reinstall
/// re-asks; bumping `currentVersion` re-shows the disclosure to every
/// existing install. Pure so it runs under `swift test`.
public enum ConsentGate {
    public static let currentVersion = 1
    public static let storageKey = "consentVersion"

    public static func needsGate(storedVersion: Int) -> Bool {
        storedVersion < currentVersion
    }
}
