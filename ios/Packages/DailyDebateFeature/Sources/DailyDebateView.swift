import SwiftUI
import DesignSystem
import NetworkingKit

/// The Daily Debate screen: the topic, For or Against, five rounds with a
/// tile and a one-line reason after each, then the result. Presented over
/// Home or the Curriculum tab; `onClose` takes it away. Leaving mid-debate is
/// safe: the server keeps the attempt and the device keeps the draft.
public struct DailyDebateView: View {
    @State private var model: DailyDebateGameModel
    private let center: DailyDebateCenter
    private let onClose: () -> Void

    @State private var showStats = false
    /// How the last report went. Kept after the alert goes, so its text holds
    /// still while it animates out.
    @State private var reportOutcome: DailyDebateReportOutcome?
    @State private var showReportOutcome = false
    @FocusState private var composerFocused: Bool
    #if os(macOS)
    /// The side the arrow keys picked (Return takes it).
    @State private var keyedSide: DailyDebateSide?
    @FocusState private var sidesFocused: Bool
    @NightSettings private var night
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The line (`lastRound`) the student has answered, and the one at which
    /// help lines came up.
    @State private var answeredLine: Int?
    @State private var quietLine: Int?

    public init(center: DailyDebateCenter, target: DailyDebateTarget, onClose: @escaping () -> Void) {
        _model = State(initialValue: center.makeGame(target))
        self.center = center
        self.onClose = onClose
    }

    init(model: DailyDebateGameModel, center: DailyDebateCenter, onClose: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.center = center
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandColor.background.ignoresSafeArea()
                stageView
            }
            .navigationTitle(model.number.map(DailyDebateCopy.numbered) ?? DailyDebateCopy.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(macOS)
                // The Mac's way back, where a lesson keeps its Done.
                ToolbarItem(placement: .navigation) {
                    macDoneButton
                }
                #else
                ToolbarItem(placement: .cancellationAction) {
                    Button(DailyDebateCopy.close, action: onClose)
                        .accessibilityIdentifier("dailyDebate.close")
                }
                #endif
                if center.stats != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showStats = true
                        } label: {
                            Label(DailyDebateCopy.stats, systemImage: "chart.bar")
                        }
                        .accessibilityIdentifier("dailyDebate.stats")
                    }
                }
            }
        }
        .tint(BrandAppearance.tint)
        .task { await model.load() }
        .reportOutcomeAlert(reportOutcome, isPresented: $showReportOutcome)
        .sheet(isPresented: $showStats) {
            DailyDebateStatsView(stats: center.stats ?? .empty, onClose: { showStats = false })
                #if os(macOS)
                .frame(minWidth: 420, idealWidth: 480, minHeight: 440, idealHeight: 520)
                #endif
        }
        .sheet(isPresented: Binding(
            get: { model.crisisMessage != nil },
            set: { if !$0 { model.crisisMessage = nil } }
        )) {
            ScrollView {
                CrisisSupportView(closeTitle: DailyDebateCopy.crisisClose) { model.crisisMessage = nil }
                    .padding(BrandSpacing.xl)
            }
            .background(BrandColor.background.ignoresSafeArea())
            #if os(macOS)
            .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 600)
            #endif
        }
    }

    #if os(macOS)
    /// Done, in the window's toolbar. Escape takes it unless a round or a
    /// start is on its way (`DailyDebateMacKeys.escapeLeaves`).
    private var macDoneButton: some View {
        let escapeLeaves = DailyDebateMacKeys.escapeLeaves(isSending: model.isSending,
                                                           isStarting: model.isStarting)
        return Button(action: onClose) {
            Label(DailyDebateCopy.macDone, systemImage: "chevron.backward")
        }
        // A toolbar button's own look (the detail column's views use
        // borderless buttons).
        .buttonStyle(.automatic)
        .keyboardShortcut(escapeLeaves ? .cancelAction : nil)
        .help(DailyDebateCopy.macDoneHelp(escapeLeaves: escapeLeaves))
        .accessibilityLabel(DailyDebateCopy.macDoneSpoken)
        .accessibilityIdentifier("dailyDebate.close")
    }

    /// Night's focus ring around both sides while they have the keyboard
    /// and no side is picked yet (WCAG 2.4.7): focus shows without
    /// pre-picking a side, which a single Return would then take.
    @ViewBuilder
    private var macSidesGroupRing: some View {
        if sidesFocused, keyedSide == nil, !model.isStarting {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .inset(by: -6 - night.focusRingWidth / 2)
                .stroke(Night.focusRing, lineWidth: night.focusRingWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Night's focus ring around the side the arrow keys picked. Not tied
    /// to `sidesFocused`: SwiftUI doesn't always give the sides
    /// the focus they ask for when the game opens in the detail column, yet
    /// the arrow keys still reach them — and `keyedSide` only moves when
    /// they do. So the side Return would take always wears the ring.
    @ViewBuilder
    private func macKeyedSideRing(_ side: DailyDebateSide) -> some View {
        if keyedSide == side, !model.isStarting {
            Capsule()
                .inset(by: -3 - night.focusRingWidth / 2)
                .stroke(Night.focusRing, lineWidth: night.focusRingWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
    #endif

    @ViewBuilder
    private var stageView: some View {
        switch model.stage {
        case .loading:
            VStack(spacing: BrandSpacing.md) {
                MercMascot(.thinking, size: 96, activity: .aiThinking)
                ProgressView()
                    .accessibilityLabel(DailyDebateCopy.loading)
            }
        case .finishFirst(let earlier, let todayNumber):
            finishFirst(earlier, todayNumber: todayNumber)
        case .pickSide:
            pickSide
        case .debating:
            debate
        case .result:
            DailyDebateResultView(model: model, center: center, onShowStats: { showStats = true }, onReport: report)
        case .blocked(let message):
            stateMessage(message, mercState: .sleep, retry: nil)
        case .failed(let message):
            stateMessage(message, mercState: .thinking) { Task { await model.retryLoad() } }
        }
    }

    private func report(_ line: DailyDebateReportable, reason: ReportReason) {
        Task {
            reportOutcome = await model.report(line, reason: reason)
            showReportOutcome = true
        }
    }

    // MARK: - Finish first

    /// An earlier debate is still open: starting today's would close it for
    /// good, so finishing it comes first (API.md §3.3).
    private func finishFirst(_ earlier: DailyDebateOpenAttempt, todayNumber: Int?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                Text(DailyDebateCopy.numbered(earlier.puzzleNumber))
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.accentText)
                    .accessibilityAddTraits(.isHeader)
                if let title = earlier.title {
                    Text(title)
                        .font(BrandFont.roundedTitle)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DebateTileRow(earlier.tiles.kinds, size: 26, spacing: 6)
                Text(DailyDebateCopy.finishEarlierDetail)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: BrandSpacing.sm) {
                    BrandButton(DailyDebateCopy.finish(earlier.puzzleNumber), style: .primary,
                                isEnabled: !model.isStarting) {
                        Task { await model.finishEarlier() }
                    }
                    .macDefaultAction()
                    .accessibilityIdentifier("dailyDebate.finishFirst")
                    if let todayNumber {
                        BrandButton(DailyDebateCopy.playToday(todayNumber), style: .ghost,
                                    isEnabled: !model.isStarting) {
                            model.playTodayInstead()
                        }
                        .accessibilityIdentifier("dailyDebate.playTodayInstead")
                    }
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
            }
            .padding(BrandSpacing.xl)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Pick a side

    private var pickSide: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                motionHeader(showsSides: false)
                #if os(iOS)
                // At the largest sizes the page is for the words.
                if dynamicTypeSize < .accessibility3 {
                    HStack(alignment: .bottom, spacing: BrandSpacing.md) {
                        CastView(.mars, .act)
                        CastLabel(.mars).padding(.bottom, BrandSpacing.xs)
                    }
                    .accessibilityElement(children: .combine)
                }
                #endif
                Text(DailyDebateCopy.pickSidePrompt)
                    .font(BrandFont.roundedTitle3)
                    .foregroundStyle(BrandColor.text)
                    .accessibilityAddTraits(.isHeader)
                Text(DailyDebateCopy.pickSideDetail)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: BrandSpacing.md) {
                    ForEach(DailyDebateSide.allCases, id: \.self) { side in
                        DuoButton(DailyDebateCopy.sideButton(side), style: side == .for ? .primary : .secondary,
                                  isEnabled: !model.isStarting) {
                            Task { await model.choose(side) }
                        }
                        #if os(macOS)
                        .overlay { macKeyedSideRing(side) }
                        #endif
                        .accessibilityHint(DailyDebateCopy.sideHint(side))
                        .accessibilityIdentifier("dailyDebate.side.\(side.rawValue)")
                    }
                }
                .frame(maxWidth: 420)
                #if os(macOS)
                .overlay { macSidesGroupRing }
                .onChange(of: sidesFocused) { _, focused in
                    // The keyboard went elsewhere: Return no longer takes
                    // the keyed side, so it stops wearing the ring.
                    if !focused { keyedSide = nil }
                }
                .macSideKeys(focused: $sidesFocused, isEnabled: !model.isStarting,
                             onMove: { keyedSide = DailyDebateMacKeys.movedSide(keyedSide, by: $0) },
                             onChoose: {
                                 guard let side = keyedSide else { return false }
                                 Task { await model.choose(side) }
                                 return true
                             })
                #endif
                .frame(maxWidth: .infinity)
                #if os(macOS)
                Text(DailyDebateCopy.macSideKeys)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                #endif
                if model.isStarting {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(BrandSpacing.xl)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func motionHeader(showsSides: Bool) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            if let puzzle = model.puzzle, puzzle.rematch {
                Text(DailyDebateCopy.rematchLabel(of: puzzle.rematchOf))
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.accentText)
            }
            Text(model.puzzle?.title ?? "")
                .font(BrandFont.roundedTitle)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if showsSides, let side = model.studentSide {
                Text(DailyDebateCopy.sidesLine(student: side))
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
            } else if let teaser = model.puzzle?.teaser {
                Text(teaser)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - The debate

    private var debate: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: BrandSpacing.md) {
                    motionHeader(showsSides: true)
                    DebateTileRow(model.tiles.kinds, size: 26, spacing: 6)
                        .padding(.bottom, BrandSpacing.xs)

                    if let opener = model.opener {
                        OpponentLine(text: opener, isHis: latestLine == 0, puts: answeredLine != 0) {
                            report(DailyDebateReportable(opener), reason: $0)
                        }
                    }
                    ForEach(model.attempt?.rounds ?? []) { round in
                        StudentLine(text: round.argument)
                        RoundVerdict(round: round, animate: round.round == model.revealedRound && !reduceMotion) {
                            report(DailyDebateReportable(round.reason, answering: round.argument), reason: $0)
                        }
                        OpponentLine(text: round.rebuttal, isHis: latestLine == round.round,
                                     puts: answeredLine != round.round) {
                            report(DailyDebateReportable(round.rebuttal, answering: round.argument), reason: $0)
                        }
                    }
                    if let pending = model.pendingArgument {
                        StudentLine(text: pending)
                        waiting.id("waiting")
                    }
                    if let notice = model.notice {
                        NoticeCard(text: notice, onDismiss: model.inputLocked ? nil : { model.dismissNotice() })
                    }
                    if let error = model.sendError, !model.isSending {
                        errorCard(error)
                    }
                    if model.attempt?.status == .complete {
                        DuoButton(DailyDebateCopy.seeScore, style: .reward) { model.showResult() }
                            .macDefaultAction()
                            .frame(maxWidth: 420)
                            .frame(maxWidth: .infinity)
                            .padding(.top, BrandSpacing.sm)
                            .accessibilityIdentifier("dailyDebate.seeScore")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(BrandSpacing.lg)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.isOpen, !model.inputLocked {
                    composer
                }
            }
            .onChange(of: model.attempt?.rounds.count) { _, _ in scrollToEnd(proxy) }
            // A send that fails, or is refused, brings the same line back: he
            // has put that point already.
            .onChange(of: model.pendingArgument != nil) { _, sends in if sends { answeredLine = lastRound } }
            .onChange(of: model.crisisMessage != nil) { _, shows in if shows { quietLine = lastRound } }
            // VoiceOver: focus stays on Send, so say what changed further up.
            .onChange(of: model.revealedRound) { _, round in
                guard let round, let row = model.attempt?.rounds.first(where: { $0.round == round }) else { return }
                announce(DailyDebateCopy.roundScoredAnnouncement(
                    round: round, tile: DebateTilePalette.spokenName(row.tile.kind), reason: row.reason,
                    finished: model.attempt?.status == .complete))
            }
            .onChange(of: model.isSlow) { _, slow in if slow { announce(DailyDebateCopy.slow) } }
            .onChange(of: model.sendError) { _, error in if let error { announce(error) } }
            .onChange(of: model.notice) { _, notice in if let notice { announce(notice) } }
            .onChange(of: model.isSending) { _, sending in
                scrollToEnd(proxy)
                #if os(macOS)
                // The field was off while Merc scored the round: the
                // keyboard goes back to it for the next one.
                if !sending { composerFocused = true }
                #endif
            }
            .onAppear {
                scrollToEnd(proxy, animated: false)
                #if os(macOS)
                composerFocused = true
                #endif
            }
        }
    }

    private func announce(_ line: String) {
        AccessibilityNotification.Announcement(line).post()
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
        } else {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    /// The line Mars stands beside: the newest one, 0 for the opener. Nil
    /// while he waits for the next (he is in that row then) and once it is
    /// over. The rounds say so, never the score.
    private var latestLine: Int? {
        guard model.pendingArgument == nil, model.attempt?.status != .complete, !isQuiet else { return nil }
        return lastRound
    }

    private var lastRound: Int { model.attempt?.rounds.last?.round ?? 0 }

    /// Help lines came up at this point of the debate: he keeps still until
    /// it has gone on.
    private var isQuiet: Bool { quietLine == lastRound }

    private var waiting: some View {
        HStack(alignment: .center, spacing: BrandSpacing.md) {
            #if os(iOS)
            CastView(.mars, .working, visible: MercSpec.size(.thinking).target, isResting: isQuiet)
            #else
            MercMascot(.thinking, size: 64, mood: .thinking, activity: .aiThinking)
            #endif
            Text(model.isSlow ? DailyDebateCopy.slow : DailyDebateCopy.thinking)
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(message)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
            BrandButton(DailyDebateCopy.retry, style: .secondary, isEnabled: model.canSend) {
                Task { await model.retrySend() }
            }
            .fixedSize()
            .accessibilityIdentifier("dailyDebate.retrySend")
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous).fill(BrandColor.surface))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            if let round = model.nextRound {
                Text(DailyDebateCopy.roundLabel(round))
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.accentText)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
                TextField(DailyDebateCopy.composerPlaceholder, text: $model.draft, axis: .vertical)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...3 : 1...5)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .padding(.horizontal, BrandSpacing.md)
                    .padding(.vertical, BrandSpacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                            .fill(BrandColor.surfaceElevated)
                            .overlay(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                                .strokeBorder(BrandColor.border, lineWidth: 1))
                    )
                    .focused($composerFocused)
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    // Return sends, as in the chat and a lesson (Option-Return
                    // is the field's own line break).
                    .onSubmit { Task { await model.send() } }
                    #endif
                    .disabled(model.isSending)
                    .accessibilityLabel(model.nextRound.map(DailyDebateCopy.roundLabel) ?? DailyDebateCopy.name)
                    .accessibilityHint(DailyDebateCopy.composerHint)
                    .accessibilityIdentifier("dailyDebate.composer")
                Button {
                    #if os(iOS)
                    composerFocused = false
                    #endif
                    Task { await model.send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(model.canSend ? BrandColor.accent : BrandColor.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(!model.canSend)
                .accessibilityLabel(DailyDebateCopy.send)
                .accessibilityHint(DailyDebateCopy.sendHint)
                .accessibilityIdentifier("dailyDebate.send")
            }
            HStack {
                #if os(macOS)
                Text("\(DailyDebateCopy.composerHint) \(DailyDebateCopy.macComposerKeys)")
                #else
                Text(DailyDebateCopy.composerHint)
                #endif
                Spacer(minLength: BrandSpacing.sm)
                // Counted as the server counts (code points), so an emoji
                // with a skin tone shows as the 2 it costs.
                Text(DailyDebateCopy.counter(model.draftLength, of: model.maxChars))
                    .monospacedDigit()
                    .accessibilityLabel(DailyDebateCopy.counterSpoken(model.draftLength, of: model.maxChars))
            }
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .padding(.horizontal, BrandSpacing.lg)
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(BrandColor.background.opacity(0.97).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(BrandColor.border).frame(height: 1) }
    }

    // MARK: - Blocked / failed

    private func stateMessage(_ message: String, mercState: MercState, retry: (() -> Void)?) -> some View {
        ScrollView {
            VStack(spacing: BrandSpacing.lg) {
                MercMascot(mercState, size: 120)
                Text(message)
                    .font(BrandFont.roundedBodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dailyDebate.stateMessage")
                VStack(spacing: BrandSpacing.sm) {
                    if let retry {
                        BrandButton(DailyDebateCopy.tryAgain, style: .primary, action: retry)
                            .macDefaultAction()
                            .accessibilityIdentifier("dailyDebate.retryLoad")
                    }
                    BrandButton(DailyDebateCopy.close, style: .ghost, action: onClose)
                }
                .frame(maxWidth: 320)
            }
            .padding(BrandSpacing.xl)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Transcript pieces

/// The other side's line. Mars stands beside the newest one and puts his
/// point, once; beside the others is his still face. On the Mac it is Merc's,
/// as everywhere there.
private struct OpponentLine: View {
    let text: String
    let isHis: Bool
    /// He hasn't put this point yet.
    let puts: Bool
    let onReport: (ReportReason) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let badge: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            #if os(iOS)
            CastLabel(.mars)
                .padding(.leading, Self.badge + BrandSpacing.sm)
            #endif
            HStack(alignment: .top, spacing: BrandSpacing.sm) {
                face
                Text(text)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.assistantBubbleText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(BrandSpacing.md)
                    .background(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .fill(BrandColor.assistantBubble))
                    .reportMenu(onReport)
                Spacer(minLength: BrandSpacing.xl)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(DailyDebateCopy.opponent): \(text)")
        .reportActions(onReport)
    }

    #if os(iOS)
    private var face: some View {
        CastBadge(.mars, size: Self.badge)
            .opacity(isHis ? 0 : 1)
            .overlay(alignment: .bottom) {
                // Taller than the badge he stands in for: up into the room
                // beside the label, so the words keep their width.
                if isHis {
                    CastView(.mars, puts ? .act : .ready)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHis)
    }
    #else
    private var face: some View {
        MercMascot(.idle, size: Self.badge, presentation: .bust, emphasis: .badge, idleLife: false)
            .accessibilityHidden(true)
    }
    #endif
}

/// The student's argument.
private struct StudentLine: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: BrandSpacing.xxl)
            Text(text)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.userBubbleText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(BrandSpacing.md)
                .background(RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                    .fill(LinearGradient(colors: [BrandColor.userBubbleTop, BrandColor.userBubbleBottom],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(DailyDebateCopy.youSpeaker): \(text)")
    }
}

/// A round's tile and its one-sentence reason (and the privacy notice). The
/// tile that just landed flips in, unless Reduce Motion is on.
private struct RoundVerdict: View {
    let round: DailyDebateRound
    let animate: Bool
    let onReport: (ReportReason) -> Void
    @State private var flipped = false

    var body: some View {
        HStack(alignment: .top, spacing: BrandSpacing.md) {
            DebateTileView(round.tile.kind, size: 34)
                .rotation3DEffect(.degrees(animate && !flipped ? 90 : 0), axis: (x: 1, y: 0, z: 0))
                .onAppear {
                    guard animate else { return }
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.7).delay(0.1)) { flipped = true }
                }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(DailyDebateCopy.roundLabel(round.round))
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
                Text(round.reason)
                    .font(BrandFont.bodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = round.noticeMessage {
                    Text(notice)
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, BrandSpacing.xxs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(BrandSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                .fill(BrandColor.surface)
                .overlay(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous)
                    .strokeBorder(BrandColor.border, lineWidth: 1))
        )
        .reportMenu(onReport)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(DailyDebateCopy.roundLabel(round.round)): \(DebateTilePalette.spokenName(round.tile.kind)). "
                + round.reason + (round.noticeMessage.map { " \($0)" } ?? ""))
        .reportActions(onReport)
    }
}

/// Fixed copy from the server (under 13, the round limit).
private struct NoticeCard: View {
    let text: String
    let onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: BrandSpacing.sm) {
            Image(systemName: "info.circle")
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
            Text(text)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .foregroundStyle(BrandColor.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DailyDebateCopy.dismiss)
            }
        }
        .padding(.leading, BrandSpacing.md)
        .padding(.vertical, BrandSpacing.xs)
        .background(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous).fill(BrandColor.surface))
        .accessibilityIdentifier("dailyDebate.notice")
    }
}
