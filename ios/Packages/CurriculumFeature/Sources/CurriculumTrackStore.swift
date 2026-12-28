import Foundation
import Observation
import SettingsFeature

/// Which course the learner is following.
/// Device-local, like the theme: nothing here reaches the server, and a
/// reset ("Start Over") leaves it alone.
///
/// The track only decides where the app opens (Home's next lesson, the
/// path's switch, the Mac's sidebar order). It never locks anything: both
/// courses stay open, each with its own progress.
///
/// Storage (strings in the `PreferenceStore`):
/// - `storageKey` — the track's raw value. Absent until the learner picks
///   one, which reads as the Deep dive, so installs from before Basics open
///   exactly where they did.
///
/// The Basics text size (A, A+, A++) is gone: text follows the system's own
/// size. `init` deletes what older builds stored for it.
@MainActor
@Observable
public final class CurriculumTrackStore {
    /// The course Home and the path open on. Never a course that isn't
    /// offered: a stored Basics choice waits, unused, and comes back if
    /// Basics does.
    public var track: CurriculumTrack { offersBasics ? chosen : .deepDive }
    private var chosen: CurriculumTrack
    /// The learner picked a track (onboarding's cards or the switch).
    public private(set) var hasChosen: Bool

    /// Whether Basics is offered (`BasicsAccess`, set by AppFeature). The one
    /// answer every way into Basics asks for.
    @ObservationIgnored public var basicsRule: @MainActor () -> Bool = { true }
    public var offersBasics: Bool { basicsRule() }
    /// The courses to show, in order.
    public var courses: [CurriculumTrack] { CurriculumTrack.allCases.filter(offers) }

    public func offers(_ track: CurriculumTrack) -> Bool { track != .basics || offersBasics }

    /// Whether this learner picked Basics at some point.
    public var hasChosenBasics: Bool { hasChosen && chosen == .basics }

    private let preferences: PreferenceStore
    private let storageKey: String

    public init(
        preferences: PreferenceStore = UserDefaultsPreferenceStore(),
        storageKey: String = "com.mayoailiteracy.mercurius.curriculumTrack"
    ) {
        self.preferences = preferences
        self.storageKey = storageKey
        let stored = preferences.string(for: storageKey).flatMap(CurriculumTrack.init(rawValue:))
        self.chosen = stored ?? .deepDive
        self.hasChosen = stored != nil
        for key in [".readingSize", ".readingSizeOffered"] where preferences.string(for: storageKey + key) != nil {
            preferences.set(nil, for: storageKey + key)
        }
    }

    /// Follow `track` from now on.
    public func choose(_ track: CurriculumTrack) {
        guard offers(track) else { return }
        chosen = track
        hasChosen = true
        preferences.set(track.rawValue, for: storageKey)
    }
}
