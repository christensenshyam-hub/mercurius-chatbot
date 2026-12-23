import Foundation
import NetworkingKit
import Observation

/// What may happen before a student has agreed: nothing. This owns the three
/// facts that decide it (the age band, the stored agreement, the anonymous
/// ID), and every button on the first-run screens ends up here, so the tests
/// drive the same code the screens do.
///
/// - The anonymous ID is made in `agree()` ("Got it"), or at a launch where
///   the agreement is already on record. Nowhere earlier.
/// - While the agreement is missing, withdrawn, or behind the under-13 stop,
///   `SessionIdentity` refuses to hand out an ID and `APIClient` refuses to
///   send, whoever asks.
@MainActor
@Observable
public final class AppGate {
    public let ageLock: AgeLock
    /// Why the app couldn't start, for the start-up failure screen.
    private(set) var failure: String?

    /// Behind the under-13 stop, the anonymous ID this device still holds, if
    /// any: the only key to what the server has, which the stop screen lets a
    /// parent copy.
    private(set) var idKeptBehindStop: String?

    @ObservationIgnored private let identity: SessionIdentity
    @ObservationIgnored private let defaults: UserDefaults
    /// Set by `AppEnvironment`: end what is running when the stop comes up.
    @ObservationIgnored var stopWork: (@MainActor () -> Void)?

    static let ageUnreadable = "Mercurius couldn't read what it saved on this device. Unlock the device and try again."
    static let idUnavailable = "Could not create a session on this device. Please restart the app."

    init(ageLock: AgeLock, identity: SessionIdentity, defaults: UserDefaults) {
        self.ageLock = ageLock
        self.identity = identity
        self.defaults = defaults
        ageLock.onStop = { [weak self] in self?.stop() }
    }

    /// The agreement on record, read from the defaults `@AppStorage` reads.
    var consentIsCurrent: Bool { OnboardingFlow.consentIsCurrent(defaults: defaults) }

    /// A launch: read the band, then open the ID only for a student who
    /// agreed and isn't stopped. An install that agreed before bands existed
    /// has none and is let through, unasked. On a failure nothing is made and
    /// `failure` says why; calling it again retries.
    func start() async {
        failure = nil
        do {
            try await ageLock.load()
        } catch {
            identity.forbid()
            failure = Self.ageUnreadable
            return
        }
        guard !ageLock.isStopped else {
            // Also finishes a stop an earlier launch didn't get to the end of.
            stop()
            return
        }
        guard consentIsCurrent else {
            identity.forbid()
            return
        }
        identity.permit()
        let identity = identity
        do {
            _ = try await Task.detached(priority: .userInitiated) { try identity.current() }.value
        } catch {
            identity.forbid()
            failure = Self.idUnavailable
        }
    }

    /// "Got it", after "Agree and continue": the one place consent is
    /// recorded and a first ID is made. False when the stop is up or the ID
    /// can't be stored; consent is then not recorded either.
    func agree() -> Bool {
        guard !ageLock.isStopped else { return false }
        identity.permit()
        do {
            _ = try identity.current()
        } catch {
            identity.forbid()
            failure = Self.idUnavailable
            return false
        }
        defaults.set(ConsentGate.currentVersion, forKey: ConsentGate.storageKey)
        return true
    }

    /// "Not now": no agreement, no ID, no request. Also drops one an earlier
    /// launch recorded without finishing the first run.
    func notNow() {
        dropConsent()
    }

    /// Consent withdrawn in Settings, which has deleted the ID by then. The
    /// age range goes too; coming back asks again.
    func withdrawConsent() {
        dropConsent()
        ageLock.forgetUnlessStopped()
    }

    /// Look for the ID again, if the Keychain couldn't be read when the stop
    /// came up (each time the app comes forward). Only reads.
    func readIDKeptBehindStop() {
        guard ageLock.isStopped, idKeptBehindStop == nil else { return }
        idKeptBehindStop = try? identity.existing()
    }

    private func dropConsent() {
        identity.forbid()
        defaults.set(0, forKey: ConsentGate.storageKey)
    }

    /// The under-13 stop came up, from the age screen or from chat.
    private func stop() {
        identity.forbid()
        // `endChatOnly` records nothing: the next launch opens as before.
        if !ageLock.isStoppedForThisLaunch { dropConsent() }
        stopWork?()
        // Now, so the parent's note is there from the screen's first layout.
        readIDKeptBehindStop()
    }
}
