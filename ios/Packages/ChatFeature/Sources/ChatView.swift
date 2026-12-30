import SwiftUI
import DesignSystem
import NetworkingKit
import PersistenceKit
import LessonInteractives

/// The root chat screen. Owns the view model and composes the message
/// list, input bar, and empty state.
public struct ChatView: View {
    @State private var model: ChatViewModel
    /// A single presented sheet. Settings and the quiz both route through ONE
    /// `.sheet(item:)` — stacking multiple `.sheet` modifiers on the same view
    /// is a SwiftUI footgun where only one presents (the others silently
    /// no-op).
    @State private var activeSheet: ActiveSheet?

    /// Outcome of the most recent report, driving the one feedback alert.
    @State private var reportFeedback: ReportFeedback?

    #if os(iOS)
    /// This thread's Merc. What the chat is really doing moves him
    /// (`MercChatSnapshot`); no view does it itself.
    @State private var merc = MercMotion()
    @State private var isTyping = false
    /// Who comes and who goes when the mode changes, on white.
    @State private var handoff: HandoffController
    /// The host draws a full scene, over its tab bar too.
    private let hostCoversHandoff: Bool
    /// The title, for VoiceOver, once it has said who is here now.
    @AccessibilityFocusState private var isOnTitle: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    /// A mode's explainer is up, over the chat (`ModeSelectorView`).
    @State private var isExplaining = false
    @State private var isCameraUp = false
    @State private var isEmptyChatScrolled = false
    /// The host has something over this view (History, Progress).
    private let isCovered: Bool

    /// First-launch hint at the foot of the empty chat's prompts. Visible
    /// only when the chat is empty AND the user hasn't dismissed it once. The X
    /// button on the hint is the only explicit dismissal path;
    /// sending a first message implicitly hides it because
    /// `model.messages.isEmpty` flips to false.
    @AppStorage(ChatInputHint.storageKey) private var hasSeenChatInputHint: Bool = false
    @AppStorage(FirstAnswerLimits.storageKey) private var firstAnswerLimits = ""
    /// `R2Flag.identityCopy`, read once.
    private let leadsWithIdentity = R2Flags.launch.isOn(.identityCopy)

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look

    private enum ActiveSheet: Identifiable {
        case settings
        case quiz
        /// Spec R2 Pass 2: "Practice this" / "Try one on your own".
        case practice(PracticeLaunch)
        var id: String {
            switch self {
            case .settings: return "settings"
            case .quiz: return "quiz"
            case .practice(let launch): return "practice-\(launch.id.uuidString)"
            }
        }
    }

    private let apiClient: APIClient
    private let sessionIdentity: SessionIdentity
    /// Awards tool-driven achievements (Quiz Master). Lives in
    /// PersistenceKit (a ChatFeature dependency). Optional for previews/tests.
    private let achievementStore: AchievementStore?

    /// Closure the host app provides to surface the Settings screen.
    /// Kept as a closure so `ChatFeature` doesn't depend on
    /// `SettingsFeature` — composition lives in `AppFeature`.
    private let settingsPresenter: (@MainActor () -> AnyView)?

    /// The header's controls, each shown only when its host provides it (the
    /// lesson player's Ask Merc sheet and previews give none).
    private let onShowHistory: (@MainActor () -> Void)?
    private let onNewChat: (@MainActor () -> Void)?
    /// More > Progress, for a tab bar without a Progress tab.
    private let onShowProgress: (@MainActor () -> Void)?
    /// More > Home, where there still is a Home (answer first off).
    private let onGoHome: (@MainActor () -> Void)?
    /// The empty Ask chat's greeting and next step, read while it shows.
    private let askNextStep: (@MainActor () -> AskNextStep?)?

    /// Each change closes whichever sheet this view is presenting, so a host
    /// about to present something of its own (a tapped reminder's lesson)
    /// isn't blocked by a sheet it can't otherwise reach.
    private let dismissSheetsToken: Int

    /// Where practice results go (Spec R2 Pass 3's study bank). Nil: each
    /// practice screen keeps its results to itself (transient).
    private let practiceResults: (@MainActor () -> any PracticeResultRecording)?

    #if os(macOS)
    /// The Mac shell's New Chat (toolbar, ⌘N), set by `macChrome`.
    private var macOnNewChat: (() -> Void)?
    /// A mode the menu bar asked for (Chat ▸ Guide me first/Debate/Discussion,
    /// ⌥⌘1–⌥⌘3), handled like a click on the toolbar picker and then cleared.
    private var macModeRequest: Binding<ChatMode?>?
    /// The mode explainer the toolbar picker shows the first time a mode is
    /// chosen (the iPhone's title menu shows it from `ModeSelectorView`).
    @State private var pendingModeDescription: ModeDescription?
    /// Opens the composer's image panel (⇧⌘A).
    @State private var attachTrigger = 0
    /// Focuses the composer (Chat ▸ Write a Reply, ⌘L).
    @State private var composerFocusTrigger = 0
    /// The detail column's width: a narrow one folds the mode switch into a
    /// menu (`macCompactToolbar`).
    @State private var macDetailWidth: CGFloat = 0
    #endif

    public init(
        apiClient: APIClient,
        sessionIdentity: SessionIdentity,
        chatStore: ChatStore? = nil,
        achievementStore: AchievementStore? = nil,
        settingsPresenter: (@MainActor () -> AnyView)? = nil,
        onShowHistory: (@MainActor () -> Void)? = nil,
        onNewChat: (@MainActor () -> Void)? = nil,
        onShowProgress: (@MainActor () -> Void)? = nil,
        onGoHome: (@MainActor () -> Void)? = nil
    ) {
        _model = State(
            initialValue: ChatViewModel(
                apiClient: apiClient,
                sessionIdentity: sessionIdentity,
                store: chatStore,
                achievementStore: achievementStore
            )
        )
        self.apiClient = apiClient
        self.sessionIdentity = sessionIdentity
        self.achievementStore = achievementStore
        self.settingsPresenter = settingsPresenter
        self.onShowHistory = onShowHistory
        self.onNewChat = onNewChat
        self.onShowProgress = onShowProgress
        self.onGoHome = onGoHome
        self.askNextStep = nil
        self.dismissSheetsToken = 0
        self.isCovered = false
        self.practiceResults = nil
        #if os(iOS)
        _handoff = State(initialValue: HandoffController())
        hostCoversHandoff = false
        #endif
    }

    /// Alternate initializer used by `AppShellView`: share an existing
    /// ViewModel across tabs so the conversation survives tab switches
    /// and curriculum starters can push messages into the live chat.
    public init(
        model: ChatViewModel,
        apiClient: APIClient,
        sessionIdentity: SessionIdentity,
        achievementStore: AchievementStore? = nil,
        settingsPresenter: (@MainActor () -> AnyView)? = nil,
        onShowHistory: (@MainActor () -> Void)? = nil,
        onNewChat: (@MainActor () -> Void)? = nil,
        onShowProgress: (@MainActor () -> Void)? = nil,
        onGoHome: (@MainActor () -> Void)? = nil,
        askNextStep: (@MainActor () -> AskNextStep?)? = nil,
        dismissSheetsToken: Int = 0,
        practiceResults: (@MainActor () -> any PracticeResultRecording)? = nil,
        isCovered: Bool = false,
        handoff: HandoffController? = nil
    ) {
        _model = State(initialValue: model)
        self.isCovered = isCovered
        #if os(iOS)
        _handoff = State(initialValue: handoff ?? HandoffController())
        hostCoversHandoff = handoff != nil
        #endif
        self.apiClient = apiClient
        self.sessionIdentity = sessionIdentity
        self.achievementStore = achievementStore
        self.settingsPresenter = settingsPresenter
        self.onShowHistory = onShowHistory
        self.onNewChat = onNewChat
        self.onShowProgress = onShowProgress
        self.onGoHome = onGoHome
        self.askNextStep = askNextStep
        self.dismissSheetsToken = dismissSheetsToken
        self.practiceResults = practiceResults
    }

    public var body: some View {
        #if os(iOS)
        if hostCoversHandoff { screen } else { screen.handoffCover(handoff) }
        #else
        screen
        #endif
    }

    private var screen: some View {
        ZStack(alignment: .top) {
            #if os(macOS)
            // Night Studio: the ink canvas with the indigo pool (§2.4).
            NightCanvas(pools: .indigo, stars: false)
            #else
            BrandColor.background.ignoresSafeArea()
            #endif

            VStack(spacing: 0) {
                #if os(macOS)
                // The Mac window's toolbar holds the mode picker, New Chat
                // and Explain More; Settings is ⌘, and Today is a sidebar row.
                #else
                header.modifier(SlidesIn(from: .top, handoff: handoff))
                // On white, only where something passes under the header: a
                // thread, or an empty chat that has been scrolled. It keeps
                // its place, so nothing jumps.
                Divider().overlay(BrandColor.border)
                    .opacity(look == .white && shown.messages.isEmpty && !isEmptyChatScrolled ? 0 : 1)
                #endif

                exchange

                #if os(iOS)
                if !model.isClosedForAge { composer.modifier(SlidesIn(from: .bottom, handoff: handoff)) }
                #else
                if !model.isClosedForAge { composer }
                #endif
            }
        }
        // Animate the hint's appearance + dismissal so the transition
        // doesn't snap when `hasSeenChatInputHint` flips. Scoped to
        // just that state so other view churn isn't animated.
        .animation(.easeInOut(duration: 0.25), value: hasSeenChatInputHint)
        #if os(iOS)
        .onChange(of: mercSnapshot) { old, new in tellMerc(from: old, to: new) }
        .onChange(of: performer, initial: true) { old, new in
            if old == new, new == .sol { return seatMerc() }
            merc.perform(new, acts: actsOnArrival(new), isNew: old == new)
        }
        .onChange(of: isMercCovered) { _, covered in
            merc.setCovered(covered)
            if covered { handoff.interrupt() }
        }
        .modifier(FollowsHandoff(handoff: handoff, isQuiet: model.isQuiet,
                                 surroundings: .init(isWhite: look == .white, voiceOver: voiceOver, reduceMotion: reduceMotion,
                                                     hasHugeText: dynamicTypeSize.isAccessibilitySize)))
        .onChange(of: handoff.arrivals) { isOnTitle = true }
        #if DEBUG
        .task { await ChatTurnTiming.run(model) }
        #endif
        #endif
        .onChange(of: dismissSheetsToken) { _, _ in
            activeSheet = nil
            #if os(iOS)
            handoff.interrupt()
            #endif
        }
        #if os(macOS)
        .toolbar { macToolbar }
        .nightHidesToolbarTitle(macCompactToolbar)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { macDetailWidth = $0 }
        // On iOS these hang off the header, which the Mac doesn't show.
        .sheet(item: $activeSheet) { sheet in sheetContent(sheet) }
        #if DEBUG
        // `-NightOpenQuiz YES` (shots only): the Quiz me sheet, as its chip
        // opens it. Without a local server it shows its failure state.
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-NightOpenQuiz") else { return }
            try? await Task.sleep(for: .milliseconds(600))
            activeSheet = .quiz
        }
        #endif
        .reportFeedbackAlert(reportFeedback)
        .sheet(item: $pendingModeDescription) { description in
            ModeDescriptionSheet(description: description) {
                Task { await model.switchMode(to: description.mode) }
            }
        }
        .alert(
            "Couldn't switch modes",
            isPresented: Binding(
                get: { model.modeSwitchError != nil },
                set: { if !$0 { model.clearModeSwitchError() } }
            )
        ) {
            Button("OK", role: .cancel) { model.clearModeSwitchError() }
        } message: {
            Text(model.modeSwitchError ?? "")
        }
        .macImageDrop(isEnabled: !isSending) { model.attachImage(data: $0) }
        .focusedSceneValue(\.chatCommandTarget, commandTarget)
        .onAppear(perform: takeModeRequest)
        .onChange(of: macModeRequest?.wrappedValue) { _, _ in takeModeRequest() }
        #endif
        .brandScreen(heldPage?.theme ?? model.theme(look: look))
    }

    /// The empty chat or the thread, with Merc over it on the iPhone.
    private var exchange: some View {
        Group {
            if shown.messages.isEmpty {
                EmptyChatView(
                    suggestions: ModePromptProvider.prompts(for: shown.mode, answersFirst: emptyAnswersFirst),
                    answersFirst: emptyAnswersFirst,
                    merc: exchangeMerc,
                    lead: leadsWithIdentity
                        ? IdentityCopy.lead(mode: shown.mode, answersFirst: emptyAnswersFirst,
                                            hasCamera: composerHasCamera) : nil,
                    nextStep: shown.mode == .socratic && !model.isClosedForAge ? askNextStep?() : nil,
                    showsHint: ChatInputHint.isShown(chatIsEmpty: true,
                                                     hasSeen: hasSeenChatInputHint,
                                                     dynamicTypeSize: dynamicTypeSize),
                    onDismissHint: dismissChatInputHint,
                    onScrolled: { isEmptyChatScrolled = $0 },
                    onSuggestion: { suggestion in
                        // Mid-switch the chips still show the old mode's
                        // prompts, and send() would refuse the turn: keep
                        // whatever is typed rather than overwrite it.
                        guard model.modeSwitchInFlight == nil else { return }
                        model.draft = suggestion
                        model.send()
                    }
                )
                #if os(macOS)
                .nightMode(model.currentMode, merc: focalMercState)
                #endif
                // Re-key the view on the active mode so a mode
                // switch crossfades the prompt chips rather than
                // snap-replacing them. Cheap and obvious to the
                // eye; tells the user "the suggestions just
                // changed because of what you tapped."
                .id(shown.mode)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: shown.mode)
                .frame(maxHeight: .infinity)
            } else {
                messageList
                #if os(macOS)
                .nightChat(yourTurn: NightYourTurn.modes.contains(model.currentMode), merc: focalMercState)
                #endif
            }
        }
        #if os(iOS)
        // A drag down into the keyboard closes it, as on every other screen:
        // over the tab bar, it left no way out of Ask but to send.
        .scrollDismissesKeyboard(.interactively)
        // Where a sent message leaves from.
        .overlay(alignment: .bottom) { Color.clear.frame(height: 1).mercSpot(.composer).allowsHitTesting(false) }
        // A scene has them both.
        .mercLeavesThePage(handoff.hasFigures)
        .mercStage(merc)
        .mercStanding(merc) { handoff.standing = $0 }
        .overlay {
            if let run = handoff.overMessages {
                HandoffView(run, seats: handoff.seats).id(ObjectIdentifier(run))
            }
        }
        .mercSkipsOnTouch(merc)
        .mercGreetsReturn(merc) {
            !isMercCovered && !handoff.isPlaying && !isTyping && model.phase == .idle && !mercSnapshot.isQuiet
        }
        #endif
    }

    /// The thread (split out of `body` to keep it type-checkable).
    private var messageList: MessageListView {
        MessageListView(
            messages: shown.messages,
            phase: shown.phase,
            onRetry: { model.retry() },
            onExplainMore: { model.explainMore() },
            onReport: { message, reason in
                Task { @MainActor in
                    let outcome = await model.reportMessage(message, reason: reason)
                    reportFeedback = ReportFeedback(outcome)
                }
            },
            onQuizMe: { activeSheet = .quiz },
            merc: exchangeMerc,
            photoLimitNotice: model.photoLimitNotice,
            retrySecondsLeft: model.retrySecondsLeft,
            replyWait: model.replyWait,
            coachActions: coachActions,
            activeCoachMessageId: model.activeCoachMessageId,
            canRetryCard: { [model] in model.canRetryCardQuestion($0) },
            cardsRetrying: model.cardRetryInFlight,
            cardHelp: model.cardHelp,
            introLine: MessageListView.introLine(for: shown.mode, answersFirst: emptyAnswersFirst),
            studyInvitation: studyInvitation,
            commitPrompt: model.commitPrompt,
            onCommit: { [model] choice in model.commit(choice) },
            readsReplyId: model.revealedByCommit,
            yourTurn: YourTurnOffer(
                isOn: model.yourTurnOn,
                messageId: model.commitPrompt == nil ? model.yourTurnMessageId : nil,
                onStart: { [model] in
                    guard activeSheet == nil, let launch = model.startYourTurn() else { return }
                    activeSheet = .practice(launch)
                },
                onNotNow: { [model] in model.declineYourTurn() }),
            achievements: achievementStore
        )
    }

    /// Spec R2 Pass 3: the one-time "Save topics for practice?" (iOS; the
    /// Mac has no cards, so no exchange to save).
    private var studyInvitation: AnyView? {
        // One card at a time: "What Merc can't do" first, once, and not
        // under an answer the commit line still covers.
        if let answer = FirstAnswerLimits.host(stored: firstAnswerLimits, messages: model.displayedMessages,
                                               isIdle: model.displayedPhase == .idle && !model.isLessonConversation) {
            return AnyView(MercLimitsCard(host: model.host, onDone: { firstAnswerLimits = FirstAnswerLimits.done })
                .onAppear { firstAnswerLimits = answer.uuidString })
        }
        #if os(macOS)
        return nil
        #else
        guard model.showsStudyInvitation else { return nil }
        return AnyView(SaveTopicsInvitationCard(
            onSave: { [model] in model.acceptStudyInvitation() },
            onNotNow: { [model] in model.declineStudyInvitation() }))
        #endif
    }

    /// The empty chat is an answer-first one (Spec R2 first-run copy).
    private var emptyAnswersFirst: Bool { model.coachEnabled && shown.answersFirst }

    /// What the page shows: the chat, or for a moment the one being left.
    private var shown: HeldChatPage { heldPage ?? HeldChatPage(model) }

    private var heldPage: HeldChatPage? {
        #if os(iOS)
        return handoff.page
        #else
        return nil
        #endif
    }

    private var shownHost: CastMember { heldPage?.host ?? model.host }

    /// The message box shows a camera button (`ChatInputBar.showsCamera`).
    private var composerHasCamera: Bool {
        #if os(iOS)
        return model.coachEnabled && CameraAvailability.current != .unavailable
        #else
        return false
        #endif
    }

    /// Spec R2: what the "Merc asks" cards do. iOS only for now: the Mac
    /// doesn't declare `coach_v1`, so it never receives a card.
    private var coachActions: CoachCardActions? {
        #if os(macOS)
        return nil
        #else
        // Coaching off: saved cards are still drawn, read-only (final review
        // data-safety F1). Only the actions are gated on the flag.
        guard model.coachEnabled else { return .readOnlyActions }
        return CoachCardActions(
            answerChoice: { [model] id, choice in model.answerCard(messageId: id, choiceId: choice) },
            answerText: { [model] id, text in model.answerCard(messageId: id, text: text) },
            help: { [model] id, kind in model.requestCardHelp(messageId: id, kind: kind) },
            moveOn: { [model] id in model.dismissCard(messageId: id) },
            reactivate: { [model] id in model.reactivateCard(messageId: id) },
            resend: { [model] id in model.resendCardReply(messageId: id) },
            canResend: { [model] id in model.canResendCardReply(id) },
            retryQuestion: { [model] id in Task { await model.retryCardQuestion(messageId: id) } },
            // One practice screen at a time: a second tap while it is up
            // (or on its way up) does nothing.
            practiceThis: { [model] id in
                guard activeSheet == nil, let launch = model.practiceLaunch(for: id) else { return }
                activeSheet = .practice(launch)
            },
            saveForReview: model.studyTopics == nil ? nil : { [model] id in model.saveForReview(messageId: id) },
            isSavedForReview: { [model] id in model.isSavedForReview(id) },
            saveFailed: { [model] id in model.reviewSaveFailed.contains(id) },
            report: { [model] id, reason in
                Task { @MainActor in
                    reportFeedback = ReportFeedback(await model.reportCard(messageId: id, reason: reason))
                }
            }
        )
        #endif
    }

    private var composer: some View {
        VStack(spacing: 0) {
            AILabel(speaker: shownHost)
            #if os(iOS)
            if model.composerReplyCandidate != nil {
                CoachReplyLabel(isReply: model.composerReplyTarget != nil) {
                    model.sendDraftAsNewQuestion.toggle()
                }
            }
            #endif
            composerBar
        }
    }

    private var composerBar: some View {
        let bar = ChatInputBar(
            text: Binding(
                get: { model.draft },
                set: { model.draft = $0 }
            ),
            isSending: isSending,
            attachment: model.pendingImage,
            isPreparingAttachment: model.isPreparingAttachment,
            attachmentError: model.attachmentError,
            photoLimitNotice: model.photoLimitNotice,
            isSendPaused: model.modeSwitchInFlight != nil,
            characterLimit: model.draftCharacterLimit,
            onSend: { model.send() },
            onCancel: { model.cancel() },
            onAttachImage: { model.attachImage(data: $0) },
            onRemoveAttachment: { model.clearAttachment() },
            placeholder: ChatInputBar.askPlaceholder(shownHost),
            // At accessibility sizes the field fits a few characters: the
            // full prompt cut to "Ask Mer…" read as broken.
            compactPlaceholder: "Ask…",
            onFocusChange: composerFocusChanged,
            onCameraChange: { isCameraUp = $0 },
            // Spec R2 Ask composer: camera, library and text together.
            showsCamera: model.coachEnabled
        )
        #if os(macOS)
        return bar.withAttachTrigger(attachTrigger)
            .withFocusTrigger(composerFocusTrigger)
            .nightPlaceholder(NightModeCopy.chatPlaceholder(messages: model.messages, mode: model.currentMode, host: model.host))
            .macReadableColumn()
        #else
        return bar.whitePageColumn()
        #endif
    }

    #if os(macOS)
    /// The Mac shell's wiring: New Chat for the toolbar, and the mode the
    /// menu bar asks for. Without it the toolbar has no New Chat button.
    public func macChrome(onNewChat: @escaping () -> Void, modeRequest: Binding<ChatMode?>) -> ChatView {
        var view = self
        view.macOnNewChat = onNewChat
        view.macModeRequest = modeRequest
        return view
    }

    /// Below this detail width the mode switch folds into a pop-up menu and
    /// the window title steps aside (at the window's 700 pt minimum the
    /// segmented switch pushed New Chat into the toolbar's overflow).
    static let macCompactToolbarWidth: CGFloat = 900

    private var macCompactToolbar: Bool { macDetailWidth > 0 && macDetailWidth < Self.macCompactToolbarWidth }

    /// The window toolbar: the mode picker in the middle,
    /// then Explain More and New Chat.
    @ToolbarContentBuilder private var macToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Night Studio's mode switch. Same rule as the iPhone's title menu:
            // no switching mid-reply or mid-switch. In a narrow detail column
            // it is a pop-up menu, so New Chat and Explain More stay in the
            // toolbar instead of its overflow.
            Group {
                if macCompactToolbar {
                    NightModeMenu(
                        current: model.currentMode,
                        isEnabled: model.modeSwitchInFlight == nil && !isSending,
                        onSelect: { requestMode($0) }
                    )
                } else {
                    NightModeSwitcher(
                        current: model.currentMode,
                        isEnabled: model.modeSwitchInFlight == nil && !isSending,
                        onSelect: { requestMode($0) }
                    )
                    .fixedSize()
                }
            }
            .help("Guide me first asks you questions, Debate argues the other side, Discussion talks it through (⌥⌘1, ⌥⌘2, ⌥⌘3)")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.explainMore()
            } label: {
                Label("Explain More", systemImage: "text.append")
            }
            .buttonStyle(.automatic)
            .disabled(!MessageListView.offersExplainMore(phase: model.displayedPhase, messages: model.displayedMessages))
            .help(NightModeCopy.explainMoreHelp(model.host))
        }
        if let macOnNewChat {
            ToolbarItem(placement: .primaryAction) {
                Button(action: macOnNewChat) {
                    Label("New Chat", systemImage: "square.and.pencil")
                }
                .buttonStyle(.automatic)
                .help("Start a new chat (⌘N)")
            }
        }
    }

    /// What the menu bar's chat commands act on while this chat shows.
    private var commandTarget: ChatCommandTarget {
        let canRetry: Bool
        if case .failed(_, let isRetryable) = model.phase {
            canRetry = isRetryable && model.retryAvailableAt == nil
        } else {
            canRetry = false
        }
        return ChatCommandTarget(
            currentMode: model.currentMode,
            canRetry: canRetry,
            retry: { [model] in model.retry() },
            canExplainMore: MessageListView.offersExplainMore(phase: model.displayedPhase, messages: model.displayedMessages),
            explainMore: { [model] in model.explainMore() },
            canAttach: !isSending,
            attachImage: { attachTrigger += 1 },
            canWriteReply: true,
            writeReply: { composerFocusTrigger += 1 }
        )
    }

    /// A mode from the toolbar picker or the menu bar: the explainer the
    /// first time, as the iPhone's title menu does, then the switch.
    private func requestMode(_ mode: ChatMode) {
        guard mode != model.currentMode, model.modeSwitchInFlight == nil, !isSending else { return }
        if !ModeDescriptionStore.hasSeen(mode) {
            pendingModeDescription = ModeDescription.description(for: mode)
        } else {
            Task { await model.switchMode(to: mode) }
        }
    }

    private func takeModeRequest() {
        guard let request = macModeRequest, let mode = request.wrappedValue else { return }
        request.wrappedValue = nil
        requestMode(mode)
    }
    #endif

    private func dismissChatInputHint() {
        hasSeenChatInputHint = true
    }

    // MARK: - Merc focal state

    #if os(iOS)
    /// Nil in a chat closed for age: he keeps still there.
    private var exchangeMerc: MercMotion? { model.isClosedForAge ? nil : merc }

    private var mercSnapshot: MercChatSnapshot {
        MercChatSnapshot(messages: shown.messages, phase: shown.phase, isClosed: model.isClosedForAge,
                         isCommitting: model.commitPrompt != nil)
    }

    /// Who stands on the page (docs/merc-motion/CAST.md).
    private var performer: CastMember {
        ChatCast.performer(in: shown.messages, task: shown.mode.castTask, isQuiet: mercSnapshot.isQuiet)
    }

    /// After a scene they are simply there, as it left them.
    private func actsOnArrival(_ member: CastMember) -> Bool {
        !handoff.isPlaying && (member != .luna || lunaSaysHello)
    }

    /// Something has the page, or is over it: he keeps still, and says no hello.
    private var isMercCovered: Bool { isCovered || activeSheet != nil || isExplaining || isCameraUp }

    /// A new thread on the page, with whoever has it already in place.
    private func seatMerc() {
        merc = MercMotion(isAtOpenCard: performer == .sol)
        merc.setCovered(isMercCovered)
        merc.perform(performer, acts: actsOnArrival(performer) && lunaSaysHello, isNew: true)
    }

    /// Luna's own gesture is a hello: for a new Discussion, and never beside
    /// a thread that is opened again.
    private var lunaSaysHello: Bool { performer == .luna && shown.messages.isEmpty }

    private func tellMerc(from old: MercChatSnapshot, to new: MercChatSnapshot) {
        #if DEBUG
        ChatTurnTiming.note(from: old, to: new, sentAt: model.messages.last?.createdAt)
        #endif
        var old = old
        if new.isAnotherThread(than: old) {
            // Nothing of the last thread's (a pose, a card on its way) belongs here.
            seatMerc()
            old = MercChatSnapshot()
        }
        // Help came in place of the answer he stood in front of.
        if new.isQuiet, old.isCommitting { merc = MercMotion() }
        for event in new.events(since: old) { merc.send(event) }
    }

    private func composerFocusChanged(_ focused: Bool) {
        isTyping = focused
        if !mercSnapshot.isQuiet { merc.send(.composerFocused(focused)) }
    }
    #else
    /// The Mac's Merc lives in his lamp (`NightMercLamp`).
    private var exchangeMerc: MercMotion? { nil }
    private var composerFocusChanged: ((Bool) -> Void)? { nil }

    /// The single focal Merc state for the chat — resolved from the live signals
    /// via the centralized helper. Drives the intro Merc and the first reply's.
    private var focalMercState: MercMascotState {
        // Beside the help card he is only there.
        if model.messages.last?.needsSupport == true {
            return MercMascotState(mood: .neutral, activity: .idle, priority: .ambient, duration: nil)
        }
        return MercMascotState.resolve(MercSignals(
            screen: .chat,
            isUserTyping: !model.draft.isEmpty,
            isAIThinking: model.phase == .sending,
            isAISpeaking: model.phase == .streaming,
            hasError: { if case .failed = model.phase { true } else { false } }()
        ))
    }
    #endif

    private var isSending: Bool {
        switch model.phase {
        case .sending, .streaming: return true
        case .idle, .failed: return false
        }
    }

    /// This chat's mode, History, New chat, More; at night the mode is
    /// between them.
    ///
    /// Daily Debate (#155, ships off): its entry goes in the More menu, not
    /// in a fourth button.
    private var header: some View {
        headerRow
            .background(BrandColor.background)
            .sheet(item: $activeSheet) { sheet in sheetContent(sheet) }
            #if DEBUG
            // `-OpenSettings YES` (shots only): the Settings sheet, as the More
            // menu opens it (simctl can't tap).
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-OpenSettings"), settingsPresenter != nil else { return }
                try? await Task.sleep(for: .milliseconds(600))
                activeSheet = .settings
            }
            #endif
            .reportFeedbackAlert(reportFeedback)
        // Chat History's sheet belongs to the host (`AppShellView`): the
        // legacy tab bar's History item opens it too.
    }

    @ViewBuilder private var headerRow: some View {
        #if os(iOS)
        if look == .white { whiteHeader } else { classicHeader }
        #else
        classicHeader
        #endif
    }

    #if os(iOS)
    private var whiteHeader: some View {
        HStack(spacing: 0) {
            modeSelector
            Spacer(minLength: BrandSpacing.sm)
            HStack(spacing: menuGap) {
                historyButton
                newChatButton
                if hasMoreItems { moreMenu }
            }
        }
        .padding(.leading, BrandSpacing.md)
        .padding(.trailing, BrandSpacing.xs)
        .padding(.vertical, BrandSpacing.xs)
    }
    #endif

    /// The title's side columns match (one button and its empty twin, two
    /// buttons), so it stays centred.
    private var classicHeader: some View {
        HStack(spacing: 0) {
            Group { historyButton }
                .frame(width: 88 + 2 * menuGap, alignment: .leading)
            modeSelector
            HStack(spacing: menuGap) {
                newChatButton
                if hasMoreItems { moreMenu }
            }
            .frame(width: 88 + 2 * menuGap, alignment: .trailing)
        }
        .padding(.horizontal, BrandSpacing.xs)
        .padding(.vertical, BrandSpacing.xs)
    }

    private var modeSelector: some View {
        #if os(iOS)
        ModeSelectorView(model: model, newChatStartsModes: newChatStartsModes, isExplaining: $isExplaining,
                         dismissSheetsToken: dismissSheetsToken, handoff: look == .white ? handoff : nil)
            .accessibilityFocused($isOnTitle)
        #else
        ModeSelectorView(model: model, newChatStartsModes: newChatStartsModes, isExplaining: $isExplaining,
                         dismissSheetsToken: dismissSheetsToken)
        #endif
    }

    private var newChatMenu: NewChatMenu {
        var menu = NewChatMenu(model: model, isExplaining: $isExplaining, dismissSheetsToken: dismissSheetsToken)
        #if os(iOS)
        if look == .white { menu.handoff = handoff }
        #endif
        return menu
    }

    @ViewBuilder private var historyButton: some View {
        if let onShowHistory {
            HeaderButton("History", systemImage: "clock.arrow.circlepath", action: onShowHistory)
                .accessibilityHint("Your earlier chats")
        }
    }

    @ViewBuilder private var newChatButton: some View {
        if let onNewChat {
            if newChatStartsModes {
                newChatMenu
            } else {
                HeaderButton("New chat", systemImage: "square.and.pencil", action: onNewChat)
            }
        }
    }

    /// With answer first on; without it the older header, New chat a button.
    private var newChatStartsModes: Bool { leadsWithIdentity && model.coachEnabled }

    /// Between the header's menus. On iOS 18 a menu whose left edge touches
    /// another menu can't be found by its place on the screen, only by going
    /// through the page in order: UI tests couldn't tap New chat or More.
    private var menuGap: CGFloat { newChatStartsModes ? 1 : 0 }

    private var hasMoreItems: Bool { settingsPresenter != nil || onShowProgress != nil || onGoHome != nil }

    private var moreMenu: some View {
        Menu {
            if settingsPresenter != nil {
                Button("Settings", systemImage: "gearshape") { activeSheet = .settings }
            }
            if let onShowProgress {
                Button("Progress", systemImage: "chart.bar.xaxis", action: onShowProgress)
            }
            if let onGoHome {
                Button("Home", systemImage: "house") {
                    // Leaving the shell destroys this view model, so stop
                    // the reply rather than let it stream into the void. The
                    // thread then ends on the student's turn, and the model
                    // built on return offers Retry for it.
                    if isSending { model.cancel() }
                    onGoHome()
                }
            }
        } label: {
            HeaderIcon(systemImage: "ellipsis.circle")
        }
        .accessibilityLabel("More")
        .accessibilityShowsLargeContentViewer {
            Label("More", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("chat.more")
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .settings:
            if let settingsPresenter {
                settingsPresenter()
            }
        case .quiz:
            // The dormant quiz feature, revived (Presentation P3): a
            // comprehension quiz generated from THIS conversation via
            // POST /api/quiz. All the machinery below the entry point
            // (QuizView, QuizViewModel, APIClient+Tools, quizMaster
            // achievement) shipped long ago and stayed tested.
            QuizView(
                model: QuizViewModel(
                    tools: apiClient,
                    sessionIdProvider: { [sessionIdentity] in try sessionIdentity.current() },
                    achievementStore: achievementStore,
                    reporting: apiClient
                ),
                dismissAction: { activeSheet = nil }
            )
        case .practice(let launch):
            // No achievements, streak or XP here: practice results go only
            // to `practiceResults` (the study bank when it is on; this
            // screen alone otherwise).
            PracticeView(
                model: PracticeSessionModel(
                    launch: launch,
                    service: apiClient,
                    reporting: apiClient,
                    sessionIdProvider: { [sessionIdentity] in try sessionIdentity.current() },
                    results: model.studyTopics?.practiceResults(for: launch) ?? practiceResults?(),
                    telemetry: model.telemetry
                ),
                perches: model.yourTurnOn,
                dismissAction: { activeSheet = nil }
            )
        }
    }
}

/// An icon button in the chat's header: 44 pt, always with a spoken name.
private struct HeaderButton: View {
    let title: String
    let systemImage: String
    let action: @MainActor () -> Void

    init(_ title: String, systemImage: String, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) { HeaderIcon(systemImage: systemImage) }
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer {
                Label(title, systemImage: systemImage)
            }
    }
}

private struct HeaderIcon: View {
    let systemImage: String
    @Environment(\.brandLook) private var look

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(look == .white ? BrandColor.text : BrandColor.textSecondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// The message list's coordinate space: 0 is the top of the visible reading
/// area. A plain constant, so the geometry closures (which run off the main
/// actor) can read it.
let messageListSpace = "messageList"

private extension View {
    /// Takes no room and says nothing, but keeps its place in the list (what
    /// scrolling aims at).
    @ViewBuilder
    func collapsed(_ isCollapsed: Bool) -> some View {
        if isCollapsed {
            Color.clear.frame(height: 0).accessibilityHidden(true)
        } else {
            self
        }
    }
}

/// The lesson coach card's content, drawn as the first row of the lesson's
/// message list so it scrolls away with the lesson (AUD-08).
struct LessonCoach: Equatable {
    let line: String
    let reaction: CoachReaction?
    let activity: MercActivity
    /// Mina, in a lesson whose whole task is checking (`LessonCast`).
    var performer = CastMember.merc
    /// `MercCoachCard.opens`.
    var opens = false
}

/// The lessons that are one evidence task from start to end, by what their
/// objectives say. Named here, not worked out from anything on the page.
enum LessonCast {
    /// "Verify a viral claim", "Research and fact-finding with AI" and
    /// "Checking answers that matter".
    static let evidenceLessons: Set<String> = ["u6_l5", "u7_l2", "b5_l1"]

    static func performer(lessonId: String) -> CastMember {
        .performing(evidenceLessons.contains(lessonId) ? .evidence : .general)
    }
}

/// The thread's stack. Eager in lessons: a few very tall rows, whose heights
/// a lazy stack only estimates until they render — its offset and height
/// then jump as it corrects them, which breaks following and holding a
/// reply. Lazy in free chat, where threads are long and replies short.
/// (`MessageListView.threadIsLazy` decides which.)
private struct ThreadStack<Content: View>: View {
    let lazy: Bool
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        // Night Studio: turns breathe on the page (no bubbles to separate
        // them).
        if lazy {
            LazyVStack(alignment: .leading, spacing: 22) { content }
        } else {
            VStack(alignment: .leading, spacing: 22) { content }
        }
        #else
        if lazy {
            LazyVStack(alignment: .leading, spacing: BrandSpacing.sm) { content }
        } else {
            VStack(alignment: .leading, spacing: BrandSpacing.sm) { content }
        }
        #endif
    }
}

/// The "Jump to latest" pill fades in once its strip is in place (the strip
/// itself never animates: see `MessageListView.layoutChanged`).
private struct PillFadeIn: ViewModifier {
    let animated: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || !animated ? 1 : 0)
            .onAppear {
                guard animated else { return }
                withAnimation(.easeOut(duration: 0.2)) { shown = true }
            }
    }
}

/// Reports when the student starts and stops dragging or flinging the list
/// (iOS 18+), so the scroll policy needn't guess it from offset changes.
struct StudentScrollTracking: ViewModifier {
    /// Before iOS 18, a drag says so too (the Ask chat's policy has no guess).
    var watchesDrags = false
    let onChange: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollPhaseChange { old, new in
                let was = old == .interacting || old == .decelerating
                let isNow = new == .interacting || new == .decelerating
                if was != isNow { onChange(isNow) }
            }
        } else if watchesDrags {
            content.simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                onChange(true)
                onChange(false)
            })
        } else {
            content
        }
    }
}

/// Scroll bookkeeping for `MessageListView`. A class held in `@State`, so
/// every layout can update it without re-rendering the list; only what
/// changes the picture (the pill, the coach card) goes through `@State`.
@MainActor
final class MessageListScrollState {
    var policy: MessageScrollPolicy = {
        if #available(iOS 18.0, macOS 15.0, *) {
            return MessageScrollPolicy(knowsStudentScrolling: true)   // StudentScrollTracking reports it
        }
        return MessageScrollPolicy()
    }()
    /// The iPhone's Ask chat (`MessageListView.anchorsSends`).
    var ask = AskScrollPolicy()
    /// For Merc. Before iOS 18 nothing says when a fling ends, so there every
    /// scroll counts as the student's.
    let hand: MercScrollHand? = {
        if #available(iOS 18.0, macOS 15.0, *) { return MercScrollHand() }
        return nil
    }()
    /// Each row's height: a message that is sent again (Retry) doesn't move,
    /// so nothing would report it a second time.
    var rowHeights: [UUID: CGFloat] = [:]
    /// The thread without the room under it.
    var threadHeight: CGFloat = 0
    var cardParts: [UUID: [MercAsksCard.Part: CGRect]] = [:]
    /// The card the pill's "Merc asked a question" is about.
    var newsCard: UUID?
    var coach = CoachCardPresence()
    /// Jump to latest's follow-up scrolls (`MessageScrollPolicy.settleAtBottom`).
    var settleTask: Task<Void, Never>?
    /// The coach card's full height. Its position comes from the content
    /// offset instead: a lazy row that a jump scrolls away stops reporting
    /// its frame, so a remembered frame can claim it is still on screen.
    var coachHeight: CGFloat = 0
}

/// The scrollable thread. How it moves as messages arrive and stream is
/// decided by `MessageScrollPolicy` (AUD-09): a new turn goes to the bottom,
/// a streaming reply is followed only while the student is at the bottom and
/// is held at its first line once it fills the reading area, and a "Jump to
/// latest" pill shows whenever the end is out of view. The iPhone's Ask chat
/// goes by `AskScrollPolicy` instead.
struct MessageListView: View {
    let messages: [ChatMessage]
    let phase: ChatViewModel.Phase
    let onRetry: () -> Void
    let onExplainMore: () -> Void
    /// The reported message plus the reason the student picked.
    let onReport: (ChatMessage, ReportReason) -> Void
    /// Lesson styling for the bubbles (presence line + callout + soft shadow).
    var lessonStyle: Bool = false
    /// Tap handler for the lesson check-question callout ("tap the question,
    /// keyboard opens"). Nil keeps the callout non-interactive.
    var onCheckTap: (() -> Void)? = nil
    /// Presents the conversation quiz (free chat only). Nil hides the chip.
    var onQuizMe: (() -> Void)? = nil
    /// blocks_v1: auto-sends a quiz-option pick as a user turn (lessons only).
    /// Nil renders [Q] blocks inert.
    var onQuizPick: ((String) -> Void)? = nil
    /// The iPhone chat's Merc: over the latest reply, or on its card. Nil
    /// (lessons, the Mac): small still faces only.
    var merc: MercMotion? = nil
    /// Lessons only: Merc's coach card, as the list's first row. Hidden at
    /// accessibility text sizes, and while the student types if it's on
    /// screen (see `CoachCardPresence`).
    var coach: LessonCoach? = nil
    /// Lessons at accessibility sizes, where the header has no room for it:
    /// the lesson's title as the thread's first row, so the student still
    /// sees which lesson this is. It scrolls away with the lesson.
    var threadTitle: String? = nil
    /// Whether the composer under the list has focus (the keyboard is up).
    var composerFocused: Bool = false
    /// `ChatViewModel.photoLimitNotice`: the photo turn came back to the
    /// composer, so the phase's move to idle is announced as that, not as
    /// a reply.
    var photoLimitNotice: String? = nil
    /// `ChatViewModel.retrySecondsLeft`: Retry waits, counting down, until
    /// the server said it can work.
    var retrySecondsLeft: Int? = nil
    /// `ChatViewModel.replyWait`: the reply still waiting for its first
    /// word and how far its waiting line has moved on. Each row is given
    /// its own stage (`ReplyWait.stage(for:pending:)`), so only that row
    /// redraws when the line moves.
    var replyWait: PendingReplyWait? = nil
    /// Spec R2: what the "Merc asks" cards can do. Nil (lessons, the Mac,
    /// previews) draws no cards at all.
    var coachActions: CoachCardActions? = nil
    /// `ChatViewModel.activeCoachMessageId`: the one card that is live.
    var activeCoachMessageId: UUID? = nil
    /// Whether "Retry question" is offered under this answer's card.
    var canRetryCard: (UUID) -> Bool = { _ in false }
    /// `ChatViewModel.cardRetryInFlight`.
    var cardsRetrying: Set<UUID> = []
    /// `ChatViewModel.cardHelp`.
    var cardHelp: [UUID: CoachHelpProgress] = [:]
    /// The line under the mascot above a new thread (the Mac). Nil draws the
    /// mascot alone.
    var introLine: String? = MessageListView.introLine
    static let introLine = "Let’s sharpen this question together."
    /// Only Guide me first works on the question before answering it: Ask
    /// answers, Debate argues back and Discussion opens the topic up.
    static func introLine(for mode: ChatMode, answersFirst: Bool) -> String? {
        mode == .socratic && !answersFirst ? introLine : nil
    }
    /// Spec R2 Pass 3: "Save topics for practice?" at the end of the thread,
    /// below every answer and card (never over one). Nil: not shown.
    var studyInvitation: AnyView? = nil
    /// `ChatViewModel.commitPrompt`: drawn in its reply's place.
    var commitPrompt: CommitPrompt? = nil
    var onCommit: (CommitPrompt.Choice) -> Void = { _ in }
    /// `ChatViewModel.revealedByCommit`.
    var readsReplyId: UUID? = nil
    /// "Your turn: one like it", on the card that just ended.
    var yourTurn = YourTurnOffer()
    /// Achievements just earned: rows at the end of the thread once the reply
    /// is done, until the next message is sent.
    var achievements: AchievementStore? = nil
    @State private var earnedShown: Set<String> = []
    @Environment(\.brandLook) private var look

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var scroll = MessageListScrollState()
    @State private var showsJumpPill = false
    /// The open-at-latest jump ran: once per list, not on every appear. On
    /// the iPhone the list lives on in its tab while the student visits
    /// another (or History, or a lesson's cover), and `.task` restarts on
    /// each return — jumping then would lose their place, or a held reply.
    @State private var openedAtLatest = false
    @State private var coachHiddenForTyping = false
    /// Ask: the message a send put at the top, how far into a long one, and
    /// the reading area's height.
    @State private var sentTurnId: UUID?
    @State private var sentTurnHeight: CGFloat = 0
    @State private var readingHeight: CGFloat = 0
    @State private var askNews: AskScrollPolicy.News?

    /// Lessons: the lesson's id, for its interactive (the registry's,
    /// placed by `LessonInteractiveAnchor`). Nil: no interactive.
    var lessonID: String?
    @State private var crisisIndex = LessonCrisisIndex()
    @State private var interactiveIndex = LessonInteractiveIndex()
    /// Lesson 1.1's interactive: the opening picked (and the Mac's opened
    /// card, the iPhone's shown map), for the whole thread.
    @State private var tokenizer = TokenizerState()
    /// Every other card: what the student has done with it, for the whole
    /// thread (in memory only).
    @State private var interactives = InteractiveStateStore()
    #if os(iOS)
    /// The iPhone card's "Try it": its step 4 to the top of the reading area.
    @State private var interactiveJump = LessonInteractiveJump()
    #endif

    #if os(macOS)
    /// Night Studio, free chat: the latest completed reply's closing
    /// question becomes the Your turn card (the chat's mode allows it).
    var nightYourTurn = false
    /// The live focal Merc state, for the first reply's lamp.
    var mercMood: MercMood = .neutral
    var mercActivity: MercActivity = .idle
    /// Night Studio, lessons: the lesson is complete, so the part strip's
    /// dashed "more may come" segment goes.
    var nightLessonComplete = false
    @State private var nightParts = NightPartIndex()
    @State private var nightMarks = NightPartMarks()
    @State private var nightCurrentPart = 1
    #endif

    private static let bottomID = "message-list-bottom"
    #if os(iOS)
    /// The thread fades out over its last points above the "Jump to latest"
    /// strip and the composer instead of slicing a line in half at a hard
    /// edge. The end anchor is that tall, so a scroll to the bottom leaves
    /// the newest message clear of the fade.
    private static let bottomFade: CGFloat = 14
    private static let bottomAnchorHeight: CGFloat = bottomFade
    #else
    private static let bottomAnchorHeight: CGFloat = 1
    #endif
    private static let coachID = "lesson-coach"

    /// Which footer follows the thread; when it changes the end of the list
    /// moves.
    private enum Footer: Equatable { case none, retry, explainMore }

    private var footer: Footer {
        if case .failed(_, let isRetryable) = phase, isRetryable { return .retry }
        return shouldShowExplainMore ? .explainMore : .none
    }

    private var earnedRows: [Achievement] {
        Self.earnedRows(phase: phase, latest: messages.last, waiting: achievements?.pendingToasts ?? [])
    }

    /// Not while Merc writes, and never under a reply that brought help.
    static func earnedRows(phase: ChatViewModel.Phase, latest: ChatMessage?, waiting: [Achievement]) -> [Achievement] {
        phase == .sending || phase == .streaming || latest?.needsSupport == true ? [] : waiting
    }

    /// The rows the student has seen are done with.
    private func settleEarned() {
        guard !earnedShown.isEmpty else { return }
        achievements?.clearEarned(ids: earnedShown)
        earnedShown = []
    }

    /// What sits at the end of the thread: the footer, and whether the latest
    /// message is a failure line alone. When it changes, the end moves.
    private struct ThreadEnd: Equatable {
        let footer: Footer
        let latestIsBareFailure: Bool
        /// The help card came in under the latest reply.
        let latestNeedsSupport: Bool
    }

    private var threadEnd: ThreadEnd {
        ThreadEnd(footer: footer, latestIsBareFailure: Self.isBareFailure(messages.last),
                  latestNeedsSupport: messages.last?.needsSupport == true)
    }

    /// A reply that failed before any text arrived: its row is the failure
    /// line alone (and Retry, when it helps).
    static func isBareFailure(_ message: ChatMessage?) -> Bool {
        guard let message, message.role == .assistant,
              case .failed = message.status else { return false }
        return message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The coach row exists (it collapses rather than leaves while the
    /// student types — taking the first row out of a lazy stack scrolled far
    /// down can leave it laid out blank).
    private var hasCoachRow: Bool {
        coach != nil && !dynamicTypeSize.isAccessibilitySize
    }

    /// The latest assistant message — the one whose avatar reflects the live
    /// thinking / speaking / listening state.
    private var focalAssistantId: ChatMessage.ID? {
        guard let last = messages.last, last.role == .assistant else { return nil }
        return last.id
    }

    /// The FIRST exchange of a Discussion chat (the user's opening message +
    /// Merc's first reply) gets a larger coach moment above the thread. Once a
    /// second user turn arrives it collapses and the compact per-message
    /// avatars carry Merc from there. (A one-exchange thread resumed from
    /// history shows it too — there it reads as an invitation to continue.)
    private var showsCoachIntro: Bool {
        #if os(macOS)
        !lessonStyle && messages.count <= 2 && !messages.contains(where: \.needsSupport)
        #else
        // A send puts the student's message at the top; Merc's line sits
        // over each reply (`MessageBubbleView`).
        false
        #endif
    }

    /// The iPhone's Ask chat: a send goes to the top and nothing follows the
    /// stream (`AskScrollPolicy`).
    private var anchorsSends: Bool {
        #if os(macOS)
        false
        #else
        !lessonStyle
        #endif
    }

    // In three parts: one expression is more than the compiler type-checks in
    // reasonable time.
    var body: some View {
        ScrollViewReader { proxy in
            announcing(in: following(in: list(proxy), proxy: proxy), proxy: proxy)
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            #if os(macOS)
            if lessonStyle, !nightPlan.parts.isEmpty {
                NightPartStrip(parts: nightPlan.parts,
                               current: min(nightCurrentPart, nightPlan.parts.count),
                               moreMayFollow: !nightLessonComplete) { number in
                    nightJump(toPart: number, proxy: proxy)
                }
                .padding(.horizontal, NightRowMetrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .macReadableColumn()
            }
            #endif
            ScrollView {
                ThreadStack(lazy: Self.threadIsLazy(lessonStyle: lessonStyle,
                                                    drawsCoachCards: coachActions != nil)) {
                    if let threadTitle {
                        Text(threadTitle)
                            .font(BrandFont.roundedTitle3)
                            .foregroundStyle(BrandColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                            // Capped like the header it stands in for:
                            // at AX5 it would fill an SE's reading area.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, BrandSpacing.lg)
                            .padding(.bottom, BrandSpacing.sm)
                            // The header's VoiceOver label already says it.
                            .accessibilityHidden(true)
                    }

                    if let coach, hasCoachRow {
                        MercCoachCard(line: coach.line, reaction: coach.reaction,
                                      liveActivity: coach.activity, performer: coach.performer, opens: coach.opens)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { geo in
                                geo.size.height
                            } action: { height in
                                scroll.coachHeight = height
                            }
                            .frame(height: coachHiddenForTyping ? 0 : nil, alignment: .top)
                            .clipped()
                            .opacity(coachHiddenForTyping ? 0 : 1)
                            .accessibilityHidden(coachHiddenForTyping)
                            .id(Self.coachID)
                    }

                    #if os(macOS)
                    if showsCoachIntro {
                        coachIntro
                            .transition(reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                    }
                    #endif

                    let interactive = interactivePlacement
                    let covered = coveredTurns
                    let cardHosts = coachActions == nil ? [:]
                        : CoachCardPlacement.hosts(in: messages.filter { !covered.contains($0.id) })
                    #if os(iOS)
                    let mercHome = mercHomeId(covered: covered, cardHosts: cardHosts)
                    let mercCard = mercCardId
                    let mercRooms = merc == nil && look != .white
                        ? [] : Self.repliesWithMercRoom(messages, covered: covered, all: look == .white)
                    #endif
                    ForEach(messages) { message in
                        #if os(macOS)
                        NightMessageRow(
                            message: message,
                            style: lessonStyle ? .lesson : .chat,
                            sections: lessonStyle ? nightParts.sections(for: message) : [],
                            firstPart: nightPlan.starts[message.id] ?? 1,
                            showsYourTurn: nightYourTurn && message.id == messages.last?.id
                                && message.role == .assistant && message.status == .idle,
                            crisisThread: nightCrisisReplies.contains(message.id),
                            showsMercLabel: !lessonStyle && nightLabelled.contains(message.id),
                            mercMood: message.id == focalAssistantId && !showsCoachIntro ? mercMood : .neutral,
                            mercActivity: message.id == focalAssistantId && !showsCoachIntro ? mercActivity : .idle,
                            quizInteraction: quizInteraction(for: message),
                            onReport: { reason in onReport(message, reason) },
                            onCheckTap: onCheckTap,
                            coordinateSpace: messageListSpace,
                            onPartMarkMoved: { number, minY in nightPartMarkMoved(number, minY: minY) },
                            interactiveAfter: interactive?.messageID == message.id
                                ? interactive?.position : nil,
                            interactiveCard: interactive?.cardRef ?? .tokenizer,
                            replyWait: ReplyWait.stage(for: message, pending: replyWait)
                        )
                        .equatable()
                        .id(message.id)
                        .onGeometryChange(for: CGFloat.self) { geo in
                            geo.frame(in: .named(messageListSpace)).minY
                        } action: { minY in
                            if message.id == messages.last?.id {
                                perform(scroll.policy.latestMessageMoved(minY: minY), proxy: proxy)
                            }
                        }
                        if message.needsSupport { supportCard(for: message, proxy: proxy) }
                        #else
                        let cardMessage = cardHosts[message.id].flatMap { owner in
                            owner == message.id ? message : messages.first(where: { $0.id == owner })
                        }
                        if message.id == sentTurnId { SentTurnMark(inset: sentTurnInset) }
                        if message.id == commitPrompt?.messageId {
                            // In the reply's place, under Merc's own line.
                            CommitPromptRow(merc: message.id == mercHome ? liveMerc : nil,
                                            keepsMercRoom: mercRooms.contains(message.id), onChoose: onCommit)
                                .id(message.id)
                                .onGeometryChange(for: CGRect.self) { geo in
                                    geo.frame(in: .named(messageListSpace))
                                } action: { rowMoved(message, to: $0, proxy: proxy) }
                        } else if !covered.contains(message.id) {
                            MessageBubbleView(
                                message: message,
                                onReport: { reason in onReport(message, reason) },
                                showsReport: true,
                                lessonStyle: lessonStyle,
                                showAvatar: !lessonStyle,
                                merc: message.id == mercHome ? liveMerc : nil,
                                mercHasCard: message.id == mercHome && mercCard != nil,
                                keepsMercRoom: mercRooms.contains(message.id),
                                isNearMerc: liveMerc != nil && messages.suffix(4).contains { $0.id == message.id },
                                onCheckTap: onCheckTap,
                                quizInteraction: quizInteraction(for: message),
                                // The lesson's interactive, between this
                                // reply's blocks (`LessonInteractiveSplit`).
                                interactiveAfter: interactive?.messageID == message.id
                                    ? interactive?.position : nil,
                                interactiveCard: interactive?.cardRef ?? .tokenizer,
                                replyWait: ReplyWait.stage(for: message, pending: replyWait)
                            )
                            .equatable()
                            .collapsed(cardRepeats(message, owner: cardMessage))
                            .id(message.id)
                            .onGeometryChange(for: CGRect.self) { geo in
                                geo.frame(in: .named(messageListSpace))
                            } action: { rowMoved(message, to: $0, proxy: proxy) }
                        }
                        // Spec R2: the answer's "Merc asks" card, right
                        // under it (or, once the student wrote a reply,
                        // under Merc's newest follow-up).
                        if message.needsSupport {
                            supportCard(for: message, proxy: proxy)
                        } else if let cardMessage {
                            coachCard(for: cardMessage, merc: cardMessage.id == mercCard ? liveMerc : nil)
                        }
                        #endif
                    }

                    if case .failed(_, let isRetryable) = phase, isRetryable {
                        retryFooter
                            .id("retry-footer")
                    } else if shouldShowExplainMore {
                        // Soft footer surfaced after the assistant has
                        // finished a turn and the user is idle. Mirrors
                        // the spec's "first answer concise; user taps
                        // for depth" loop. Disabled while sending so
                        // taps don't queue alongside an in-flight send.
                        explainMoreFooter
                            .id("explain-more-footer")
                    }

                    if let studyInvitation {
                        studyInvitation
                            .padding(.horizontal, BrandSpacing.lg)
                            .id("study-invitation")
                            .transition(.opacity)
                    }

                    ForEach(earnedRows) { earned in
                        EarnedRow(title: earned.title, symbol: earned.symbol, detail: earned.effortDetail)
                            .padding(.horizontal, BrandSpacing.lg)
                            .id("earned-\(earned.id)")
                            .transition(.opacity)
                            .onAppear { earnedShown.insert(earned.id) }
                    }

                    // The end of the thread, below every footer: what
                    // "scroll to the bottom" aims at.
                    Color.clear
                        .frame(height: Self.bottomAnchorHeight)
                        .id(Self.bottomID)
                        .accessibilityHidden(true)
                }
                // The reading column, centred in a wide window.
                .macReadableColumn()
                .whitePageColumn()
                .padding(.vertical, BrandSpacing.md)
                #if os(macOS)
                // Clear of the bottom fade below (and, under a lesson's
                // part strip, the top one).
                .padding(.bottom, 12)
                .padding(.top, nightFadesTop ? 12 : 0)
                #endif
                // Gated like every other explicit animation in the app: under
                // Reduce Motion the intro just disappears (its transition is
                // already opacity-only) instead of sliding the thread up.
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25),
                           value: showsCoachIntro)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    scroll.threadHeight = height
                }
                // Ask: room under the thread for the sent message to sit
                // at the top.
                .modifier(AnchorsSentTurn(isOn: anchorsSends, viewport: sentTurnId == nil ? 0 : readingHeight))
                .onGeometryChange(for: CGRect.self) { geo in
                    geo.frame(in: .named(messageListSpace))
                } action: { frame in
                    updateLayout(proxy) {
                        $0.contentMinY = frame.minY
                        $0.contentHeight = frame.height
                    }
                }
            }
            .coordinateSpace(.named(messageListSpace))
            #if os(iOS)
            .mercWindow(fade: Self.bottomFade, hand: scroll.hand)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.bottomFade)
                }
            }
            #endif
            #if os(macOS)
            // Night Studio: the thread fades into the canvas over its last
            // 18 pt instead of stopping at a hard edge (§2.8), and, under a
            // lesson's part strip, over its first 22 pt: text passes under
            // the strip and fades rather than being sliced by it.
            .mask { NightScrollFade(top: nightFadesTop ? 22 : 0) }
            // macOS 26: the toolbar's edge over the reader stays soft (it
            // turned an opaque grey in a narrow window).
            .nightSoftScrollEdge()
            #endif
            // Lesson 1.1's interactive keeps its opening for the thread,
            // and every other card its state.
            .environment(tokenizer)
            .environment(interactives)
            #if os(iOS)
            // Its "Try it" jumps to its openings: a move of the
            // student's own, as the Mac strip's jump to a part is.
            .environment(\.lessonInteractiveJump, interactiveJump)
            .onAppear {
                interactiveJump.perform = { animated in
                    scroll.policy.partJumped()
                    withAnimation(animated ? .smooth(duration: 0.45) : nil) {
                        proxy.scrollTo(LessonTokenizerCard.mapScrollID, anchor: .top)
                    }
                }
            }
            #endif
            // A card brings a part of itself into view (Patch the
            // Reward's track while a run plays, out of sight above the
            // chip the student tapped): the least scroll that shows it,
            // counted as the student's own move. On the next turn of the
            // main queue: a card asks from `onChange`, in the update that
            // resizes the part (Patch the Reward's panel opens its
            // question), and the proxy scrolls to the part's laid-out
            // frame: asked inside that update, it could aim at the frame
            // from before it. (ScrollViewReader and its scrollTo are
            // older than the iOS 17 target; nothing here is newer.)
            .environment(\.interactiveScrollIntoView,
                         InteractiveScrollAction(key: "lesson-list") { [scroll] id, animated in
                             scroll.policy.partJumped()
                             DispatchQueue.main.async {
                                 if animated {
                                     withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(id, anchor: nil) }
                                 } else {
                                     proxy.scrollTo(id, anchor: nil)
                                 }
                             }
                         })
            .modifier(StudentScrollTracking(watchesDrags: anchorsSends) { scrolling in
                scroll.hand?.isScrolling = scrolling
                guard anchorsSends else { return scroll.policy.studentScrolling(scrolling) }
                scroll.ask.studentScrolling(scrolling)
                // Help that came while the list was moving.
                if !scrolling { performAsk(scroll.ask.supportPlace, proxy: proxy) }
            })
            .onGeometryChange(for: CGFloat.self) { geo in
                geo.size.height
            } action: { height in
                if anchorsSends { readingHeight = height }
                updateLayout(proxy) { $0.viewportHeight = height }
            }

            // The pill's own strip under the list, never over the text: as
            // an overlay it covered a line of the reply it pointed past, and
            // with the keyboard up a large share of what was visible.
            if anchorsSends ? askNews != nil : showsJumpPill {
                jumpToLatestPill(proxy: proxy)
                    .frame(maxWidth: .infinity)
                    .modifier(PillFadeIn(animated: !reduceMotion))
            }
        }
        // The list and the strip together: whether the pill fits is
        // judged on this, which the strip doesn't change.
        .onGeometryChange(for: CGFloat.self) { geo in
            geo.size.height
        } action: { height in
            updateLayout(proxy) { $0.readingAreaHeight = height }
        }
    }

    /// Where the list goes as the thread changes.
    private func following(in content: some View, proxy: ScrollViewProxy) -> some View {
        content
            // The chat is built with its thread already loaded (the Mac's
            // window each time its sidebar row is chosen; the iPhone on a
            // cold launch, on every Home → Chat, on a history thread): open
            // at the latest message, as a thread that loads in place does.
            // `onChange(of: messages.last?.id)` below never sees the first
            // value, so without this the iPhone opened an old thread at its
            // first exchange. The lazy rows only estimate their heights
            // until they are drawn, so one jump lands short; it repeats
            // (briefly) until the end is in view, unless the student
            // scrolls first.
            .task {
                guard !openedAtLatest, !messages.isEmpty else { return }
                openedAtLatest = true
                if anchorsSends {
                    // A first send draws the list with its turn already in it.
                    guard sentTurnId == nil, let last = messages.last else { return }
                    return turnChanged(isNewReply: Self.isNewReply(last), last: last, proxy: proxy)
                }
                _ = scroll.policy.latestMessageChanged(isNewReply: false)
                for _ in 0..<8 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                    let action = scroll.policy.settleAtBottom()
                    guard action != .none else { return }
                    perform(action, proxy: proxy)
                }
            }
            .onChange(of: messages.last?.id) { _, newValue in
                guard newValue != nil, let last = messages.last else { return }
                // Merc's empty placeholder means a reply is on its way (a
                // send, Retry, Explain more, a lesson opener): glide down to
                // it. Anything else is a thread that just loaded: jump.
                let isNewReply = Self.isNewReply(last)
                if anchorsSends { return turnChanged(isNewReply: isNewReply, last: last, proxy: proxy) }
                perform(scroll.policy.latestMessageChanged(isNewReply: isNewReply), proxy: proxy)
            }
            .onChange(of: messages.last?.content) { _, content in
                // An empty placeholder is a new reply, handled just above.
                guard !anchorsSends, let content, !content.isEmpty else { return }
                perform(scroll.policy.latestMessageGrew(), proxy: proxy)
            }
            .onChange(of: threadEnd) { _, end in
                guard !anchorsSends else { return }
                perform(scroll.policy.footerChanged(latestIsBareFailure: end.latestIsBareFailure),
                        proxy: proxy)
            }
            // Spec R2: Merc's follow-up finished and the "Merc asks" card
            // left from above it to below it, moving every line of it up by
            // the card's height. A reply being read at its first line goes
            // back there.
            .onChange(of: coachActions == nil ? nil : LatestCardHost(messages: messages)) { old, new in
                guard let old, let new, new.cardMovedIn(from: old) else { return }
                if anchorsSends {
                    // The written reply it left behind moved up by as much.
                    if scroll.ask.restsAtTurn { afterLayout { performAsk(.showTurn(animated: false), proxy: proxy) } }
                    return
                }
                perform(scroll.policy.cardFollowedExchange(), proxy: proxy)
            }
    }

    /// What VoiceOver hears, and what else a finished reply sets off.
    private func announcing(in content: some View, proxy: ScrollViewProxy) -> some View {
        content
            // VoiceOver hears a reply land or fail wherever its focus is
            // (AUD-23).
            // A new message, or another thread: the achievement rows go.
            .onChange(of: phase) { _, new in if new == .sending { settleEarned() } }
            .onChange(of: messages.first?.id) { _, _ in settleEarned() }
            // New chat, or a lesson closed: this view goes with its rows.
            .onDisappear { settleEarned() }
            .onChange(of: phase) { old, new in
                let cards = cardStates
                if anchorsSends, new == .idle, old == .streaming || old == .sending,
                   let last = messages.last, last.role == .assistant, !coveredTurns.contains(last.id) {
                    scroll.ask.replyFinished(top: scroll.ask.geometry.latestMessageMinY)
                    syncAskNews()
                    afterLayout { performAsk(scroll.ask.supportPlace, proxy: proxy) }
                }
                if let line = ChatAnnouncement.afterPhaseChange(from: old, to: new, latest: messages.last,
                                                                photoLimitNotice: photoLimitNotice,
                                                                readsReply: messages.last?.id == readsReplyId
                                                                    && readsReplyId != nil,
                                                                mayAskAgain: cards.values.contains(where: \.mayAskAgain),
                                                                cardSaysIt: cards.values.contains { $0.pendingChoiceId != nil },
                                                                speaker: shownSpeaker) {
                    AccessibilityNotification.Announcement(line).post()
                }
            }
            // The cards too. Here, not in the card: it can move under Merc's
            // follow-up as a new view, so it can't tell what changed.
            .onChange(of: cardStates) { old, new in
                if let line = ChatAnnouncement.cardChanges(from: old, to: new, saysHeld: phase == .idle)
                    ?? ChatAnnouncement.quietEnd(from: old, to: new) {
                    AccessibilityNotification.Announcement(line).post()
                }
                // Here, in the update that puts the card on the page: later, it
                // would show finished and then unfold.
                if let liveMerc {
                    let newest = messages.last { $0.coach != nil }?.id
                    for event in MercChatSnapshot.cardEvents(from: old, to: new, revealed: readsReplyId, newest: newest, isOnScreen: willShowCard) {
                        liveMerc.send(event)
                    }
                }
                if anchorsSends, let arrival = CardArrival(from: old, to: new, revealed: readsReplyId) { cardArrived(arrival, proxy: proxy) }
            }
            .onChange(of: cardHelp) { old, new in
                if let line = ChatAnnouncement.helpChange(from: old, to: new) {
                    AccessibilityNotification.Announcement(line).post()
                }
            }
            .onChange(of: commitPrompt, initial: true) { _, prompt in
                guard prompt != nil else { return }
                AccessibilityNotification.Announcement(CommitPrompt.line).post()
            }
            // The help card, once, when it comes in with a reply: not again on
            // a redraw, nor when a saved chat opens with one.
            .onChange(of: SupportArrival(latest: messages.last)) { old, new in
                guard new.isArrival(after: old) else { return }
                AccessibilityNotification.Announcement(CrisisCardCopy.announcement).post()
                if let id = new.id { showSupportCard(under: id, proxy: proxy) }
            }
            // The interactive left the thread from above the reading place
            // (a crisis line arrived): a reply held at its top stays there.
            .onChange(of: interactivePlacement) { old, new in
                guard old != nil, new == nil, !scroll.policy.isFollowing,
                      scroll.policy.didHoldCurrentReply else { return }
                perform(.showLatestMessageTop, proxy: proxy)
            }
            #if DEBUG
            // `-InteractiveScroll top|reveal|after` (shots only, both
            // platforms): once a reply settles, the lesson's card's top,
            // its reveal or its end.
            .onChange(of: phase) { _, new in
                guard new == .idle, lessonStyle, let target = InteractiveLaunchOptions.current.scroll else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    scroll.policy.partJumped()
                    proxy.scrollTo(InteractiveScrollID.id(for: target),
                                   anchor: target == .reveal ? .top : UnitPoint(x: 0.5, y: 0.45))
                }
            }
            // `-NightScrollToInteractive top|map` (shots only, both
            // platforms; `context` on the iPhone): once a reply settles,
            // Lesson 1.1's interactive (or its map) at the top of the
            // reading area.
            .onChange(of: phase) { _, new in
                guard new == .idle, lessonStyle,
                      let target = UserDefaults.standard.string(forKey: "NightScrollToInteractive") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    scrollToInteractive(target, proxy: proxy)
                }
            }
            #endif
            #if os(macOS) && DEBUG
            // `-NightScrollToPart <n>` (shots only): each time a reply
            // settles, the part strip's jump to part n.
            .onChange(of: phase) { _, new in
                guard new == .idle, lessonStyle,
                      let part = Int(UserDefaults.standard.string(forKey: "NightScrollToPart") ?? "") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { nightJump(toPart: part, proxy: proxy) }
            }
            #endif
            #if DEBUG
            // `-LessonJumpToLatest YES` (shots only): each time a lesson
            // reply settles, the "Jump to latest" pill's jump, so a check at
            // the end of a long reply is on screen.
            .onChange(of: phase) { _, new in
                guard new == .idle, lessonStyle, UserDefaults.standard.bool(forKey: "LessonJumpToLatest") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    perform(scroll.policy.jumpToLatest(), proxy: proxy)
                }
            }
            #endif
            .onChange(of: composerFocused) { _, focused in
                let geometry = scroll.policy.geometry
                let coachOnScreen = hasCoachRow && !coachHiddenForTyping
                    && CoachCardPresence.isOnScreen(coachHeight: scroll.coachHeight,
                                                    topInset: BrandSpacing.md, geometry: geometry)
                let toBottom = scroll.coach.composerFocusChanged(
                    focused: focused, coachOnScreen: coachOnScreen, geometry: geometry)
                syncCoachPresence()
                if toBottom { perform(.scrollToBottom(animated: false), proxy: proxy) }
            }
    }

    // MARK: The iPhone's Ask chat (`AskScrollPolicy`)

    /// The choice turns their card shows (`CoachCardCover`).
    private var coveredTurns: Set<UUID> {
        guard let coachActions else { return [] }
        return CoachCardCover.hidden(in: messages) { message in
            message.coach.map { cardPresentation(message, card: $0, actions: coachActions).showsWords } ?? false
        }
    }

    /// Of a long message only the last part stays above the reply.
    private var sentTurnInset: CGFloat { max(0, sentTurnHeight - readingHeight * 0.4) }

    /// Once the rows of this update have their places.
    private func afterLayout(_ work: @escaping @MainActor () async -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            await work()
        }
    }

    /// Merc's empty placeholder: a reply is on its way.
    private static func isNewReply(_ last: ChatMessage) -> Bool {
        last.role == .assistant && last.content.isEmpty && last.status == .streaming
    }

    /// The latest message is another one: a turn of the student's, or a
    /// thread that was opened.
    private func turnChanged(isNewReply: Bool, last: ChatMessage, proxy: ScrollViewProxy) {
        guard isNewReply else {
            sentTurnId = nil
            let action = scroll.ask.loaded()
            syncAskNews()
            return afterLayout { performAsk(action, proxy: proxy) }
        }
        // Their words are sent: the keyboard gives the reading area back.
        hideKeyboard()
        // A tapped option is marked on the card, where the student is.
        if coveredTurns.contains(last.id) {
            scroll.ask.usedCard()
            return syncAskNews()
        }
        let asked = messages.dropLast().last
        let turnId = asked?.role == .user ? asked?.id ?? last.id : last.id
        sentTurnHeight = scroll.rowHeights[turnId] ?? 0
        sentTurnId = turnId
        let action = scroll.ask.sent()
        syncAskNews()
        afterLayout { performAsk(action, proxy: proxy) }
    }

    private func cardArrived(_ arrival: CardArrival, proxy: ScrollViewProxy) {
        afterLayout {
            // His nod for a right answer plays on a page that stands still;
            // the rest of the result comes into view after it. Moving under
            // it, a small phone had him off the top before he had finished.
            // Not for a nod nobody sees, with the card's head off the top (or, on
            // white, so near it that only his face shows).
            if arrival.part == .outcome, liveMerc?.isCelebrating == true,
               (scroll.cardParts[arrival.messageId]?[.lead]?.minY ?? 0) >= (look == .white ? MercStageSize.least / 2 : 0) {
                // `sentTurnId` is live; `messages` is this view's own copy.
                let turn = sentTurnId
                try? await Task.sleep(for: .seconds(MercSpec.celebration))
                guard sentTurnId == turn else { return }
            }
            scroll.newsCard = arrival.messageId
            performAsk(scroll.ask.cardChanged(arrival.part, frame: scroll.cardParts[arrival.messageId]?[arrival.part],
                                              whole: openCardFrame(arrival.messageId)),
                       proxy: proxy)
            syncAskNews()
            // Now that it is laid out: `willShowCard` was only a guess.
            guard arrival.part == .lead, let liveMerc else { return }
            if askNews != .asked {
                liveMerc.send(.cardSeen)
            } else if liveMerc.state.phase != .peeking {
                liveMerc.send(.cardReady(onScreen: false))
            }
        }
    }

    static func explainMoreHint(_ speaker: CastMember) -> String {
        "Asks \(speaker == .merc ? "Mercurius" : speaker.name) to expand on the previous answer in more depth"
    }

    /// Who the page shows beside the newest reply.
    private var shownSpeaker: CastMember {
        #if os(iOS)
        messages.last?.speaker ?? .merc
        #else
        messages.last { $0.role == .assistant }?.nightSpeaker ?? .merc
        #endif
    }

    private func syncAskNews() {
        let news = scroll.ask.showsPill ? scroll.ask.news : nil
        guard news != askNews else { return }
        if askNews == .asked { liveMerc?.send(.cardSeen) }
        askNews = news
    }

    // MARK: Merc (`MercPipeline`)

    /// Nil in a thread with a help card, under a reply or in place of a
    /// question: he keeps still there.
    private var liveMerc: MercMotion? {
        MercChatSnapshot.isQuiet(messages) || cardHelp.values.contains(.support) ? nil : merc
    }

    #if os(iOS)
    /// The reply he stands over: the latest one that is drawn.
    private func mercHomeId(covered: Set<UUID>, cardHosts: [UUID: UUID]) -> UUID? {
        guard merc != nil else { return nil }
        return messages.last { message in
            message.role == .assistant && !covered.contains(message.id) && !Self.isBareFailure(message)
                && !cardRepeats(message, owner: cardHosts[message.id].flatMap { id in messages.first { $0.id == id } })
        }?.id
    }

    /// The card he brought: the newest one, while it is more than a row.
    private var mercCardId: UUID? {
        guard merc != nil, let coachActions,
              let message = messages.last(where: { $0.coach != nil }), let card = message.coach else { return nil }
        switch cardPresentation(message, card: card, actions: coachActions).style {
        case .pending, .full, .closed: return message.id
        default: return nil
        }
    }
    #endif

    /// The replies with no bubble of the student's right above them. Decided
    /// by the thread alone, so a turn keeps its height as it gets older.
    /// `all`: on white every reply has it, and he stands clear of the bubble.
    static func repliesWithMercRoom(_ messages: [ChatMessage], covered: Set<UUID>, all: Bool = false) -> Set<UUID> {
        var rooms: Set<UUID> = [], followsStudent = false
        for message in messages where !covered.contains(message.id) {
            if message.role == .assistant, all || !followsStudent { rooms.insert(message.id) }
            followsStudent = message.role == .user
        }
        return rooms
    }

    /// Whether the card that just came will be in view: what the scroll rules
    /// say, asked with the place its outline had.
    private func willShowCard(_ id: UUID) -> Bool {
        var rules = scroll.ask
        _ = rules.cardChanged(.lead, frame: scroll.cardParts[id]?[.lead])
        return rules.news != .asked
    }

    /// The card the student can answer now.
    private var openCardId: UUID? {
        guard let id = activeCoachMessageId,
              messages.last(where: { $0.id == id })?.coach?.status == .open else { return nil }
        return id
    }

    /// All of a card, while it can be answered. Nil at night, where no card
    /// says so.
    private func openCardFrame(_ id: UUID?) -> CGRect? {
        id.flatMap { $0 == openCardId ? scroll.cardParts[$0]?[.whole] : nil }
    }

    /// What the card can do, with the list told that the student is there.
    private func noticingUse(_ actions: CoachCardActions) -> CoachCardActions {
        guard anchorsSends else { return actions }
        let used: () -> Void = {
            scroll.ask.usedCard()
            syncAskNews()
        }
        var noticing = actions
        noticing.answerChoice = { used(); actions.answerChoice($0, $1) }
        noticing.answerText = { used(); actions.answerText($0, $1) }
        noticing.help = { used(); actions.help($0, $1) }
        noticing.resend = { used(); actions.resend($0) }
        return noticing
    }

    /// `card`: the one a `.reveal` is about, when it isn't the pill's.
    private func performAsk(_ action: AskScrollPolicy.Action, card: UUID? = nil, proxy: ScrollViewProxy) {
        let glide: Animation? = reduceMotion ? nil : .easeOut(duration: 0.3)
        switch action {
        case .none: break
        case .showTurn(let animated):
            withAnimation(animated ? glide : nil) { proxy.scrollTo(SentTurnMark.id, anchor: .top) }
        case .reveal(let part, let fromTop):
            guard let card = card ?? scroll.newsCard else { return }
            withAnimation(glide) { proxy.scrollTo(part.scrollID(card), anchor: fromTop ? .top : nil) }
        case .scrollToEnd:
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        case .keepEndInView:
            proxy.scrollTo(Self.bottomID, anchor: nil)
        case .showSupport(let fromTop):
            guard let id = messages.last(where: \.needsSupport)?.id else { return }
            proxy.scrollTo(Self.supportMarkId(id), anchor: fromTop ? .top : nil)
        }
    }

    /// A message's row, or the commit line in its place, was laid out.
    private func rowMoved(_ message: ChatMessage, to frame: CGRect, proxy: ScrollViewProxy) {
        scroll.rowHeights[message.id] = frame.height
        if message.id == sentTurnId { sentTurnHeight = frame.height }
        guard message.id == messages.last?.id else { return }
        if anchorsSends {
            updateLayout(proxy) { $0.latestMessageMinY = frame.minY }
        } else {
            perform(scroll.policy.latestMessageMoved(minY: frame.minY), proxy: proxy)
        }
    }

    /// A new layout of the list (content or reading area) arrived.
    private func updateLayout(_ proxy: ScrollViewProxy, _ change: (inout MessageListGeometry) -> Void) {
        guard anchorsSends else {
            var geometry = scroll.policy.geometry
            change(&geometry)
            return layoutChanged(geometry, proxy: proxy)
        }
        var geometry = scroll.ask.geometry
        change(&geometry)
        // Only a list that gets shorter can hide the question.
        let open = geometry.viewportHeight < scroll.ask.geometry.viewportHeight ? openCardId : nil
        if scroll.ask.geometryChanged(geometry, roomBelow: max(0, geometry.contentHeight - scroll.threadHeight),
                                      lead: open.flatMap { scroll.cardParts[$0]?[.lead] }) {
            afterLayout {
                let open = openCardId
                performAsk(scroll.ask.settle(lead: open.flatMap { scroll.cardParts[$0]?[.lead] }), card: open, proxy: proxy)
            }
        }
        scroll.ask.noteSeen(lead: scroll.newsCard.flatMap { scroll.cardParts[$0]?[.lead] },
                            replyTop: geometry.latestMessageMinY)
        syncAskNews()
    }

    private func layoutChanged(_ geometry: MessageListGeometry, proxy: ScrollViewProxy) {
        perform(scroll.policy.geometryChanged(geometry), proxy: proxy)
        if coach != nil,
           scroll.coach.geometryChanged(composerFocused: composerFocused, geometry: geometry) {
            perform(.scrollToBottom(animated: false), proxy: proxy)
        }
        syncCoachPresence()
        let shows = !messages.isEmpty && scroll.policy.showsJumpPill
        if shows != showsJumpPill {
            // The strip comes and goes at once, not animated: an animated
            // strip resizes the list over 0.2 s while the policy already has
            // the new height, so a scroll to the end issued for the new
            // height (the strip leaving at the end) landed past the end on
            // the list's in-between frame. The pill itself fades in
            // (`PillFadeIn`).
            showsJumpPill = shows
        }
    }

    /// Whether the thread is a lazy stack. Not in lessons, and not where
    /// "Merc asks" cards are drawn (the iPhone's Ask chat, Spec R2): there,
    /// as in a lesson, the rows are few and very tall (an answer, then a
    /// card about 550 pt tall), and a lazy stack only estimates the rows it
    /// hasn't drawn — from the tall ones it has. On the simulator with real
    /// layouts its reported height swung by hundreds of points each time
    /// the reading area changed (1,031 ↔ 1,456 pt; 3,575 ↔ 7,620 pt with a
    /// long question): the "Jump to latest" strip, judged on that height,
    /// showed and hid every frame (the faint pill above the composer), a
    /// scroll to the end landed in estimated space past the real end (the
    /// blank list after a card reply, until the reply finished), and the
    /// student's own Merc reply streamed into a row that was never drawn.
    /// The Mac draws no cards and keeps the lazy stack.
    static func threadIsLazy(lessonStyle: Bool, drawsCoachCards: Bool) -> Bool {
        !lessonStyle && !drawsCoachCards
    }

    /// The "Jump to latest" pill's jump. A lazy stack only estimates the
    /// rows it hasn't drawn, so the glide can land short (mid-answer): once
    /// it is done, the end is checked a few times and reached without
    /// animation, unless the student scrolls first.
    private func jumpToLatest(proxy: ScrollViewProxy) {
        perform(scroll.policy.jumpToLatest(), proxy: proxy)
        scroll.settleTask?.cancel()
        scroll.settleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<8 {
                guard !Task.isCancelled else { return }
                let action = scroll.policy.settleAtBottom()
                guard action != .none else { return }
                perform(action, proxy: proxy)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func syncCoachPresence() {
        let hidden = scroll.coach.isHiddenForTyping
        if hidden != coachHiddenForTyping {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { coachHiddenForTyping = hidden }
        }
    }

    private func perform(_ action: MessageScrollPolicy.Action, proxy: ScrollViewProxy) {
        switch action {
        case .none:
            break
        case .scrollToBottom(let animated):
            if animated, !reduceMotion {
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(Self.bottomID, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        case .showLatestMessageTop:
            if let id = messages.last?.id { proxy.scrollTo(id, anchor: .top) }
        }
    }

    /// Sits in its own strip under the list whenever the end of the thread
    /// is out of view — after a long reply was held at its top, or when the
    /// student scrolled up to re-read.
    #if os(macOS)
    private func jumpToLatestPill(proxy: ScrollViewProxy) -> some View {
        // Night Studio: a pill of floating chrome (§5.4).
        Button {
            jumpToLatest(proxy: proxy)
        } label: {
            Label("Jump to latest", systemImage: "arrow.down")
                .nightFont(.calloutStrong)
                .foregroundStyle(Night.accentText)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .nightChrome(in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .nightFocusRing(Capsule())
        .padding(.vertical, 6)
        .help("Scroll to the newest message")
        .accessibilityHint("Scrolls to the newest message")
    }
    #else
    private func jumpToLatestPill(proxy: ScrollViewProxy) -> some View {
        let go = {
            guard askNews != nil else { return jumpToLatest(proxy: proxy) }
            performAsk(scroll.ask.pillTapped(lead: scroll.newsCard.flatMap { scroll.cardParts[$0]?[.lead] },
                                             whole: openCardFrame(scroll.newsCard)), proxy: proxy)
            syncAskNews()
        }
        return HStack(spacing: BrandSpacing.sm) {
            if askNews == .asked, let liveMerc {
                MercPeek(liveMerc, label: Self.peekLabel, action: go)
            }
            jumpPill(action: go)
        }
        .padding(.vertical, BrandSpacing.xxs)
    }

    private static let peekLabel = "Go to Merc's question"

    private func jumpPill(action: @escaping () -> Void) -> some View {
        let title = askNews?.label(by: shownSpeaker) ?? "Jump to latest"
        return threadPill(title, systemImage: "arrow.down", action: action) {
            Button(action: action) {
                Label(title, systemImage: "arrow.down")
                    .font(BrandFont.caption.weight(.semibold))
                    .foregroundStyle(BrandColor.accentText)
                    .padding(.vertical, BrandSpacing.sm)
                    .padding(.horizontal, BrandSpacing.md)
                    .background(BrandColor.surfaceElevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(BrandColor.accentEdge(0.35), lineWidth: 1))
                    // No shadow: the night look casts none (SPEC.md §2.6). The stroke carries the edge.
                    .tapTarget()
            }
            .buttonStyle(.plain)
        }
        // Chrome that takes reading space: it stops growing at xxxLarge so
        // at accessibility sizes its strip stays small (long-press shows it
        // large).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .accessibilityHint(askNews?.hint(by: shownSpeaker) ?? "Scrolls to the newest message")
    }

    #endif

    private var introAccessibilityLabel: String {
        let who = "\(shownSpeaker.name), your \(shownSpeaker == .luna ? "guide" : "tutor")"
        return introLine.map { "\(who): \($0)" } ?? who
    }

    /// The larger Merc coach moment above a brand-new thread — the handoff
    /// beat between the empty-state intro ("Hi, I'm Merc") and the compact
    /// per-message avatars. Carries the live thinking/speaking motion while
    /// Merc works on his first reply.
    #if os(macOS)
    private var coachIntro: some View {
        // Night Studio: Merc in his lamp, on the page.
        VStack(spacing: 10) {
            if shownSpeaker == .merc {
                NightMercLamp(.idle, size: 64, mood: mercMood, activity: mercActivity, antics: true)
            } else {
                NightCastLamp(shownSpeaker, mercActivity == .aiThinking ? .working : mercActivity == .aiSpeaking ? .speaking : .ready,
                              size: 64)
            }
            if let introLine {
                Text(introLine)
                    .nightFont(.callout)
                    .foregroundStyle(Night.ink2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, BrandSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(introAccessibilityLabel)
    }

    #endif

    #if os(macOS)
    private var retryFooter: some View {
        // Night Studio: under the failure line, a secondary button (§5.10).
        HStack {
            NightSecondaryButton(RetryCountdown.title(secondsLeft: retrySecondsLeft),
                                 systemImage: "arrow.clockwise", action: onRetry)
                .monospacedDigit()
                .disabled(retrySecondsLeft != nil)
                .help("Try again (⌘R)")
                .accessibilityLabel("Retry sending the last message")
                .accessibilityValue(RetryCountdown.accessibilityValue(secondsLeft: retrySecondsLeft))
                .announcesRetryReady(secondsLeft: retrySecondsLeft)
            Spacer()
        }
        .padding(.horizontal, NightRowMetrics.gutter)
        .padding(.bottom, BrandSpacing.sm)
    }

    #else
    private var retryFooter: some View {
        HStack {
            Spacer()
            threadPill(RetryCountdown.title(secondsLeft: retrySecondsLeft), systemImage: "arrow.clockwise",
                       isWaiting: retrySecondsLeft != nil, action: onRetry) {
                Button(action: onRetry) {
                    Label(RetryCountdown.title(secondsLeft: retrySecondsLeft), systemImage: "arrow.clockwise")
                        .font(BrandFont.caption)
                        .monospacedDigit()
                        .padding(.vertical, BrandSpacing.sm)
                        .padding(.horizontal, BrandSpacing.md)
                        .background(BrandColor.surfaceElevated)
                        .foregroundStyle(retrySecondsLeft == nil ? BrandColor.accentText : BrandColor.textSecondary)
                        .clipShape(Capsule())
                        .macHoverHighlight(cornerRadius: 999)
                        .tapTarget()
                }
            }
            .disabled(retrySecondsLeft != nil)
            #if os(macOS)
            .help("Try again (⌘R)")
            #endif
            .accessibilityLabel("Retry sending the last message")
            .accessibilityValue(RetryCountdown.accessibilityValue(secondsLeft: retrySecondsLeft))
            .announcesRetryReady(secondsLeft: retrySecondsLeft)
            .overlay(alignment: .bottomLeading) {
                if liveMerc != nil {
                    let place = MercStageSize.home
                    Color.clear
                        .frame(width: place.width, height: place.height)
                        .mercSpot(.retry)
                        .offset(x: -(place.width + BrandSpacing.sm))
                        .allowsHitTesting(false)
                }
            }
            Spacer()
        }
        // The knot over his head stays clear of the line that says what went
        // wrong. No knot after Stop.
        .padding(.top, liveMerc == nil || phase == .failed(reason: ChatViewModel.stoppedReason, isRetryable: true) ? 0 : 44)
        .padding(.bottom, BrandSpacing.sm)
    }

    #endif

    /// Visible when the conversation is idle and the most recent reply
    /// was from the assistant — invites the user to ask for more depth
    /// without re-typing. Wires to `ChatViewModel.explainMore()` which
    /// re-issues the chat request with `responseMode = .deep`.
    ///
    /// In the free chat the chip leads-aligns with Merc's text, so it reads as
    /// part of his turn; in lessons it stays centered.
    #if os(macOS)
    private var explainMoreFooter: some View {
        // Night Studio: the real reply chips, as floating chrome under the
        // latest reply (§5.4). No "hint": there is no such feature.
        HStack(spacing: 10) {
            NightReplyChip(title: "Explain more", systemImage: "text.alignleft", action: onExplainMore)
                .help(NightModeCopy.explainMoreHelp(shownSpeaker))
                .accessibilityHint(Self.explainMoreHint(shownSpeaker))
            if let onQuizMe, Self.studentTurnCount(messages) >= 2 {
                NightReplyChip(title: "Quiz me", systemImage: "checklist", action: onQuizMe)
                    .help("A short quiz on this conversation")
                    .accessibilityHint("Generates a short quiz from this conversation")
            }
            Spacer()
        }
        .padding(.horizontal, NightRowMetrics.gutter)
        .padding(.bottom, BrandSpacing.sm)
    }

    #else
    private var explainMoreFooter: some View {
        HStack {
            if lessonStyle { Spacer() }
            // Side by side, or stacked at the largest text sizes.
            ViewThatFits(in: .horizontal) {
                HStack { followUpChips }
                VStack(alignment: .leading) { followUpChips }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, lessonStyle ? 0 : BrandSpacing.lg)
        .padding(.top, BrandSpacing.xs)
        .padding(.bottom, BrandSpacing.sm)
    }

    #endif

    /// The cards that are drawn, by message.
    private var cardStates: [UUID: CoachCardState] {
        guard coachActions != nil else { return [:] }
        return Dictionary(messages.compactMap { message in message.coach.map { (message.id, $0) } },
                          uniquingKeysWith: { _, newer in newer })
    }

    private func cardPresentation(_ message: ChatMessage, card: CoachCardState,
                                  actions: CoachCardActions) -> MercAsksPresentation {
        let canInteract: Bool = {
            switch phase {
            case .idle, .failed: return true
            case .sending, .streaming: return false
            }
        }()
        return MercAsksPresentation.make(
            card: card, isActive: message.id == activeCoachMessageId,
            canInteract: canInteract, canRetry: canRetryCard(message.id),
            readOnly: actions.readOnly)
    }

    /// Merc's follow-up to a tap says only what the card right under it says
    /// too: the card has the words, and the bubble isn't drawn.
    private func cardRepeats(_ message: ChatMessage, owner: ChatMessage?) -> Bool {
        // (A tapped option's follow-up isn't drawn at all: `coveredTurns`.)
        guard let owner, owner.id != message.id, let card = owner.coach, let coachActions,
              message.status == .idle else { return false }
        return cardPresentation(owner, card: card, actions: coachActions).showsWords && CoachCardFace(card).says(message.content)
    }

    /// The help card just came in: put it in view (its top, when it is taller
    /// than the list), with the keyboard out of its way. No motion. Ask then
    /// keeps it there while the reply above it is written.
    private func showSupportCard(under id: UUID, proxy: ScrollViewProxy) {
        hideKeyboard()
        if anchorsSends {
            scroll.ask.supportArrived()
            syncAskNews()
        }
        Task {
            // Once laid out, and again once the keyboard is gone.
            for wait in [50, 400] {
                try? await Task.sleep(for: .milliseconds(wait))
                if anchorsSends {
                    performAsk(scroll.ask.supportPlace, proxy: proxy)
                    continue
                }
                proxy.scrollTo(Self.supportCardId(id), anchor: .top)
            }
        }
    }

    private func hideKeyboard() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private static func supportCardId(_ id: UUID) -> String { "crisis-card-\(id)" }
    /// The card and a little below it, clear of the fade at the list's foot.
    private static func supportMarkId(_ id: UUID) -> String { "crisis-mark-\(id)" }

    /// The help card under a reply the server read as a crisis.
    private func supportCard(for message: ChatMessage, proxy: ScrollViewProxy) -> some View {
        CrisisResourcesCard()
            .frame(maxWidth: 560, alignment: .leading)
            #if os(macOS)
            .padding(.horizontal, NightRowMetrics.gutter)
            #else
            .padding(.horizontal, BrandSpacing.lg)
            #endif
            .padding(.vertical, BrandSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(messageListSpace)) } action: { frame in
                        guard anchorsSends, message.id == messages.last?.id else { return }
                        if scroll.ask.supportMoved(to: frame) {
                            afterLayout { performAsk(scroll.ask.supportPlace, proxy: proxy) }
                        }
                    }
                    .id(Self.supportMarkId(message.id))
                    .padding(.bottom, -12)
            }
            .id(Self.supportCardId(message.id))
    }

    /// The "Merc asks" card under an answer, if it has one to draw.
    @ViewBuilder
    private func coachCard(for message: ChatMessage, merc: MercMotion?) -> some View {
        if let card = message.coach, let coachActions {
            let presentation = cardPresentation(message, card: card, actions: coachActions)
            if presentation.style != .hidden {
                MercAsksCard(messageId: message.id, card: card, presentation: presentation,
                             actions: noticingUse(coachActions), isRetrying: cardsRetrying.contains(message.id),
                             helpProgress: cardHelp[message.id], merc: merc, yourTurn: yourTurn,
                             onPartMoved: { part, frame in scroll.cardParts[message.id, default: [:]][part] = frame })
                    // He stands in its head; the room over it is below.
                    .mercCardDelivery(merc, spaceAbove: .infinity)
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, BrandSpacing.lg)
                    .padding(.top, self.merc != nil && presentation.hasMercsPlace
                        ? MercStageSize.overCard + (look == .white ? BrandSpacing.md : -BrandSpacing.sm) : BrandSpacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id("merc-asks-\(message.id)")
            }
        }
    }

    /// blocks_v1 interaction for one lesson bubble: taps live only on the
    /// LATEST assistant message while no reply is in flight; older [Q]s
    /// render inert with the student's prior pick recovered from the
    /// following user message's "I picked X)" prefix — zero persistence
    /// changes. A complete [Q] in a reply that was then cut off stays
    /// answerable: the pick keeps that reply on the wire (AUD-29).
    private func quizInteraction(for message: ChatMessage) -> MessageBubbleView.QuizInteraction? {
        guard lessonStyle, let onQuizPick else { return nil }
        let isLatest = message.id == focalAssistantId
        let canAnswer: Bool
        switch phase {
        case .idle, .failed: canAnswer = true
        case .sending, .streaming: canAnswer = false
        }
        return MessageBubbleView.QuizInteraction(
            isEnabled: isLatest && canAnswer,
            answeredIndex: priorPickIndex(after: message),
            onPick: { quiz, index in
                let letter = String(UnicodeScalar(65 + index)!)
                let option = index < quiz.options.count ? quiz.options[index] : ""
                onQuizPick("I picked \(letter)) \(option)")
            }
        )
    }

    /// Scan the user message FOLLOWING an assistant [Q] for its recorded pick.
    private func priorPickIndex(after message: ChatMessage) -> Int? {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }),
              idx + 1 < messages.count else { return nil }
        let next = messages[idx + 1]
        guard next.role == .user, next.content.hasPrefix("I picked "),
              let letter = next.content.dropFirst(9).first,
              let scalar = letter.unicodeScalars.first,
              (65...68).contains(Int(scalar.value)) else { return nil }
        return Int(scalar.value) - 65
    }

    #if os(iOS)
    @ViewBuilder private var followUpChips: some View {
        followUpChip("Explain more", systemImage: "text.alignleft", action: onExplainMore)
            .accessibilityHint(Self.explainMoreHint(shownSpeaker))
        // "Quiz me" appears once the conversation has enough substance to
        // quiz on (two student turns) — the reading turns into doing.
        if let onQuizMe, Self.studentTurnCount(messages) >= 2 {
            followUpChip("Quiz me", systemImage: "checklist", action: onQuizMe)
                .accessibilityHint("Generates a short quiz from this conversation")
        }
    }
    #endif

    /// The follow-up chip ("Explain more" / "Quiz me") — one shared
    /// style so siblings can't drift.
    private func followUpChip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        threadPill(title, systemImage: systemImage, action: action) {
            Button(action: action) {
                Label(title, systemImage: systemImage)
                    .font(BrandFont.caption)
                    .padding(.vertical, BrandSpacing.sm)
                    .padding(.horizontal, BrandSpacing.md)
                    .foregroundStyle(BrandColor.accentText)
                    // Drawn behind the words, never clipping them: at the largest
                    // text sizes they take several lines.
                    .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: BrandRadius.lg))
                    .overlay(
                        RoundedRectangle(cornerRadius: BrandRadius.lg)
                            .strokeBorder(BrandColor.accentEdge(0.4), lineWidth: 1)
                    )
                    .macHoverHighlight(cornerRadius: BrandRadius.lg)
                    .tapTarget()
            }
        }
        .accessibilityLabel(title)
    }

    /// One of the thread's small buttons: `ThreadPillLabel` on white,
    /// `classic` at night and on the Mac.
    @ViewBuilder
    private func threadPill(_ title: String, systemImage: String, isWaiting: Bool = false,
                            action: @escaping () -> Void, @ViewBuilder classic: () -> some View) -> some View {
        #if os(iOS)
        if look == .white {
            Button(action: action) { ThreadPillLabel(title, systemImage: systemImage, isWaiting: isWaiting) }
                .buttonStyle(BrandPressStyle())
        } else {
            classic()
        }
        #else
        classic()
        #endif
    }

    // MARK: The lesson's interactive (both platforms)

    /// This list in the lesson `id` (the registry says which lessons hold
    /// an interactive: `InteractiveRegistry`).
    func lesson(id: String) -> MessageListView {
        var list = self
        list.lessonID = id
        return list
    }

    /// Where the lesson's interactive sits in this thread, if anywhere. The
    /// Mac reads the parts its strip already split; the iPhone splits them
    /// here, only in a lesson with a card and only until the card has its
    /// place (the index keeps it).
    private var interactivePlacement: LessonInteractivePlacement? {
        guard lessonStyle, let spec = InteractiveRegistry.spec(forLesson: lessonID) else { return nil }
        return interactiveIndex.placement(spec: spec, messages: messages,
                                          crisisReplies: crisisIndex.guardedReplies(in: messages)) { message in
            #if os(macOS)
            nightParts.sections(for: message)
            #else
            LessonParts.sections(of: message.content, isStreaming: message.status == .streaming)
            #endif
        }
    }

    #if DEBUG
    /// The interactive (or its map) to the top of the reading area, as the
    /// Mac strip's jump does (shots only). On the iPhone also: `context`
    /// (the card's top under the end of the text before it), `step2`,
    /// `step3`, `openings`, `sentence`, `panel` (the map), and `after` (the
    /// card's end, with what follows it).
    private func scrollToInteractive(_ target: String, proxy: ScrollViewProxy) {
        scroll.policy.partJumped()
        #if os(macOS)
        proxy.scrollTo(target == "map" ? NightInteractiveCard.mapScrollID : NightInteractiveCard.scrollID,
                       anchor: .top)
        #else
        switch target {
        case "map": proxy.scrollTo(LessonTokenizerCard.mapScrollID, anchor: .top)
        case "context": proxy.scrollTo(LessonTokenizerCard.topEdgeScrollID, anchor: UnitPoint(x: 0.5, y: 0.45))
        case "step2": proxy.scrollTo(LessonTokenizerCard.stepScrollID(2), anchor: .top)
        case "step3": proxy.scrollTo(LessonTokenizerCard.stepScrollID(3), anchor: .top)
        case "after": proxy.scrollTo(LessonTokenizerCard.bottomEdgeScrollID, anchor: UnitPoint(x: 0.5, y: 0.45))
        case "openings": proxy.scrollTo(LessonTokenizerCard.openingsScrollID, anchor: .top)
        case "sentence": proxy.scrollTo(LessonTokenizerCard.sentenceScrollID, anchor: .top)
        case "panel": proxy.scrollTo(LessonTokenizerCard.panelScrollID, anchor: .top)
        default: proxy.scrollTo(LessonTokenizerCard.scrollID, anchor: .top)
        }
        #endif
    }
    #endif

    #if os(macOS)
    // MARK: Night Studio (Mac)

    /// This list with the free chat's Night options.
    func nightChat(yourTurn: Bool, merc: MercMascotState) -> MessageListView {
        var list = self
        list.nightYourTurn = yourTurn
        list.mercMood = merc.mood
        list.mercActivity = merc.activity
        return list
    }

    /// This list with the lesson's Night options.
    func nightLesson(complete: Bool) -> MessageListView {
        var list = self
        list.nightLessonComplete = complete
        return list
    }

    /// The replies the crisis guard draws plainly (the thread's first crisis
    /// reply and every reply after it).
    private var nightCrisisReplies: Set<UUID> { crisisIndex.guardedReplies(in: messages) }

    /// The replies "Merc · AI tutor" heads: the thread's first, and each whose
    /// speaker isn't the one before's (help lines after Luna are Merc's).
    private var nightLabelled: Set<UUID> { Self.nightLabelled(in: messages) }
    static func nightLabelled(in messages: [ChatMessage]) -> Set<UUID> {
        let replies = messages.filter { $0.role == .assistant }
        return Set(replies.indices.filter { $0 == 0 || replies[$0].nightSpeaker != replies[$0 - 1].nightSpeaker }
            .map { replies[$0].id })
    }

    /// A lesson whose part strip shows: the thread fades under it.
    private var nightFadesTop: Bool { lessonStyle && !nightPlan.parts.isEmpty }

    /// The lesson thread's parts so far (empty in free chat).
    private var nightPlan: NightPartPlan {
        lessonStyle ? nightParts.plan(for: messages) : NightPartPlan()
    }

    /// A part mark moved (a scroll, a layout): maybe the strip's "now
    /// reading" changed.
    private func nightPartMarkMoved(_ number: Int, minY: CGFloat) {
        nightMarks.positions[number] = minY
        let geometry = scroll.policy.geometry
        let current = nightMarks.current(partCount: nightPlan.parts.count, viewportHeight: geometry.viewportHeight,
                                         atBottom: geometry.isAtBottom && geometry.contentHeight > geometry.viewportHeight)
        if current != nightCurrentPart { nightCurrentPart = current }
    }

    /// The strip's jump: part `number`'s mark to the top of the reading area
    /// (part 1: the lesson's start). It stops following a streaming reply,
    /// as a scroll of the student's own would.
    private func nightJump(toPart number: Int, proxy: ScrollViewProxy) {
        let target: AnyHashable
        if number > 1 {
            target = NightPartMark.scrollID(number)
        } else if hasCoachRow {
            target = Self.coachID
        } else if let first = messages.first(where: { $0.role == .assistant }) {
            target = first.id
        } else {
            return
        }
        scroll.policy.partJumped()
        nightCurrentPart = number
        if reduceMotion || Night.debugReduceMotion {
            proxy.scrollTo(target, anchor: .top)
        } else {
            withAnimation(Night.Motion.layout) { proxy.scrollTo(target, anchor: .top) }
        }
    }
    #endif

    /// Show the Explain More footer only when:
    ///   - we're not in a failure state (retry footer takes priority),
    ///   - we're idle (not mid-stream — otherwise tapping queues a
    ///     send while another is in flight, which `send()` already
    ///     no-ops but the affordance reads as broken),
    ///   - the last message is a non-empty assistant turn.
    private var shouldShowExplainMore: Bool {
        Self.offersExplainMore(phase: phase, messages: messages)
    }

    /// The rule for `shouldShowExplainMore`, shared with the Mac's toolbar
    /// button and menu command.
    static func offersExplainMore(phase: ChatViewModel.Phase, messages: [ChatMessage]) -> Bool {
        guard case .idle = phase else { return false }
        guard let last = messages.last else { return false }
        guard last.role == .assistant, !last.needsSupport else { return false }
        guard !last.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        // A live "Merc asks" card carries its own "Show steps" and
        // "Explain simply"; the footer comes back once it's folded or done.
        // The card may be drawn under a follow-up (`CoachCardPlacement`).
        if last.coach?.isLive == true { return false }
        if let owner = CoachCardPlacement.hosts(in: messages)[last.id], owner != last.id,
           messages.first(where: { $0.id == owner })?.coach?.isLive == true { return false }
        return true
    }

    /// The Quiz-me chip's count of the student's own turns: card replies
    /// don't count (Spec R2).
    static func studentTurnCount(_ messages: [ChatMessage]) -> Int {
        messages.filter { $0.role == .user && !$0.isCoachReply }.count
    }
}
