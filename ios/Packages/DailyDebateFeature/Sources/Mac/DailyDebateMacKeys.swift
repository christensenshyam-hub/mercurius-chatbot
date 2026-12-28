import NetworkingKit
#if os(macOS)
import SwiftUI
#endif

/// The Mac's keys in a Daily Debate, as pure rules (unit-tested):
///
/// - Escape leaves, like a lesson's Done, unless a round or a start is on
///   its way to the server (a lesson keeps Escape while a reply comes in).
///   Nothing else can be lost: the draft is kept on the device per (puzzle,
///   round) and the attempt on the server.
/// - Picking a side: ↑/← and ↓/→ move between For and Against, Return takes
///   the side picked. Nothing is taken on a single key: a side starts the
///   one attempt of the day.
/// - The composer: Return sends (Option-Return breaks the line, the Mac
///   field's own), as in the chat and a lesson.
enum DailyDebateMacKeys {
    static func escapeLeaves(isSending: Bool, isStarting: Bool) -> Bool {
        !isSending && !isStarting
    }

    /// The side highlighted after an arrow key. `step` < 0 is ↑/←, > 0 is
    /// ↓/→. From nothing, ↓ picks the first side (For) and ↑ the last.
    static func movedSide(_ current: DailyDebateSide?, by step: Int) -> DailyDebateSide? {
        let sides = DailyDebateSide.allCases
        guard !sides.isEmpty, step != 0 else { return current }
        guard let current, let index = sides.firstIndex(of: current) else {
            return step > 0 ? sides.first : sides.last
        }
        let moved = min(max(index + (step > 0 ? 1 : -1), 0), sides.count - 1)
        return sides[moved]
    }
}

#if os(macOS)
extension View {
    /// The side picker's keys (`DailyDebateMacKeys`): in the Tab loop
    /// whatever the Full Keyboard Access setting, like a lesson's check
    /// card, and given the keyboard as it appears. `onMove` gets -1 (↑/←)
    /// or 1 (↓/→); `onChoose` (Return) says whether a side was picked.
    func macSideKeys(focused: FocusState<Bool>.Binding, isEnabled: Bool,
                     onMove: @escaping (Int) -> Void, onChoose: @escaping () -> Bool) -> some View {
        self
            .focusable(isEnabled, interactions: .edit)
            .focused(focused)
            .focusEffectDisabled()
            .task {
                // Asked for in the same pass the picker appears, focus never
                // took on the Mac (the keys still arrived, so the rings that
                // follow focus never drew). Asked again after a beat it
                // takes often, not always: when the window had no first
                // responder SwiftUI may keep focus out of the detail column,
                // and without it the ring is missing: the
                // picked half's blue shows the side either way.
                for _ in 0..<5 {
                    focused.wrappedValue = true
                    try? await Task.sleep(for: .milliseconds(100))
                    if focused.wrappedValue || Task.isCancelled { break }
                }
            }
            .onKeyPress(phases: .down) { press in
                guard isEnabled, !press.modifiers.contains(.command) else { return .ignored }
                switch press.key {
                case .upArrow, .leftArrow:
                    onMove(-1)
                    return .handled
                case .downArrow, .rightArrow:
                    onMove(1)
                    return .handled
                case .return:
                    return onChoose() ? .handled : .ignored
                default:
                    return .ignored
                }
            }
    }
}
#endif
