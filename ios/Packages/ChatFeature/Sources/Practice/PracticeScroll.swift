import DesignSystem
import SwiftUI

/// Brings what has just come in on a practice page into view: the verdict,
/// and after a miss Merc's question, which is a call of its own and lands
/// seconds later. On a small phone both came in under the lower edge.
///
/// Only for what comes in while its problem is on the page: a finished one
/// opened again stays at the question. As in the chat, a student who has
/// moved the page since is left where they are.
public struct PracticeScroll: ViewModifier {
    private let state: PracticeItemState?
    @State private var parts = PracticeParts()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Goes on the `ScrollView` a `PracticeItemPanel` is in.
    public init(_ state: PracticeItemState?) { self.state = state }

    public func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .environment(\.practiceParts, parts)
                .modifier(StudentScrollTracking(watchesDrags: true) { [parts] in parts.scrolls($0) })
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [parts] in parts.page = $0 }
                .task(id: Self.page(state)) {
                    guard let state, parts.opens(state.item.itemId, isGraded: state.result != nil) else { return }
                    // Merc has his half second first.
                    try? await Task.sleep(for: .seconds(0.5))
                    guard !Task.isCancelled, !parts.hasQuestion else { return }
                    // A right answer goes up as far as the page allows, for
                    // the explanation and what comes next.
                    show(.verdict, toTop: state.result?.outcome == .correct, proxy)
                }
                .task(id: Self.asked(state)) {
                    parts.hasQuestion = Self.asked(state) != nil
                    guard parts.hasQuestion else { return }
                    try? await Task.sleep(for: .seconds(0.3))
                    guard !Task.isCancelled, parts.follows == state?.item.itemId else { return }
                    show(.question, toTop: false, proxy)
                }
                // Answering is asking to see what comes back.
                .onChange(of: state?.feedback?.pendingReply != nil) { _, isSent in
                    if isSent, let state { parts.follow(state.item.itemId) }
                }
        }
    }

    private func show(_ part: PracticePart, toTop: Bool, _ proxy: ScrollViewProxy) {
        guard !parts.studentMoved, Self.knowsTheStudent else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
            proxy.scrollTo(part, anchor: Self.anchor(toTop: toTop, height: parts.heights[part] ?? 0, page: parts.page))
        }
    }

    /// Nil: no further than it takes to see all of it. A part that doesn't
    /// fit is read from its top, and nil doesn't say which end would show.
    static func anchor(toTop: Bool, height: CGFloat, page: CGFloat) -> UnitPoint? {
        toTop || (page > 0 && height > page) ? .top : nil
    }

    /// Before macOS 15 nothing tells when the student scrolls: a wheel is no
    /// drag. There the page stays put.
    private static var knowsTheStudent: Bool {
        #if os(macOS)
        if #available(macOS 15.0, *) { return true }
        return false
        #else
        return true
        #endif
    }

    /// The problem on the page, and whether it has its verdict.
    static func page(_ state: PracticeItemState?) -> String? {
        state.map { "\($0.item.itemId) \($0.result != nil)" }
    }

    /// Merc's open question, one per turn.
    static func asked(_ state: PracticeItemState?) -> String? {
        guard let state, state.result != nil, let feedback = state.feedback, feedback.isOpen, feedback.question != nil else { return nil }
        return "\(state.item.itemId) \(feedback.turn)"
    }
}

enum PracticePart: Hashable { case verdict, question }

/// A class, so a layout can keep it up to date without redrawing the page.
@MainActor
final class PracticeParts {
    var heights: [PracticePart: CGFloat] = [:]
    var page: CGFloat = 0
    var hasQuestion = false
    /// The student has scrolled since the last thing they asked for.
    private(set) var studentMoved = false
    /// The problem whose verdict, or next question, came in on the page.
    private(set) var follows: String?
    private var isMoving = false
    private var awaitsVerdict: String?

    func scrolls(_ isMoving: Bool) {
        self.isMoving = isMoving
        if isMoving { studentMoved = true }
    }

    /// The student sent something: what comes back may move the page, unless
    /// they are moving it right now.
    func follow(_ item: String) {
        follows = item
        studentMoved = isMoving
    }

    /// A problem comes on the page, or gets its verdict there. True if the
    /// verdict has just come in.
    func opens(_ item: String, isGraded: Bool) -> Bool {
        let isNew = isGraded && awaitsVerdict == item
        awaitsVerdict = isGraded ? nil : item
        if isNew { follow(item) } else if follows != item { follows = nil }
        return isNew
    }
}

extension EnvironmentValues {
    @Entry var practiceParts: PracticeParts?
}

extension View {
    /// What `PracticeScroll` can bring into view.
    func practicePart(_ part: PracticePart) -> some View { modifier(PracticePartMark(part: part)) }
}

private struct PracticePartMark: ViewModifier {
    let part: PracticePart
    @Environment(\.practiceParts) private var parts

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [parts] in parts?.heights[part] = $0 }
            .id(part)
    }
}
