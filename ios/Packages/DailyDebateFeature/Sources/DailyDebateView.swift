import SwiftUI
import DesignSystem
import NetworkingKit

/// The Daily Debate screen, the website's face-off: the topic and the two
/// sides, five rounds with a tile and a one-line reason after each, then the
/// result. Presented over Home or the Curriculum tab; `onClose` takes it
/// away. Leaving mid-debate is safe: the server keeps the attempt and the
/// device keeps the draft.
public struct DailyDebateView: View {
    @State private var model: DailyDebateGameModel
    private let center: DailyDebateCenter
    private let onClose: () -> Void

    @State private var showStats = false
    /// How the last report went. Kept after the alert goes, so its text holds
    /// still while it animates out.
    @State private var reportOutcome: DailyDebateReportOutcome?
    @State private var showReportOutcome = false
    /// The side picked and not started yet. It outlives a start that failed.
    @State private var picked: DailyDebateSide?
    /// "Start the debate" was pressed on this screen.
    @State private var hasStarted = false
    /// The earlier debate whose band stays up while today's starts.
    @State private var earlier: DailyDebateOpenAttempt?
    /// "See your result" was pressed: the score counts up, once.
    @State private var revealsResult = false
    /// The room, without and with the keyboard.
    @State private var page = FaceOffPage()
    @State private var openHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.brandLook) private var look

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
            stageView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    ZStack {
                        paper.ignoresSafeArea()
                        Color.clear
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { openHeight = $0 }
                        Color.clear
                            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                                let room = FaceOffPage(width: $0.width, height: $0.height)
                                page = look == .white ? WhiteFaceOff.page(room) : room
                            }
                            .ignoresSafeArea(.keyboard)
                    }
                }
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(paper, for: .navigationBar)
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
                    if look == .white {
                        ToolbarItem(placement: .principal) { whiteTitle }
                    }
                    #endif
                    if center.stats != nil {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                showStats = true
                            } label: {
                                Label(DailyDebateCopy.statsButton, systemImage: "chart.bar")
                            }
                            .accessibilityIdentifier("dailyDebate.stats")
                        }
                    }
                }
        }
        .tint(BrandAppearance.tint)
        .task(id: ObjectIdentifier(model)) { await model.load() }
        .reportOutcomeAlert(reportOutcome, isPresented: $showReportOutcome)
        .sheet(isPresented: $showStats) {
            DailyDebateStatsView(stats: center.stats ?? .empty, onClose: { showStats = false })
                .faceOffLook()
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
            .faceOffLook()
            #if os(macOS)
            .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 600)
            #endif
        }
        .brandScreen(.mars)
        .faceOffLook()
    }

    private var title: String { model.number.map(DailyDebateCopy.numbered) ?? DailyDebateCopy.name }

    private var paper: Color { look == .white ? BrandColor.background : FaceOff.night }

    #if os(iOS)
    /// The bar's title in Mars's red. A bar has a fixed height, so it stops
    /// growing where the system's own title does.
    private var whiteTitle: some View {
        Text(title)
            .font(.callout.weight(.semibold))
            .foregroundStyle(BrandColor.accentText)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityAddTraits(.isHeader)
    }
    #endif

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
    #endif

    // MARK: - Stages

    @ViewBuilder
    private var stageView: some View {
        if isPicking {
            DebatePick(model: model, page: page, earlier: openEarlier, trouble: startError,
                       isSideLocked: startError != nil && model.mayHaveStarted, picked: $picked,
                       onStart: start, onFinish: finishEarlier)
        } else {
            switch model.stage {
            case .loading, .pickSide:
                LoadingDebate()
            case .finishFirst(let earlier, _):
                noteView(.tomorrow(finish: earlier.puzzleNumber))
            case .debating:
                DebatePlay(model: model, page: page, isKeyboardUp: page.height - openHeight > 120,
                           hasJustStarted: hasStarted, onSeeResult: seeResult, onReport: report)
            case .result:
                DailyDebateResultView(model: model, center: center, page: page, reveals: $revealsResult,
                                      onPlayToday: playToday, onReport: report)
            case .blocked(let message) where model.isUnderThirteen:
                underThirteen(message)
            case .blocked(let message):
                noteView(.blocked(message: message, failure: model.failure, today: center.today))
            case .failed(let message):
                noteView(.failed(message: message, failure: model.failure, today: center.today))
            }
        }
    }

    /// One screen for both: an earlier debate left open is a band on it.
    private var isPicking: Bool {
        switch model.stage {
        case .pickSide: true
        case .finishFirst(_, let todayNumber): todayNumber != nil
        default: startError != nil
        }
    }

    /// Start was pressed and didn't go through: the side stays picked, with
    /// the reason under Start. A deploy has its own note, which tries again.
    private var startError: String? {
        guard case .failed(let message) = model.stage, hasStarted, picked != nil, model.puzzle != nil else { return nil }
        if case .restarting = model.failure { return nil }
        return DailyDebateCopy.startError(model.failure, fallback: message)
    }

    private var openEarlier: DailyDebateOpenAttempt? {
        if case .finishFirst(let earlier, _) = model.stage { return earlier }
        return earlier
    }

    private func start() {
        guard let picked, !model.isStarting else { return }
        if case .finishFirst(let open, _) = model.stage { earlier = open }
        hasStarted = true
        Task {
            model.playTodayInstead()
            await model.choose(picked)
            if !isPicking { earlier = nil }
        }
    }

    private func finishEarlier() {
        (hasStarted, earlier) = (false, nil)
        Task {
            if case .finishFirst = model.stage { await model.finishEarlier() } else { await model.finishOpenAttempt() }
        }
    }

    private func seeResult() {
        // On white nothing arrives under VoiceOver: it would read a score that
        // is still counting.
        revealsResult = !reduceMotion && !(look == .white && voiceOver)
        model.showResult()
    }

    /// Today's debate, from the result of an earlier one.
    private func playToday() {
        (picked, hasStarted, revealsResult) = (nil, false, false)
        model = center.makeGame(.todayOverEarlier)
    }

    private func report(_ line: DailyDebateReportable, reason: ReportReason) {
        Task {
            reportOutcome = await model.report(line, reason: reason)
            showReportOutcome = true
        }
    }

    // MARK: - Notes

    private func noteView(_ note: DebateNote) -> some View {
        DebateNoteView(note: note, center: center, page: page, onRetry: {
            hasStarted = false
            // A new day's topic: the side picked was the last one's.
            if case .notLive = model.failure { picked = nil }
            Task { await model.retryLoad() }
        }, onFinish: finishEarlier, onClose: onClose)
    }

    /// The server's words and a way out: no character, and not on Mars's
    /// colours.
    private func underThirteen(_ message: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.xl) {
                Text(message)
                    .debateText()
                    .foregroundStyle(look == .white ? BrandColor.text : FaceOff.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dailyDebate.stateMessage")
                Button(DailyDebateCopy.close, action: onClose)
                    .buttonStyle(FaceOffButtonStyle(.outline, fills: page.width < 600))
                    .faceOffFocusRing(Capsule())
                    .brandButtonShape(.classic)
            }
            .padding(.horizontal, page.margin)
            .padding(.vertical, BrandSpacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Nothing for a moment, then three dots and a line; a second line when it
/// takes long.
private struct LoadingDebate: View {
    @State private var isShown = false
    @State private var isSlow = false
    @FaceOffSettings private var settings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BrandSpacing.xxl) {
                IntroLine(text: DailyDebateCopy.intro)
                HStack(spacing: BrandSpacing.md) {
                    ThinkingDots(color: settings.isWhite ? BrandColor.accentText : FaceOff.hex(0xA5B4FC),
                                 fades: !settings.isWhite)
                    Text(isSlow ? DailyDebateCopy.loadingSlow : DailyDebateCopy.loading)
                        .debateText()
                        .foregroundStyle(settings.colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, settings.isWhite ? WhiteFaceOff.margin : BrandSpacing.lg)
                .accessibilityElement(children: .combine)
            }
        }
        .opacity(isShown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .seconds(0.3))
            isShown = true
            try? await Task.sleep(for: .seconds(7.7))
            guard !Task.isCancelled else { return }
            isSlow = true
            AccessibilityNotification.Announcement(DailyDebateCopy.loadingSlow).post()
        }
    }
}
