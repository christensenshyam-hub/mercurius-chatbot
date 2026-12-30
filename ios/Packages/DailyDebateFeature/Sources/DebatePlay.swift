import SwiftUI
import DesignSystem
import NetworkingKit

/// Five rounds. The board stays at the top; under it are Mars's last point
/// and the student's box, and under those the rounds before. Only the turn
/// being played is on the two halves.
struct DebatePlay: View {
    @Bindable var model: DailyDebateGameModel
    let page: FaceOffPage
    /// The keyboard covers part of the page: Mars leaves his half to his
    /// words, and his head goes up to the board.
    let isKeyboardUp: Bool
    /// "Start the debate" was pressed on this screen, not resumed.
    let hasJustStarted: Bool
    let onSeeResult: () -> Void
    let onReport: DebateReport
    /// What VoiceOver is told; the tests listen here.
    var say: (AttributedString) -> Void = { AccessibilityNotification.Announcement($0).post() }

    @FocusState private var isWriting: Bool
    /// Where VoiceOver goes when the part it was on leaves the page.
    @AccessibilityFocusState private var spot: Spot?
    @State private var moving: Task<Void, Never>?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FaceOffSettings private var settings

    /// The start, and the round, whose motion is over.
    @State private var hasEntered = false
    @State private var landedRound: Int?
    /// The round Mars has begun to react to, a beat after its tile lands.
    @State private var reactedRound: Int?
    /// The rounds played when the student began to write: he listens.
    @State private var heardAt: Int?
    /// The rounds played when help lines came up: he keeps still until the
    /// debate has gone on.
    @State private var quietAt: Int?
    /// What he has finished doing, so moving him doesn't start it again.
    @State private var playedBeat: DebateBeat?
    /// Mars's half keeps its height while an argument is out.
    @State private var turnHeight: CGFloat = 0
    /// Where the sent argument and the tiles are, for its way to its tile.
    @State private var sentFrame = CGRect.zero
    @State private var tileFrames: [Int: CGRect] = [:]
    @State private var ghost: CGRect?

    private var roundsPlayed: Int { model.attempt?.rounds.last?.round ?? 0 }
    private var isEntering: Bool {
        hasJustStarted && !hasEntered && roundsPlayed == 0 && !model.isSending && !settings.reduceMotion
    }
    private var isLanding: Bool {
        guard let round = model.revealedRound, !settings.reduceMotion, !isQuiet else { return false }
        return round != landedRound
    }
    private var isQuiet: Bool { model.crisisMessage != nil || (quietAt == roundsPlayed && !model.isSending) }

    /// What Mars does now: the last real event says so.
    private var beat: DebateBeat {
        if isQuiet { return .calm }
        if model.isSending { return .working }
        if heardAt == roundsPlayed { return .listening }
        guard let last = model.attempt?.rounds.last else { return .speaking }
        if isLanding, reactedRound != last.round { return .working }
        switch last.tile {
        case .green: return .green
        case .yellow: return .yellow
        case .gray: return .gray
        }
    }

    /// He has done this already: the debate was resumed, or he has moved.
    private var isBeatOver: Bool {
        playedBeat == beat || (!hasJustStarted && model.revealedRound == nil && heardAt == nil && !model.isSending)
    }

    /// Mars whole beside his words; else his head is on the board.
    private var standsOnFloor: Bool {
        if page.isWide { return true }
        return page.width >= 360 && page.height >= 560 && !isKeyboardUp && !dynamicTypeSize.isAccessibilitySize && !isQuiet
    }
    private var isBoardPinned: Bool {
        !dynamicTypeSize.isAccessibilitySize && page.height >= 450 && !(isKeyboardUp && page.height < 560)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(Place.top)
                    if !isBoardPinned { board }
                    FaceOffPlanes(page: page, drop: 18, minHeight: page.isWide ? 372 : leastHeight,
                                  verticalPadding: 36) {
                        them.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            if !model.isSending { turnHeight = $0 }
                        }
                    } you: {
                        you
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in followBox(proxy) }
                            .id(Place.form)
                    }
                    if let attempt = model.attempt {
                        EarlierRounds(attempt: attempt, opener: model.opener,
                                      landing: settings.isWhite && isLanding ? roundsPlayed : nil, onReport: onReport)
                            .padding(.horizontal, settings.isWhite ? WhiteFaceOff.margin : page.margin)
                            .padding(.vertical, BrandSpacing.lg)
                    }
                }
                #if os(iOS)
                // A round's words are longer than the dots were, so Mars has a
                // new place on the page: he goes there while the argument is
                // on its way to its tile.
                .animation(settings.isWhite && !model.isSending ? settings.animation(.easeInOut(duration: 0.3)) : nil,
                           value: model.isSending)
                .frame(maxWidth: settings.isWhite ? WhiteFaceOff.column : nil)
                .frame(maxWidth: settings.isWhite ? .infinity : nil)
                #endif
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                if isBoardPinned { board }
            }
            .overlay(alignment: .topLeading) { flyingArgument }
            .coordinateSpace(.named("debate"))
            // The first tap ends what is still on its way in.
            .simultaneousGesture(TapGesture().onEnded { endMotion() })
            .onChange(of: isKeyboardUp) { _, isUp in
                if isUp { scroll(proxy, to: .form, anchor: .bottom) }
            }
            .onChange(of: model.draft) { followBox(proxy) }
            .onChange(of: model.revealedRound) { _, round in
                guard let round else { return }
                scroll(proxy, to: .top, anchor: .top)
                land(round)
            }
            .onChange(of: model.isSending) { _, sending in
                if sending { scroll(proxy, to: .top, anchor: .top) }
                #if os(macOS)
                // The box was away while Mars scored the round: the keyboard
                // goes back to it for the next one.
                if !sending { isWriting = true }
                #endif
            }
        }
        .onChange(of: model.draft) { _, draft in if isWriting, !draft.isEmpty { heardAt = roundsPlayed } }
        .onChange(of: model.draftLength) { old, new in
            guard isWriting, let line = DailyDebateCopy.limitAnnouncement(from: old, to: new, of: model.maxChars)
            else { return }
            announce(line)
        }
        .onChange(of: model.crisisMessage != nil) { _, shows in if shows { quietAt = roundsPlayed } }
        // VoiceOver: Send and the box leave the page with the argument, so it
        // goes to what took their place.
        .onChange(of: model.isSending) { _, sending in
            if sending { move(to: .thinking, saying: DailyDebateCopy.thinking) }
        }
        .onChange(of: model.isSlow) { _, slow in if slow { announce(DailyDebateCopy.slow) } }
        // It is empty while a round is out, so this comes once the box is back.
        .onChange(of: trouble) { _, trouble in
            guard let trouble else { return }
            #if os(macOS)
            // The box takes the keyboard back, and VoiceOver with it.
            announce(trouble)
            #else
            move(to: .trouble, saying: trouble)
            #endif
        }
        .task(id: beat) {
            let beat = beat
            guard beat != .working else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { playedBeat = beat }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            hasEntered = true
        }
        #if os(macOS)
        .onAppear { isWriting = true }
        #endif
    }

    private enum Place { case top, form }
    private enum Spot { case thinking, verdict, trouble, result }

    // MARK: - The board

    private var board: some View {
        DebateBoard(
            topic: model.puzzle?.title, side: model.studentSide ?? .for, tiles: model.tiles,
            round: isLanding ? nil : model.nextRound, page: page,
            head: standsOnFloor ? nil : DebateBoard.Head(beat: beat, isOver: isBeatOver),
            motion: isEntering ? .entering : isLanding ? .landing(roundsPlayed) : .still,
            onTile: { tileFrames[$0] = $1 })
    }

    // MARK: - Mars's half

    /// On a phone his half has room over his head before the first verdict,
    /// so nothing moves down when it comes.
    private var leastHeight: CGFloat {
        // The white board is taller: its tiles are.
        let room = standsOnFloor ? min(page.height - (settings.isWhite ? 470 : 436), 352) : 0
        return max(room, model.isSending || isLanding ? turnHeight : 0)
    }

    private var slot: CGFloat {
        if page.isWide { return page.width < 1100 ? 128 : 200 }
        return page.width >= 600 ? 150 : 100
    }

    @ViewBuilder
    private var them: some View {
        #if os(iOS)
        if settings.isWhite { whiteThem } else { classicThem }
        #else
        classicThem
        #endif
    }

    #if os(iOS)
    /// His part of the page: what the round got, then him beside his words.
    private var whiteThem: some View {
        let last = model.isSending ? nil : model.attempt?.rounds.last
        let visible = WhiteFaceOff.roundMars(page)
        return VStack(alignment: .leading, spacing: BrandSpacing.md) {
            verdict(last)
            if standsOnFloor {
                HStack(alignment: .bottom, spacing: BrandSpacing.md) {
                    WhiteMars(beat: beat, visible: visible, isOver: isBeatOver)
                        .arrives(isEntering ? 0 : nil, x: -24, y: 0)
                    line(last)
                        .frame(maxWidth: .infinity, minHeight: visible, alignment: .topLeading)
                }
            } else {
                line(last)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, BrandSpacing.md)
        .padding(.bottom, BrandSpacing.xl)
    }
    #endif

    @ViewBuilder
    private var classicThem: some View {
        let last = model.isSending ? nil : model.attempt?.rounds.last
        let figure = MarsFigure(beat: beat, slot: slot, isOver: isBeatOver)
            .arrives(isEntering ? 0 : nil, x: -24, y: 0)
        Group {
            if page.isWide {
                HStack(alignment: .bottom, spacing: BrandSpacing.xl) {
                    figure
                    VStack(alignment: .leading, spacing: BrandSpacing.lg) {
                        verdict(last)
                        line(last)
                    }
                    .frame(maxWidth: .infinity, minHeight: 312, alignment: .topLeading)
                }
            } else if standsOnFloor {
                VStack(alignment: .leading, spacing: 10) {
                    verdict(last)
                    HStack(alignment: .bottom, spacing: slot > 100 ? 24 : 12) {
                        figure
                        line(last)
                            .frame(maxWidth: .infinity, minHeight: MarsFigure.height(slot: slot), alignment: .topLeading)
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 6)
            } else {
                VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                    verdict(last)
                    line(last)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private func verdict(_ round: DailyDebateRound?) -> some View {
        if let round {
            DebateVerdict(round: round, isOnMars: true, onReport: onReport)
                .accessibilityFocused($spot, equals: .verdict)
                .arrives(isLanding ? 0.62 : nil)
                .id(round.round)
        }
    }

    /// His last point, or that he is thinking.
    @ViewBuilder
    private func line(_ round: DailyDebateRound?) -> some View {
        if model.isSending {
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                ThinkingDots(color: settings.isWhite ? BrandColor.accentText : FaceOff.hex(0xDB4636))
                if model.isSlow {
                    Text(DailyDebateCopy.slow)
                        .debateText()
                        .foregroundStyle(settings.isWhite ? BrandColor.textSecondary : FaceOff.hex(0x3A4266))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .byLook(settings.isWhite) {
                $0.padding(.vertical, BrandSpacing.sm)
            } classic: {
                $0.padding(.horizontal, 14)
                    .padding(.vertical, 16)
                    .background(UnevenRoundedRectangle(topLeadingRadius: page.isWide ? 6 : 20,
                                                       bottomLeadingRadius: page.isWide ? 20 : 6,
                                                       bottomTrailingRadius: 20, topTrailingRadius: 20).fill(.white))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.isSlow ? DailyDebateCopy.slow : DailyDebateCopy.thinking)
            .accessibilityFocused($spot, equals: .thinking)
        } else if let line = round?.answer ?? model.opener.map({ DailyDebateReportable($0) }) {
            MarsBubble(line: line, size: page.isWide ? 18 : 17, pointsUp: page.isWide, onReport: onReport)
                .arrives(isEntering ? 0.46 : isLanding ? 0.86 : nil)
                .id(roundsPlayed)
        }
    }

    // MARK: - The student's half

    private var you: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let trouble {
                Text(trouble)
                    .debateText()
                    .foregroundStyle(settings.colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, BrandSpacing.lg)
                    .padding(.vertical, BrandSpacing.md)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        if settings.isWhite {
                            shape.fill(BrandColor.surfaceElevated)
                        } else {
                            shape.fill(FaceOff.night).strokeBorder(FaceOff.lineStrong, lineWidth: 2)
                        }
                    }
                    .padding(.bottom, BrandSpacing.lg)
                    .accessibilityIdentifier("dailyDebate.notice")
                    .accessibilityFocused($spot, equals: .trouble)
            }
            if let sent = model.pendingArgument ?? (model.isOpen ? nil : model.attempt?.rounds.last?.argument) {
                DebateBubble(speaker: .student, text: sent, size: page.isWide ? 18 : 17)
                    .byLook(settings.isWhite) {
                        $0.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("debate")) } action: { sentFrame = $0 }
                            .frame(maxWidth: WhiteFaceOff.bubble(page), alignment: .trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            // Its copy flies to the tile: it doesn't stay behind.
                            .transition(.identity)
                    } classic: {
                        $0.frame(maxWidth: .infinity, alignment: .leading)
                            .background(FaceOff.blue, in: DebateBubble.student)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("debate")) } action: { sentFrame = $0 }
                    }
            } else if let round = model.nextRound {
                form(round)
            }
            if model.attempt?.status == .complete {
                Button(DailyDebateCopy.seeResult, action: onSeeResult)
                    .buttonStyle(FaceOffButtonStyle(.primary, fills: page.width < 600))
                    .faceOffFocusRing(Capsule())
                    .macDefaultAction()
                    .padding(.top, BrandSpacing.lg)
                    // On white it is there to press from the start.
                    .arrives(isLanding ? (settings.isWhite ? 0.26 : 1.2) : nil, y: 0, scale: 0.9)
                    .accessibilityIdentifier("dailyDebate.seeScore")
                    .accessibilityFocused($spot, equals: .result)
            }
        }
        .padding(.top, page.isWide ? 0 : 6)
        .padding(.bottom, page.isWide ? 0 : isKeyboardUp ? BrandSpacing.xs : BrandSpacing.lg)
    }

    /// Why the last argument didn't go through, or can't.
    private var trouble: String? {
        if model.isSending { return nil }
        return model.notice
            ?? model.sendError.map { DailyDebateCopy.roundError(model.failure, fallback: $0) }
    }

    private func form(_ round: Int) -> some View {
        // Nothing more can be written: the box is empty, and off.
        let used = model.inputLocked ? 0 : model.draftLength
        // The largest text needs the counter's room for its longest word.
        let layout = settings.isWhite && dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: BrandSpacing.md))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(DailyDebateCopy.composerLabel(round))
                    .debateSmall(settings.isWhite ? .medium : .semibold)
                    .foregroundStyle(settings.colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                // Counted as the server counts (code points), so an emoji
                // with a skin tone shows as the 2 it costs.
                let isNearLimit = DailyDebateCopy.isNearLimit(used, of: model.maxChars)
                Text(DailyDebateCopy.counter(used, of: model.maxChars))
                    .debateSmall(settings.isWhite && isNearLimit ? .semibold : .regular)
                    .monospacedDigit()
                    .foregroundStyle(isNearLimit ? settings.colors.gold : settings.colors.ink3)
                    .fixedSize()
                    .accessibilityLabel(DailyDebateCopy.counterSpoken(used, of: model.maxChars))
            }
            box(round)
            Text(hint)
                .byLook(settings.isWhite) { $0.font(BrandFont.caption) } classic: { $0.debateSmall() }
                .foregroundStyle(settings.colors.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }

    private var hint: String {
        #if os(macOS)
        "\(DailyDebateCopy.composerHint) \(DailyDebateCopy.macComposerKeys)"
        #else
        DailyDebateCopy.composerHint
        #endif
    }

    @ViewBuilder
    private func box(_ round: Int) -> some View {
        #if os(iOS)
        if settings.isWhite { whiteBox(round) } else { classicBox(round) }
        #else
        classicBox(round)
        #endif
    }

    #if os(iOS)
    /// The chat's composer: a white field with its edge, and a round Send
    /// beside it.
    private func whiteBox(_ round: Int) -> some View {
        let field = RoundedRectangle(cornerRadius: BrandRadius.xl, style: .continuous)
        return HStack(alignment: .bottom, spacing: BrandSpacing.sm) {
            TextField("", text: model.inputLocked ? .constant("") : $model.draft, axis: .vertical)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...3 : 1...5)
                .brandType(.answer)
                .foregroundStyle(BrandColor.text)
                .tint(BrandColor.accentText)
                .focused($isWriting)
                .disabled(model.inputLocked)
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .accessibilityLabel(DailyDebateCopy.composerLabel(round))
                .accessibilityHint(DailyDebateCopy.composerHint)
                .accessibilityIdentifier("dailyDebate.composer")
                // It keeps the height it had when the text size changes under it.
                .id(dynamicTypeSize)
                .background(model.inputLocked ? BrandColor.surfaceElevated : BrandColor.surface, in: field)
                .overlay {
                    field.strokeBorder(isWriting ? BrandColor.accentText : BrandColor.controlEdge, lineWidth: isWriting ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
                .contentShape(field)
                .onTapGesture { if !model.inputLocked { isWriting = true } }
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(model.canSend ? BrandColor.onAccent : BrandColor.textSecondary)
                    .frame(width: 44, height: 44)
                    .background(model.canSend ? BrandColor.accent : BrandColor.surfaceElevated, in: Circle())
            }
            .buttonStyle(BrandPressStyle())
            .disabled(!model.canSend)
            .padding(.bottom, BrandSpacing.xxs)
            .accessibilityLabel(DailyDebateCopy.send)
            .accessibilityHint(DailyDebateCopy.sendHint)
            .accessibilityIdentifier("dailyDebate.send")
        }
    }
    #endif

    /// The box is the student's own bubble: the sent line keeps its place.
    private func classicBox(_ round: Int) -> some View {
        let isBig = page.isWide
        let layout = isBig ? AnyLayout(VStackLayout(alignment: .trailing, spacing: BrandSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
        return layout {
            TextField("", text: model.inputLocked ? .constant("") : $model.draft, axis: .vertical)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...3 : 1...(isBig ? 8 : 5))
                .debateText(isBig ? 18 : 17, .medium)
                .foregroundStyle(.white)
                .tint(.white)
                .focused($isWriting)
                #if os(macOS)
                .textFieldStyle(.plain)
                // Return sends, as in the chat and a lesson (Option-Return is
                // the field's own line break).
                .onSubmit { send() }
                #endif
                .disabled(model.inputLocked)
                .padding(.leading, 14)
                .padding(.trailing, isBig ? 14 : 0)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: isBig ? 100 : page.width >= 600 ? 112 : 70, alignment: .topLeading)
                .accessibilityLabel(DailyDebateCopy.composerLabel(round))
                .accessibilityHint(DailyDebateCopy.composerHint)
                .accessibilityIdentifier("dailyDebate.composer")
            Button(action: send) {
                Group {
                    if isBig {
                        Text(DailyDebateCopy.send).debateText(17, .semibold).padding(.horizontal, 20)
                    } else {
                        Image(systemName: "arrow.up").font(.system(size: 19, weight: .semibold))
                    }
                }
                .foregroundStyle(model.canSend ? FaceOff.bluePressed : .white.opacity(0.8))
                .frame(minWidth: 44, minHeight: 44)
                .background(Capsule().fill(.white.opacity(model.canSend ? 1 : 0.22)))
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend)
            .padding(.trailing, 8)
            .padding(.bottom, 8)
            .accessibilityLabel(DailyDebateCopy.send)
            .accessibilityHint(DailyDebateCopy.sendHint)
            .accessibilityIdentifier("dailyDebate.send")
        }
        .background(FaceOff.blue, in: DebateBubble.student)
        .contentShape(Rectangle())
        .onTapGesture { if !model.inputLocked { isWriting = true } }
        .overlay {
            if isWriting {
                DebateBubble.student.inset(by: -4.5).stroke(FaceOff.periwinkle, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
    }

    private func send() {
        guard model.canSend else { return }
        #if os(iOS)
        isWriting = false
        #endif
        Task { await model.send() }
    }

    // MARK: - A tile lands

    /// The sent argument shrinks into its tile, the tile turns over, Mars
    /// reacts, then he answers: a second and a half, once.
    private func land(_ round: Int) {
        guard let row = model.attempt?.rounds.last(where: { $0.round == round }) else { return }
        let isFinished = model.attempt?.status == .complete
        let news = DailyDebateCopy.roundScoredAnnouncement(
            round: round, tile: DebateTilePalette.spokenName(row.tile.kind), reason: row.reason, finished: isFinished)
        if isFinished {
            announce(news, isUrgent: true)
            move(to: .result, after: isLanding ? 1.3 : 0.1)
        } else {
            #if os(macOS)
            // The box takes the keyboard back, and VoiceOver with it.
            announce(news, isUrgent: true)
            #else
            move(to: .verdict, saying: news, after: isLanding ? 0.7 : 0.1)
            #endif
        }
        guard isLanding else {
            landedRound = round
            return
        }
        if let tile = tileFrames[round], sentFrame.height > 0, model.isOpen {
            ghost = sentFrame
            withAnimation(.easeIn(duration: 0.32)) { ghost = tile.insetBy(dx: 6, dy: 6) }
        }
        Task {
            try? await Task.sleep(for: .seconds(0.34))
            ghost = nil
            try? await Task.sleep(for: .seconds(0.08))
            reactedRound = round
            try? await Task.sleep(for: .seconds(1.1))
            landedRound = round
        }
    }

    private func endMotion() {
        hasEntered = true
        guard isLanding else { return }
        (landedRound, reactedRound, ghost) = (model.revealedRound, model.revealedRound, nil)
    }

    @ViewBuilder
    private var flyingArgument: some View {
        if let ghost {
            // On white it takes the tile's corners on the way.
            RoundedRectangle(cornerRadius: settings.isWhite ? min(ghost.width, ghost.height) * 0.24 : 10, style: .continuous)
                .fill(settings.isWhite ? BrandColor.accentSoft : FaceOff.blue)
                .frame(width: ghost.width, height: ghost.height)
                .offset(x: ghost.minX, y: ghost.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Helpers

    private func scroll(_ proxy: ScrollViewProxy, to place: Place, anchor: UnitPoint) {
        withAnimation(settings.animation(.easeOut(duration: 0.25))) { proxy.scrollTo(place, anchor: anchor) }
    }

    /// With the keyboard up the box stays over it as it grows, and while the
    /// student types.
    private func followBox(_ proxy: ScrollViewProxy) {
        if isKeyboardUp, isWriting { scroll(proxy, to: .form, anchor: .bottom) }
    }

    /// `isUrgent`: it is said to its end, though VoiceOver moves meanwhile.
    private func announce(_ line: String, isUrgent: Bool = false) {
        var line = AttributedString(line)
        if isUrgent { line.accessibilitySpeechAnnouncementPriority = .high }
        say(line)
    }

    /// VoiceOver goes to `place`, which reads itself out. `line` is only
    /// announced if it didn't get there.
    private func move(to place: Spot, saying line: String? = nil, after delay: Double = 0.1) {
        moving?.cancel()
        moving = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            spot = place
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled, spot != place, let line { announce(line) }
        }
    }
}
