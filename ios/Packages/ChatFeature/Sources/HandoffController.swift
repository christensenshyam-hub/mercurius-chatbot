import DesignSystem
import NetworkingKit
import SwiftUI

/// The chat page as it was at the tap: it stays until the scene covers it, so
/// a quick switch never shows the new page around someone still leaving the
/// old one.
struct HeldChatPage: Equatable {
    var messages: [ChatMessage]
    var phase: ChatViewModel.Phase
    var mode: ChatMode
    var answersFirst: Bool

    /// Only a chat with nothing grave in it is ever held.
    var host: CastMember { ChatCast.host(of: mode.castTask, in: messages, isQuiet: false) }
    var theme: BrandTheme { BrandTheme(mode.host) }
}

/// Someone else takes over the chat, on the white iPhone (docs/merc-motion/
/// HANDOFFS.md): the mode sheet and New chat both come here. It plays what
/// `HandoffPolicy` says beside the change of mode, which starts with the tap
/// and never waits for it.
///
/// The night look and the Mac don't use it: there a mode has its explanation
/// sheet and then changes.
@MainActor
@Observable
public final class HandoffController {
    /// What the student picked.
    struct Goal: Equatable {
        var mode: ChatMode
        /// Which ordinary chat, with coaching on.
        var style: TutoringStyle?
        var isNewChat = false
    }

    /// What decides between the kinds of scene, as the chat last read it.
    struct Surroundings: Equatable {
        var isWhite = false
        var voiceOver = false
        var reduceMotion = false
        var hasHugeText = false
    }

    /// The showing that is on the screen.
    private(set) var run: HandoffRun?
    /// Goes up when the old page fades to the new one (Reduce Motion).
    private(set) var crossfades = 0
    /// Goes up when VoiceOver has been told who is here: the chat's title
    /// takes the focus.
    private(set) var arrivals = 0
    /// Goes up when the header and the message box slide in.
    private(set) var entrances = 0

    var surroundings = Surroundings() {
        // Turned on in the middle of a scene: it was meant for someone else.
        didSet {
            let now = surroundings, old = oldValue
            if (now.reduceMotion && !old.reduceMotion) || (now.voiceOver && !old.voiceOver) || (!now.isWhite && old.isWhite) { interrupt() }
        }
    }
    /// Whoever stands on the page, at rest.
    var standing: HandoffStanding? { didSet { landWhenReady() } }

    /// Skip was pressed a moment ago. The page's own buttons are under it, and
    /// a second quick tap was for Skip.
    private(set) var wasJustSkipped = false

    private var held: HeldChatPage?
    /// The page fades to the new one when it is there. Until then it is the
    /// live one: help lines may come into it.
    private var fades = false
    private var leaverSeat: CGRect?
    /// The new page is in the model.
    private var hasArrived = false

    @ObservationIgnored private var isChanging = false
    /// Goes up with every pick, so a change that ends late can't touch the
    /// scene after it.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var marks: [() -> Void] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let announce: (String) -> Void

    public convenience init() { self.init(defaults: .standard) }

    init(defaults: UserDefaults, announce: ((String) -> Void)? = nil) {
        self.defaults = defaults
        self.announce = announce ?? { words in
            var spoken = AttributedString(words)
            // The focus moves right after it, and must not cut it off.
            spoken.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(spoken).post()
        }
    }

    // MARK: What the page shows

    /// The old page, while it still has to look as it did.
    var page: HeldChatPage? {
        guard let held, let run else { return nil }
        return run.isPlaying && !run.hasCovered ? held : nil
    }

    var isPlaying: Bool { run?.isPlaying ?? false }

    /// The scene draws the two of them, so the page doesn't.
    var hasFigures: Bool { run.map { $0.isPlaying && !$0.wentOnAlone } ?? false }

    /// Over the whole screen, tab bar and all. A host with a tab bar draws it
    /// (`handoffCover`).
    var cover: HandoffRun? { run.flatMap { $0.isPlaying && $0.script.kind != .short ? $0 : nil } }
    /// Over the messages alone.
    var overMessages: HandoffRun? { run.flatMap { $0.isPlaying && $0.script.kind == .short ? $0 : nil } }

    /// A full scene gives way to the page. Skipped or cut short, it is just
    /// gone.
    var givesWay: Bool { cover.map { $0.script.kind == .full && $0.isLeaving } ?? false }

    var seats: HandoffSeats {
        guard let run else { return HandoffSeats() }
        let lands = hasArrived && page == nil && !run.wentOnAlone
        return HandoffSeats(from: leaverSeat, to: lands ? standing.flatMap { $0.member == run.script.to ? $0.seat : nil } : nil)
    }

    // MARK: The change

    /// Whether picking `goal` lets the arriving host explain it, in place of
    /// the explanation sheet.
    func introduces(_ goal: Goal, from model: ChatViewModel) -> Bool {
        guard surroundings.isWhite, goal.mode != model.currentMode else { return false }
        return goal.mode != .socratic || !ModeDescriptionStore.hasMet(.merc, defaults: defaults)
    }

    /// Asks for the change and plays beside it. A second tap while the server
    /// hasn't answered does nothing; a pick after that ends the scene before.
    @discardableResult
    func change(_ model: ChatViewModel, to goal: Goal, title: String) -> Task<Bool, Never>? {
        guard !isChanging, model.modeSwitchInFlight == nil else { return nil }
        interrupt()
        isChanging = true
        turn += 1
        let turn = turn
        begin(model, goal, title: title)
        return Task {
            let worked = await ask(model, goal)
            isChanging = false
            if turn == self.turn { worked ? arrived(model) : failed() }
            return worked
        }
    }

    private func ask(_ model: ChatViewModel, _ goal: Goal) async -> Bool {
        if goal.isNewChat { return await model.startNewConversation(in: goal.mode, isInUse: true) }
        if let style = goal.style { return await model.setTutoring(style, isInUse: true) }
        return await model.switchMode(to: goal.mode, isInUse: true)
    }

    private func begin(_ model: ChatViewModel, _ goal: Goal, title: String) {
        let target = goal.isNewChat ? nil : model.threadToOpen(in: goal.mode, style: goal.style)
        let from = model.host, to = target?.host ?? goal.mode.host
        hasArrived = false
        fades = false
        marks = []
        // A debate from before there was a cast is still Merc's.
        guard goal.mode != model.currentMode, to == goal.mode.host else { return }
        let isFirst = !ModeDescriptionStore.hasMet(to, defaults: defaults)
        let facts = HandoffPolicy.Facts(
            from: from, to: to, isFirst: isFirst, isQuiet: model.isQuiet || target?.isQuiet == true,
            voiceOver: surroundings.voiceOver, reduceMotion: surroundings.reduceMotion,
            hasHugeText: surroundings.hasHugeText, isWhite: surroundings.isWhite)
        let isGuided = goal.mode == .socratic && (goal.style ?? (model.coachEnabled ? model.newChatTutoring : .guideFirst)) == .guideFirst
        func script(_ kind: HandoffKind) -> HandoffScript {
            switch to {
            case .mars: .toMars(from: from, kind)
            case .luna: .toLuna(from: from, kind)
            default: .toMerc(from: from, mode: title, isGuided: isGuided, kind)
            }
        }
        let meets = { [defaults] in
            ModeDescriptionStore.markMet(to, defaults: defaults)
            // His line has just said what guiding is.
            if to == .merc, isGuided, isFirst { ModeDescriptionStore.markSeen(.socratic, defaults: defaults) }
        }
        switch HandoffPolicy.plan(facts) {
        case .scene(let kind):
            marks = [meets]
            leaverSeat = standing.flatMap { $0.member == from ? $0.seat : nil }
            held = HeldChatPage(model)
            run = HandoffRun(script(kind), waitsForPage: true) { [weak self] _ in self?.ended() }
        case .crossfade:
            fades = true
        case .none:
            guard surroundings.isWhite, surroundings.voiceOver, !facts.isQuiet, from != to else { return }
            let words = script(.still).announcement(isFirst: isFirst)
            marks = [meets, { [weak self] in
                self?.announce(words)
                self?.arrivals += 1
            }]
        }
    }

    // MARK: How it goes on

    private func arrived(_ model: ChatViewModel) {
        // Help lines nobody knew of before the thread was open.
        if model.isQuiet {
            marks = []
            held = nil
            return interrupt()
        }
        hasArrived = true
        if fades { crossfades += 1 }
        settle()
        landWhenReady()
    }

    private func failed() {
        marks = []
        held = nil
        run?.finish(.failed)
    }

    /// The student has met them once the mode has changed and, with a scene,
    /// its first picture was there. Not at the end: the app may be closed in
    /// the middle of it.
    func settle() {
        guard hasArrived, run.map(\.hasBegun) ?? true else { return }
        let marks = marks
        self.marks = []
        marks.forEach { $0() }
    }

    func slideIn() { entrances += 1 }

    /// The scene covers the old page now.
    func covered() { landWhenReady() }

    private func landWhenReady() {
        guard hasArrived, page == nil, let run, run.isPlaying, !run.isPageReady else { return }
        if standing?.member == run.script.to { return run.pageIsReady() }
        // They may have no place on it at all: a long thread, a small room.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, self.run === run, hasArrived, page == nil else { return }
            run.pageIsReady()
        }
    }

    /// Something else has the screen: the page is simply there, in whichever
    /// mode it is.
    public func interrupt() { run?.finish(.interrupted) }

    private func ended() {
        if run?.end == .skipped {
            wasJustSkipped = true
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                self?.wasJustSkipped = false
            }
        }
        // Skipped before the server answered, it was still seen: `settle` runs
        // when it does.
        settle()
        if run?.hasBegun != true { marks = [] }
        run = nil
        held = nil
        leaverSeat = nil
    }
}

extension HeldChatPage {
    @MainActor init(_ model: ChatViewModel) {
        self.init(messages: model.displayedMessages, phase: model.displayedPhase, mode: model.currentMode,
                  answersFirst: model.answersFirst)
    }
}

#if os(iOS)
public extension View {
    /// Draws a full handoff over this view and its bars. On the outermost view
    /// that is the student's whole screen.
    func handoffCover(_ handoff: HandoffController) -> some View { modifier(HandoffCover(handoff: handoff)) }
}

private struct HandoffCover: ViewModifier {
    let handoff: HandoffController

    func body(content: Content) -> some View {
        content
            // Nothing under it can be reached, by touch or by VoiceOver, until
            // it gives way.
            .accessibilityHidden(handoff.cover.map { !$0.isLeaving } ?? false)
            .overlay {
                if let run = handoff.cover {
                    HandoffView(run, seats: handoff.seats)
                        .brandLook(.white)
                        .id(ObjectIdentifier(run))
                }
            }
            .overlay(alignment: .topTrailing) {
                if handoff.wasJustSkipped {
                    Color.clear
                        .frame(width: 130, height: 56)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
    }
}

/// The header and the message box come in from their own edge when a full
/// scene gives way: under it until then, in their place. Only the picture
/// moves, so nothing on the page is laid out again.
struct SlidesIn: ViewModifier {
    let from: VerticalEdge
    let handoff: HandoffController

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: handoff.entrances) { view, away in
            view.visualEffect { [from] view, page in
                view.offset(y: (from == .top ? -1 : 1) * (page.size.height + 60) * away)
            }
        } keyframes: { _ in
            MoveKeyframe(1)
            LinearKeyframe(1, duration: 0.12)
            SpringKeyframe(0, duration: 0.5, spring: .init(duration: 0.45, bounce: 0.12))
        }
    }
}

/// Reduce Motion: each time `turn` goes up, a picture of the screen as it was
/// fades away over what is there now. The arrival is a lot of work at once,
/// and an animation of the page itself would lose its first half to it.
struct FadesFromBefore: UIViewRepresentable {
    let turn: Int

    final class Coordinator { var turn = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        context.coordinator.turn = turn
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard context.coordinator.turn != turn else { return }
        context.coordinator.turn = turn
        guard let window = view.window, let before = window.snapshotView(afterScreenUpdates: false) else { return }
        before.isUserInteractionEnabled = false
        window.addSubview(before)
        UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut) {
            before.alpha = 0
        } completion: { _ in
            before.removeFromSuperview()
        }
    }
}

/// Tells the controller what the chat around it is doing.
struct FollowsHandoff: ViewModifier {
    let handoff: HandoffController
    /// Help lines on the page, or the chat is closed for age.
    let isQuiet: Bool
    let surroundings: HandoffController.Surroundings

    func body(content: Content) -> some View {
        content
            .background(FadesFromBefore(turn: handoff.crossfades).accessibilityHidden(true))
            .onChange(of: surroundings, initial: true) { handoff.surroundings = surroundings }
            .onChange(of: isQuiet) { if isQuiet { handoff.interrupt() } }
            .onChange(of: handoff.run?.hasBegun) { handoff.settle() }
            .onChange(of: handoff.run?.hasCovered) { handoff.covered() }
            // The keyboard stands in front of a scene. It goes once the page is
            // covered, so nobody sees the page make room; and a closing sheet
            // may bring it back.
            .onChange(of: handoff.cover?.hasCovered) { _, covered in
                if covered == true { closeKeyboard() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                if let scene = handoff.cover, scene.hasCovered, !scene.isLeaving { closeKeyboard() }
            }
            .onChange(of: handoff.givesWay) { _, givesWay in
                if givesWay { handoff.slideIn() }
            }
            .onDisappear { handoff.interrupt() }
    }

    private func closeKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
#endif
