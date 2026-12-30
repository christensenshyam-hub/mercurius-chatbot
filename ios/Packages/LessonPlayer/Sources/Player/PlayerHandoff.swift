import DesignSystem
import Observation
import SwiftUI

/// Whom the student has seen come in, in the app's own book: the player
/// stores nothing itself.
public struct LessonHandoffs {
    public var hasMet: @MainActor (CastMember) -> Bool
    public var markMet: @MainActor (CastMember) -> Void

    public init(hasMet: @escaping @MainActor (CastMember) -> Bool, markMet: @escaping @MainActor (CastMember) -> Void) {
        self.hasMet = hasMet
        self.markMet = markMet
    }

    /// Without a book nobody is new.
    public static var none: LessonHandoffs { .init(hasMet: { _ in true }, markMet: { _ in }) }
}

/// Mina's entrance and Sol's, over a page that is already in its new state:
/// the step has changed and the hint is there before either begins, and
/// nothing waits for them.
@MainActor
@Observable
final class PlayerHandoff {
    /// What the page can tell about how the student reads it.
    struct Reader: Equatable {
        var voiceOver = false
        var reduceMotion = false
        var hasHugeText = false
        var isWhite = false
    }

    private(set) var run: HandoffRun?
    /// She or he has just come in over the whole screen, so on the page they
    /// only stand there: the gesture has been made.
    private(set) var cameInFull: CastMember?
    /// Where they stand on the page, in global coordinates.
    var seats: [CastMember: CGRect] = [:]

    /// Someone who turns on VoiceOver or Reduce Motion wants no scene from
    /// that moment on.
    var reader = Reader() {
        didSet {
            if (reader.voiceOver && !oldValue.voiceOver) || (reader.reduceMotion && !oldValue.reduceMotion) { end() }
        }
    }

    @ObservationIgnored private let book: LessonHandoffs
    @ObservationIgnored private let say: @MainActor (String) -> Void

    init(book: LessonHandoffs, say: @escaping @MainActor (String) -> Void = PlayerHandoff.announce) {
        self.book = book
        self.say = say
    }

    /// Mina comes in with her step. The old step is still on the page.
    @discardableResult
    func bringMina(isQuiet: Bool) -> HandoffPlan {
        begin(.mina, beside: .merc, isQuiet: isQuiet) { .toMina(from: .merc, $0) }
    }

    /// Sol brings the hint that is on the page already.
    @discardableResult
    func bringSol(beside host: CastMember, isQuiet: Bool) -> HandoffPlan {
        begin(.sol, beside: host, isQuiet: isQuiet) { .toSol(beside: host, $0) }
    }

    private func begin(_ member: CastMember, beside host: CastMember, isQuiet: Bool,
                       _ script: (HandoffKind) -> HandoffScript) -> HandoffPlan {
        end()
        cameInFull = nil
        // Whatever is known is from an earlier step.
        seats[member] = nil
        guard reader.isWhite else { return .none }
        let isFirst = !book.hasMet(member)
        let plan = HandoffPolicy.plan(.init(from: host, to: member, isFirst: isFirst, isQuiet: isQuiet, voiceOver: reader.voiceOver,
                                            reduceMotion: reader.reduceMotion, hasHugeText: reader.hasHugeText))
        switch plan {
        case .scene(let kind):
            if kind != .short { cameInFull = member }
            run = HandoffRun(script(kind), waitsForPage: member == .mina && kind == .short) { [weak self] _ in self?.run = nil }
        case .none where reader.voiceOver && !isQuiet:
            say(script(.full).announcement(isFirst: isFirst))
            book.markMet(member)
        case .crossfade, .none:
            break
        }
        return plan
    }

    /// Its first frame is on the screen: from now on they have met.
    func hasBegun() {
        if let run { book.markMet(run.script.to) }
    }

    /// The student left, answered, opened something, or has to see help.
    func end() { run?.finish(.interrupted) }

    /// The scene draws them, so the page doesn't.
    func isAway(_ member: CastMember) -> Bool { run?.script.to == member }

    /// Mina's step is there but not to be seen yet: the scene is still
    /// covering the page she comes to.
    var hidesStep: Bool { isCoveringForMina && run?.script.kind != .short }

    /// Her short scene spreads over the old step, which stays as it is until
    /// the colour is over all of it, and changes for hers there.
    var keepsOldStep: Bool { isCoveringForMina && run?.script.kind == .short }

    private var isCoveringForMina: Bool {
        guard let run, run.script.to == .mina else { return false }
        return !run.hasCovered
    }

    static func announce(_ words: String) {
        // The heading takes the focus next, which would cut off a plain one.
        var spoken = AttributedString(words)
        spoken.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(spoken).post()
    }
}

extension EnvironmentValues {
    @Entry var playerHandoff: PlayerHandoff?
}

/// The scene itself. Full and still ones cover the window; a short one covers
/// the step alone, and touches go through it.
struct PlayerHandoffLayer: View {
    let handoff: PlayerHandoff
    let isShort: Bool
    @Environment(\.isShortLessonPage) private var isShortPage

    var body: some View {
        if let run = handoff.run, (run.script.kind == .short) == isShort {
            Group {
                if isShort {
                    GeometryReader { page in view(run, expected: expected(run, on: page.frame(in: .global))) }
                } else {
                    view(run)
                }
            }
            .id(ObjectIdentifier(run))
            .transition(.identity)
        }
    }

    private func view(_ run: HandoffRun, expected: CGRect? = nil) -> HandoffView {
        HandoffView(run, seats: HandoffSeats(to: handoff.seats[run.script.to], expected: expected))
    }

    /// Only Mina comes in before her page is there. On a short page her row
    /// is one line, without a place to land.
    private func expected(_ run: HandoffRun, on page: CGRect) -> CGRect? {
        run.script.to == .mina && !isShortPage ? HelperRow.firstSeat(on: page) : nil
    }
}
