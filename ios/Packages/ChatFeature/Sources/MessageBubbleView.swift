import SwiftUI
import DesignSystem
import MarkdownUI
import NetworkingKit
import LessonInteractives

/// A single message. The student's words are plain text in a bubble; Merc's
/// replies render markdown: in a lesson in a bubble, in the free chat on the
/// page itself, full width, under a small line with his face and name.
struct MessageBubbleView: View {
    /// `MercLine`'s height, for the flag beside it.
    @ScaledMetric(relativeTo: .footnote) private var lineSize: CGFloat = MercStageSize.badge.target
    let message: ChatMessage
    /// Invoked when the user long-presses an assistant message and picks a
    /// reason under "Report response" (App Store Guideline 1.2).
    var onReport: (ReportReason) -> Void = { _ in }
    /// A flag beside a finished reply, with the same reasons (the menu under
    /// a long press can't be seen).
    var showsReport = false
    /// Lesson screen styling: a white/elevated bubble with a soft shadow, a
    /// "Merc" presence line, and the tinted check-question callout. Defaults off
    /// so the free Chat tab keeps its standard bubble.
    var lessonStyle: Bool = false
    /// In the free chat, a small line above each reply says it is Merc's, with
    /// his face. Off in lessonStyle (the lesson has its own coach card).
    var showAvatar: Bool = false
    /// The chat's Merc, on the one reply he stands over (`MercSlot`). Nil:
    /// a small still face.
    var merc: MercMotion? = nil
    /// The chat has a card he can stand in instead.
    var mercHasCard = false
    /// Nothing of the student's is right above this reply: room over its line
    /// for Merc to stand in, whether he is there or not.
    var keepsMercRoom = false
    /// One of the newest turns: Merc flies round it, never over it.
    var isNearMerc = false
    /// Invoked when the user taps the lesson check-question callout — the host
    /// focuses the input bar so "tap the question, keyboard opens". Nil (the
    /// default) renders the callout as a plain card, exactly as before.
    var onCheckTap: (() -> Void)? = nil
    /// blocks_v1 quiz interaction. Nil (the default) renders any [Q] block
    /// inert — snapshots and free chat unaffected.
    var quizInteraction: QuizInteraction? = nil
    /// The lesson's interactive (`LessonInteractiveAnchor`): where this
    /// reply holds it, nil for every other reply (the default draws exactly
    /// as before). On the iPhone the bubble is then drawn in two around the
    /// card (`LessonInteractiveSplit`).
    var interactiveAfter: LessonInteractivePosition? = nil
    /// Which card that is, and whether it opens spoiled. The list passes the
    /// placement's; the default is Lesson 1.1's, the one card there was
    /// before the registry.
    var interactiveCard: LessonInteractiveCardRef = .tokenizer
    /// While this reply waits for its first word, how far its waiting line
    /// has moved on (`ChatViewModel.replyWait`, via
    /// `ReplyWait.stage(for:pending:)`). `.thinking` for every other bubble.
    /// Part of the bubble's equality, so the line moves even though the list
    /// skips unchanged bubbles.
    var replyWait: ReplyWait = .thinking

    /// How a [Q] block behaves in THIS bubble.
    struct QuizInteraction {
        /// Taps live only on the latest assistant message while idle.
        let isEnabled: Bool
        /// Prior pick for inert re-renders (from the next user message's
        /// "I picked X)" prefix); nil if unanswered.
        let answeredIndex: Int?
        /// Fires after local grading renders; host auto-sends the pick.
        let onPick: (QuizBlock, Int) -> Void
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look
    /// Basics lessons offer Copy on Merc's replies on the iPhone too.
    @Environment(\.lessonOffersCopy) private var lessonOffersCopy

    /// The reply's body size before Dynamic Type. MarkdownUI gets this one:
    /// it scales its theme size for Dynamic Type itself, so the scaled
    /// `bodyFontSize` would scale the reply twice.
    /// On the Mac it is the ramp's body size, the same as the student's own
    /// text (`BrandFont.body`).
    #if os(macOS)
    static let replyBaseSize: CGFloat = MacTypeRamp.body
    #else
    static let replyBaseSize: CGFloat = 17
    #endif

    /// The body size scaled for the student's Dynamic Type setting (relative
    /// to `.body`), for what's drawn with fixed-size fonts outside MarkdownUI:
    /// the key-idea and example cards, the check question, the quiz card and
    /// the list markers.
    @ScaledMetric(relativeTo: .body) private var bodyFontSize: CGFloat = MessageBubbleView.replyBaseSize

    /// Cap on a lesson bubble's text measure. Uncapped lines run ~60+ characters
    /// on wider phones, which reads slower than the ~45-55 character measure
    /// typography guidance targets at 17pt.
    private static var assistantMeasureCap: CGFloat {
        #if os(macOS)
        // The Mac's reading column is wider than a phone; the line stays
        // within a comfortable measure there too.
        MacLayout.replyMeasure
        #else
        340
        #endif
    }

    /// Which of the reply's blocks a row draws: all of them, or (around
    /// Lesson 1.1's interactive) the half before the card or the half after.
    private enum Segment: Equatable {
        case whole
        case head([MessageBlock])
        case tail([MessageBlock])

        var isTail: Bool { if case .tail = self { return true } else { return false } }
        var isHead: Bool { if case .head = self { return true } else { return false } }
    }

    var body: some View {
        #if os(iOS)
        if message.role == .assistant, lessonStyle, let at = interactiveAfter,
           let halves = LessonInteractiveSplit.halves(of: message.content, at: at) {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                row(.head(halves.head))
                if interactiveCard.id == .tokenizer {
                    LessonTokenizerCard()
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(.horizontal, BrandSpacing.lg)
                        .id(LessonTokenizerCard.scrollID)
                        #if DEBUG
                        // The card's edges, for the shots' `context` and
                        // `after` jumps.
                        .overlay(alignment: .top) {
                            Color.clear.frame(height: 1).id(LessonTokenizerCard.topEdgeScrollID)
                        }
                        .overlay(alignment: .bottom) {
                            Color.clear.frame(height: 1).id(LessonTokenizerCard.bottomEdgeScrollID)
                        }
                        #endif
                } else {
                    LessonInteractiveCardView(card: interactiveCard)
                        .frame(maxWidth: 560, alignment: .leading)
                        .padding(.horizontal, BrandSpacing.lg)
                        .lessonInteractiveScrollMarks()
                }
                if !halves.tail.isEmpty || Self.hasStatusLine(message) {
                    row(.tail(halves.tail))
                }
            }
        } else {
            row(.whole)
        }
        #else
        row(.whole)
        #endif
    }

    /// A failed or cut-off reply's line under it.
    private static func hasStatusLine(_ message: ChatMessage) -> Bool {
        switch message.status {
        case .failed, .interrupted: return true
        case .idle, .streaming: return false
        }
    }

    private func row(_ segment: Segment) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if message.role == .user { Spacer(minLength: 48) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: BrandSpacing.xs) {
                if message.role == .user, let preview = message.image?.preview {
                    Image(preview, scale: 1, label: Text("Attached photo"))
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.lg))
                        .overlay(
                            RoundedRectangle(cornerRadius: BrandRadius.lg)
                                .stroke(BrandColor.border, lineWidth: 1)
                        )
                        .accessibilityLabel("Attached photo")
                        .mercKeepsClear(when: isNearMerc)
                }
                if shouldShowAvatar { mercLine }
                if message.role == .assistant && lessonStyle && !isEmptyTyping && !isEmptyFailure
                    && !segment.isTail {
                    presenceLine
                }
                // Skip an empty text bubble for an image-only user message,
                // and for a reply that failed before any text arrived — the
                // error line alone says what happened (AUD-29).
                if Self.drawsBubble(message), Self.drawsBlocks(segment) {
                    bubble(segment)
                        .mercKeepsClear(when: isNearMerc)
                }
                if !segment.isHead {
                    if case .failed(let reason) = message.status, message.role == .assistant {
                        failureLabel(reason)
                    }
                    if message.status == .interrupted, message.role == .assistant {
                        interruptedLabel
                    }
                }
            }

            if message.role == .assistant { Spacer(minLength: lessonStyle ? 48 : 0) }
        }
        .padding(.top, roomOverTurn(segment))
        .padding(.horizontal, BrandSpacing.lg)
        // A settled lesson reply is a container: each paragraph run, card and
        // [Q] option is its own stop, and the options stay real buttons.
        // Everything else (the student's turns, free chat, a reply still
        // streaming or one that never arrived) reads as one element (AUD-23).
        .accessibilityElement(children: Self.readsAsBlocks(message, lessonStyle: lessonStyle) ? .contain : .combine)
        .accessibilityLabel(Self.readsAsBlocks(message, lessonStyle: lessonStyle)
                            ? Text(segment.isTail ? "Merc's reply, continued" : "Merc's reply")
                            : accessibilityLabel)
        // Outside the reply's one spoken element, which would swallow its tap.
        // A lesson bubble has an empty margin right of it. Free chat's words
        // run to the right margin, so there it sits on Merc's own line.
        .overlay(alignment: lessonStyle ? .bottomTrailing : .topTrailing) {
            if offersFlag, !segment.isHead {
                ReportFlag(onReport: onReport)
                    .offset(y: lessonStyle ? 0 : mercRoom - (ReportFlag.height - MercLine.faceSize(lineSize)) / 2)
            }
        }
    }

    /// White free chat: a turn starts with the student's words, a little
    /// further from the reply over them than a reply is from its question. In
    /// a lesson it is Merc's words that the page opens on, and his name needs
    /// some air under the header.
    private func roomOverTurn(_ segment: Segment) -> CGFloat {
        guard look == .white else { return 0 }
        let opensHere = lessonStyle ? message.role == .assistant && !segment.isTail : message.role == .user
        return opensHere ? BrandSpacing.sm : 0
    }

    private var offersFlag: Bool { showsReport && Self.offersReport(message) }

    /// Whether there is a whole or cut-off reply to report.
    static func offersReport(_ message: ChatMessage) -> Bool {
        guard message.role == .assistant,
              !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if case .streaming = message.status { return false }
        return true
    }

    /// A half around Lesson 1.1's interactive with no blocks (the card
    /// closes the reply) draws no bubble, only its status line.
    private static func drawsBlocks(_ segment: Segment) -> Bool {
        if case .tail(let blocks) = segment { return !blocks.isEmpty }
        return true
    }

    /// Whether VoiceOver walks this bubble block by block. A 170-210-word
    /// lesson turn used to be one swipe stop with its quiz buttons folded in.
    static func readsAsBlocks(_ message: ChatMessage, lessonStyle: Bool) -> Bool {
        guard lessonStyle, message.role == .assistant else { return false }
        if case .streaming = message.status { return false }
        return !isEmptyFailure(message)
    }

    // MARK: - Avatar

    /// Merc's line over a free-chat reply; a reply that never arrived has
    /// only its error line.
    private var shouldShowAvatar: Bool {
        showAvatar && message.role == .assistant && !lessonStyle && !isEmptyFailure
    }

    /// Above the reply, never beside it: the words keep the whole width.
    private var mercLine: some View {
        MercLine(speaker: message.speaker, merc: merc, hasCard: mercHasCard).padding(.top, mercRoom)
    }

    private var mercRoom: CGFloat { keepsMercRoom ? MercStageSize.overReply(message.speaker, isWhite: look == .white) : 0 }

    // MARK: - Pieces

    @ViewBuilder
    private func bubble(_ segment: Segment) -> some View {
        switch message.role {
        case .user:
            userBubble
        case .assistant:
            if lessonStyle { lessonAssistantBubble(segment) } else { assistantBubble }
        }
    }

    private var isStreaming: Bool {
        if case .streaming = message.status { return true }
        return false
    }

    /// Whether this is the empty assistant placeholder shown mid-stream.
    private var isEmptyTyping: Bool {
        if message.content.isEmpty, case .streaming = message.status { return true }
        return false
    }

    /// A reply that failed before any text arrived: nothing to draw but the
    /// error line.
    private var isEmptyFailure: Bool { Self.isEmptyFailure(message) }

    static func isEmptyFailure(_ message: ChatMessage) -> Bool {
        guard message.role == .assistant, case .failed = message.status else { return false }
        return message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the message draws a text bubble: never an empty one for an
    /// image-only user turn, nor for a reply that failed before any text.
    static func drawsBubble(_ message: ChatMessage) -> Bool {
        message.role == .assistant ? !isEmptyFailure(message) : !message.content.isEmpty
    }

    /// "● Merc" sender line above the lesson bubble (green dot + soft ring).
    /// On white the name alone, in his colour.
    @ViewBuilder private var presenceLine: some View {
        if look == .white {
            Text("Merc")
                .brandType(.hostName)
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
        } else {
            HStack(spacing: 7) {
                Circle()
                    .fill(BrandColor.success)
                    .frame(width: 7, height: 7)
                    .background(Circle().fill(BrandColor.successWash(0.18)).frame(width: 13, height: 13))
                Text("Merc")
                    .font(.system(size: 11.5, weight: .heavy, design: .playful))
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .padding(.leading, 4)
            .accessibilityHidden(true)
        }
    }

    /// The lesson bubble: white/elevated surface, soft shadow, 8/24 corners, and
    /// a tinted italic callout around any `[CHECK]…[/CHECK]` question.
    private func lessonAssistantBubble(_ segment: Segment) -> some View {
        Group {
            if isEmptyTyping {
                typingIndicator
            } else {
                // blocks_v1: tokenize into prose + native blocks. A plain
                // reply yields one .prose block and renders exactly as before;
                // [CHECK] spans keep their callout; [KEY]/[EX]/[Q] become
                // cards. Partial markers are withheld by the parser. Around
                // Lesson 1.1's interactive, one half's blocks.
                let blocks: [MessageBlock] = {
                    switch segment {
                    // Beside the help card, words only: no quiz, no callout.
                    case .whole: return message.needsSupport
                        ? [.prose(BlockParser.plainText(message.content))] : BlockParser.parse(message.content)
                    case .head(let half), .tail(let half): return half
                    }
                }()
                VStack(alignment: .leading, spacing: look == .white ? BrandSpacing.lg : BrandSpacing.sm) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                        blockView(block, isOpen: isStreaming && index == blocks.count - 1)
                    }
                }
            }
        }
        // On white his words stand on the page, at the margin, as in Ask: the
        // fill is the page's own.
        .padding(.vertical, look == .white ? BrandSpacing.xs : BrandSpacing.md)
        .padding(.horizontal, look == .white ? 0 : BrandSpacing.lg)
        .frame(maxWidth: Self.assistantMeasureCap, alignment: .leading)
        .background(BrandColor.surface, in: lessonAssistantShape)
        // No shadow on the iPhone: it is dark only, and Night Studio casts
        // none in dark (SPEC.md §2.6). The Mac keeps its own.
        #if os(macOS)
        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
        #endif
        .contextMenu {
            #if os(macOS)
            if !message.content.isEmpty {
                copyMenuItem
            }
            #else
            // Basics: Copy first, Report after it (App Store 1.2 keeps it).
            if lessonOffersCopy, !message.content.isEmpty {
                Button("Copy", systemImage: "doc.on.doc") {
                    LessonPasteboard.copy(NotationText.display(BlockParser.plainText(message.content)))
                }
            }
            #endif
            if !message.content.isEmpty {
                reportMenu
            }
        }
    }

    #if os(macOS)
    /// Copy, first in a message's right-click menu on the Mac.
    private var copyMenuItem: some View {
        Button("Copy", systemImage: "doc.on.doc") {
            MacPasteboard.copy(MacMessageCopy.text(for: message))
        }
    }
    #endif

    /// "Report response" as a submenu of reasons, so a report always carries
    /// why. Each reason is tagged `report.<rawValue>` for UI tests.
    private var reportMenu: some View {
        Menu("Report response", systemImage: "flag") {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(reason.title) { onReport(reason) }
                    .accessibilityIdentifier("report.\(reason.rawValue)")
            }
        }
    }

    private func lessonMarkdown(_ text: String) -> some View {
        Markdown(text)
            .replyMarkdownStyling(
                baseSize: Self.replyBaseSize,
                scaledSize: bodyFontSize,
                codeBlockBackground: BrandColor.surfaceElevated
            )
    }

    /// Render one parsed block of a lesson reply. Each is one VoiceOver stop
    /// carrying the report actions, since the long-press menu belongs to the
    /// bubble, which VoiceOver now walks into rather than lands on.
    /// `isOpen`: the reply's last block, still being written.
    @ViewBuilder
    private func blockView(_ block: MessageBlock, isOpen: Bool) -> some View {
        switch block {
        case .prose(let text):
            // Defensive re-strip: stray tokens the parser normalized away.
            lessonMarkdown(NotationText.reply(Self.stripCheckTokens(text), streaming: isOpen))
                .accessibilityElement(children: .combine)
                .speaksNotation(inBlock: Self.stripCheckTokens(text), isFinished: !isStreaming)
                .modifier(ReportActions(enabled: !message.content.isEmpty, onReport: onReport))
        case .check(let question):
            calloutCard(question)
                .modifier(ReportActions(enabled: !message.content.isEmpty, onReport: onReport))
        case .key(let text):
            KeyIdeaCard(text: text, bodySize: bodyFontSize,
                        font: replyFont(size: bodyFontSize, weight: .regular))
                .modifier(ReportActions(enabled: !message.content.isEmpty, onReport: onReport))
        case .example(let text):
            ExampleCard(text: text, bodySize: bodyFontSize,
                        font: replyFont(size: bodyFontSize, weight: .regular))
                .modifier(ReportActions(enabled: !message.content.isEmpty, onReport: onReport))
        case .quiz(let quiz):
            if quiz.isComplete && !quiz.isWellFormed {
                // Malformed degradation: worst case is exactly the pre-blocks
                // UX — the interior as an open-ended callout question.
                calloutCard(([quiz.stem] + quiz.options).filter { !$0.isEmpty }.joined(separator: " "))
            } else {
                CheckQuizCard(
                    quiz: quiz,
                    bodySize: bodyFontSize,
                    stemFont: replyFont(size: bodyFontSize, weight: .semibold),
                    isEnabled: quiz.isWellFormed && quizInteraction?.isEnabled == true,
                    answeredIndex: quizInteraction?.answeredIndex,
                    onSelect: { index in quizInteraction?.onPick(quiz, index) }
                )
            }
        }
    }

    /// The check-question callout — the one thing the student must ACT on, so
    /// it renders at full body size (it was 12.5pt, the
    /// quietest element in the bubble) with a leading glyph, and taps through
    /// to focus the input bar when the host wires `onCheckTap`.
    @ViewBuilder
    private func calloutCard(_ text: String) -> some View {
        if let onCheckTap {
            Button(action: onCheckTap) { calloutContent(text) }
                .pressStyle(on: look)
                .accessibilityLabel("Question: \(InlineMarkdown.spoken(text))")
                .accessibilityHint("Double-tap to answer")
        } else {
            calloutContent(text)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Question: \(InlineMarkdown.spoken(text))")
        }
    }

    private func calloutContent(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            Image(systemName: "questionmark.bubble.fill")
                .font(.system(size: bodyFontSize * 0.9, weight: .semibold))
                .foregroundStyle(BrandColor.accentText)
                .accessibilityHidden(true)
            Text(InlineMarkdown.attributed(text))
                .font(replyFont(size: bodyFontSize, weight: .semibold))
                .lineSpacing(bodyFontSize * ReplyMarkdownStyling.lineSpacingEm)
                .foregroundStyle(look == .white ? BrandColor.text : BrandColor.accentText)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 13)
        .padding(.horizontal, look == .white ? BrandSpacing.lg : 14)
        .modifier(CalloutSurface(isTappable: onCheckTap != nil))
    }

    /// The reply's own face (the system's) at an explicit size and weight,
    /// already scaled for Dynamic Type (`bodyFontSize`).
    private func replyFont(size: CGFloat, weight: Font.Weight) -> Font {
        .system(size: size, weight: weight)
    }

    /// Splits a lesson reply into the text before a `[CHECK]…[/CHECK]` block, the
    /// check question, and any text after. Handles a still-streaming (unclosed)
    /// `[CHECK]` gracefully so the marker never flashes as literal text.
    static func splitCheck(_ s: String) -> (before: String, check: String?, after: String) {
        guard let open = s.range(of: "[CHECK]") else { return (s, nil, "") }
        let before = String(s[..<open.lowerBound])
        let rest = s[open.upperBound...]
        if let close = rest.range(of: "[/CHECK]") {
            let check = String(rest[..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (before, check.isEmpty ? nil : check, String(rest[close.upperBound...]))
        }
        let check = String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        return (before, check.isEmpty ? nil : check, "")
    }

    /// Removes any complete `[CHECK]`/`[/CHECK]` tokens from a rendered segment
    /// (a stray second pair, or markers outside the first block), and holds back
    /// an almost-complete partial still streaming in (waiting on its `]`).
    static func stripCheckTokens(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "[CHECK]", with: "")
                   .replacingOccurrences(of: "[/CHECK]", with: "")
        if out.hasSuffix("[/CHECK") { out = String(out.dropLast(7)) }
        else if out.hasSuffix("[CHECK") { out = String(out.dropLast(6)) }
        return out
    }

    private var lessonAssistantShape: some Shape {
        .rect(topLeadingRadius: 8, bottomLeadingRadius: 24, bottomTrailingRadius: 24, topTrailingRadius: 24)
    }

    @ViewBuilder private var userBubble: some View {
        #if os(iOS)
        if look == .white { whiteUserBubble } else { classicUserBubble }
        #else
        classicUserBubble
        #endif
    }

    private var userWords: some View {
        // The student's words in the same notation as Merc's and History's
        // (docs/r2-fixes/NOTATION.md); what is saved and sent stays as typed.
        Text(NotationText.display(message.content))
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.userBubbleText)
            .padding(.horizontal, BrandSpacing.lg)
    }

    #if os(iOS)
    /// One flat fill, the same corner all round.
    private var whiteUserBubble: some View {
        userWords
            // One line of words is 44 tall.
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(BrandColor.userBubbleTop, in: RoundedRectangle(cornerRadius: BrandRadius.xl, style: .circular))
    }
    #endif

    private var classicUserBubble: some View {
        userWords
            .padding(.vertical, BrandSpacing.md)
            .background(
                LinearGradient(
                    colors: [BrandColor.userBubbleTop, BrandColor.userBubbleBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: userShape
            )
            #if os(macOS)
            .contextMenu { copyMenuItem }
            #endif
    }

    private var assistantBubble: some View {
        Group {
            if message.content.isEmpty, case .streaming = message.status {
                typingIndicator
            } else {
                // Defensive: a lesson-only [CHECK] marker should never reach the
                // free Chat tab, but strip it so it can't surface literally.
                Markdown(NotationText.reply(Self.stripCheckTokens(message.content), streaming: isStreaming))
                    .replyMarkdownStyling(
                        baseSize: Self.replyBaseSize,
                        scaledSize: bodyFontSize,
                        codeBlockBackground: BrandColor.surface
                    )
            }
        }
        // On the page, at the row's own 16 pt margins. Wide screens (iPad)
        // keep a readable line.
        .frame(maxWidth: 560, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            #if os(macOS)
            if !message.content.isEmpty {
                copyMenuItem
            }
            #endif
            if !message.content.isEmpty {
                reportMenu
            }
        }
    }

    /// The branded "Merc is thinking…" loading state. When the face above it is
    /// carrying the live `.aiThinking` pulse, there is just the labeled
    /// text — no redundant second loader. Whenever it isn't (lessons have no
    /// avatar; during the first-exchange coach intro the avatar is deliberately
    /// neutral because the intro Merc is the live one — and that intro can be
    /// scrolled off-screen), the animated dots carry the motion. Either way a
    /// visible label + accessibility text is always present, so the state never
    /// relies on animation alone (and reads under Reduce Motion). A slow first
    /// word moves the line on ("Still thinking…", then "Taking a little longer
    /// than usual…") — `replyWait`, lessons and free chat alike — and a reply
    /// the server holds back says "Merc is writing…".
    private var typingIndicator: some View {
        HStack(spacing: BrandSpacing.sm) {
            if merc == nil {
                TypingDots(animated: !reduceMotion)
            }
            Text(ReplyWait.line(replyWait.text, about: message.speaker))
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ReplyWait.line(replyWait.accessibilityLabel, about: message.speaker))
        .announcesReplyWait(replyWait, by: message.speaker)
    }

    private func failureLabel(_ reason: String) -> some View {
        Label(reason, systemImage: "exclamationmark.circle.fill")
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.errorText)
            .padding(.horizontal, statusInset)
    }

    /// On white the lines under a reply start where its words do.
    private var statusInset: CGFloat { look == .white ? 0 : BrandSpacing.sm }

    /// Under a cut-off reply the student answered anyway: a quiet note, not
    /// an error — the conversation carried on from here.
    private var interruptedLabel: some View {
        Label("Reply cut off here", systemImage: "scissors")
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .padding(.horizontal, statusInset)
    }

    // MARK: - Shapes

    private var userShape: some Shape {
        .rect(
            topLeadingRadius: BrandRadius.xl,
            bottomLeadingRadius: BrandRadius.xl,
            bottomTrailingRadius: BrandRadius.sm,
            topTrailingRadius: BrandRadius.xl
        )
    }

    // MARK: - Accessibility

    private var accessibilityLabel: Text {
        let roleLabel = message.role == .user ? "You said"
            : message.speaker == .merc ? "Mercurius replied" : message.speaker.name
        // A label growing with every delta is noise to VoiceOver, and parsing
        // the whole reply for it on every render is the costliest part of a
        // stream. Before the first word, the waiting line's stage.
        if case .streaming = message.status {
            return Text(ReplyWait.streamingRowLabel(for: message, wait: replyWait, replying: "Mercurius is replying",
                                                    by: message.speaker))
        }
        if isEmptyFailure, case .failed(let reason) = message.status {
            return Text(ReplyWait.line("Merc's reply didn't arrive.", about: message.speaker) + " \(reason)")
        }
        // Speak the reply with questions flagged and never a raw marker — and
        // never the [Q] answer key (plainText drops ANS lines).
        let spoken = message.role == .user
            ? NotationText.spoken(message.content)
            : InlineMarkdown.spokenBlocks(BlockParser.plainText(message.content))
        if message.status == .interrupted {
            return Text("\(roleLabel), cut off: \(spoken)")
        }
        return Text("\(roleLabel): \(spoken)")
    }
}

extension MessageBubbleView: Equatable {
    /// The closures are left out: the hosts build them from stable
    /// references (the model, @State storage, this same message), so equal
    /// inputs draw the same bubble — and whether a host passes `onCheckTap`
    /// never changes for a bubble. Lets a streaming delta or a keystroke skip
    /// every bubble that didn't change.
    nonisolated static func == (lhs: MessageBubbleView, rhs: MessageBubbleView) -> Bool {
        lhs.message == rhs.message
            && lhs.lessonStyle == rhs.lessonStyle
            && lhs.showsReport == rhs.showsReport
            && lhs.showAvatar == rhs.showAvatar
            && lhs.merc === rhs.merc
            && lhs.mercHasCard == rhs.mercHasCard
            && lhs.keepsMercRoom == rhs.keepsMercRoom
            && lhs.isNearMerc == rhs.isNearMerc
            && (lhs.quizInteraction == nil) == (rhs.quizInteraction == nil)
            && lhs.quizInteraction?.isEnabled == rhs.quizInteraction?.isEnabled
            && lhs.quizInteraction?.answeredIndex == rhs.quizInteraction?.answeredIndex
            && lhs.interactiveAfter == rhs.interactiveAfter
            && lhs.interactiveCard == rhs.interactiveCard
            && lhs.replyWait == rhs.replyWait
    }
}

/// On white a question to tap has a control's edge; one to read is a soft
/// card.
private struct CalloutSurface: ViewModifier {
    let isTappable: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look != .white {
            content.background(BrandColor.accentWash(0.10),
                               in: RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous))
        } else if isTappable {
            content.controlSurface()
        } else {
            content.quietCard()
        }
    }
}

// MARK: - Report

/// The quiet flag beside a reply (App Store Guideline 1.2), as on Merc's
/// question card.
struct ReportFlag: View {
    static let label = "Report this answer"
    /// A little over 44, which a row at a fractional height would round under.
    static let height: CGFloat = 46
    var width: CGFloat = 44
    let onReport: (ReportReason) -> Void

    var body: some View {
        Menu {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(reason.title) { onReport(reason) }
                    .accessibilityIdentifier("answer.report.\(reason.rawValue)")
            }
        } label: {
            Image(systemName: "flag")
                // Fixed: the margin it sits in doesn't grow with the text.
                .font(.system(size: 13))
                .foregroundStyle(BrandColor.textSecondary)
                .frame(width: width, height: Self.height)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Self.label)
        .accessibilityHint("Tell us this answer is wrong or not OK")
        .accessibilityIdentifier("answer.report")
    }
}

/// "Report response" as VoiceOver actions, one per reason, on each block of
/// a lesson reply (the bubble's long-press menu, for a student who can't
/// long-press a block they're focused on).
private struct ReportActions: ViewModifier {
    let enabled: Bool
    let onReport: (ReportReason) -> Void

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if enabled {
                ForEach(ReportReason.allCases, id: \.self) { reason in
                    Button("Report response: \(reason.title)") { onReport(reason) }
                }
            }
        }
    }
}

// MARK: - Typing dots

private struct TypingDots: View {
    let animated: Bool
    @State private var isOn: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            dot(delay: 0.0)
            dot(delay: 0.15)
            dot(delay: 0.3)
        }
        .frame(width: 40, height: 18)
        .onAppear {
            guard animated else { return }
            isOn = true
        }
        // Re-arm after a lazy-container scroll-out (the repeatForever
        // animation dies with the view; the preserved @State would
        // otherwise freeze the dots at full opacity).
        .onDisappear { isOn = false }
    }

    private func dot(delay: Double) -> some View {
        Circle()
            .fill(BrandColor.accent)
            .frame(width: 6, height: 6)
            .opacity(isOn ? 1 : 0.35)
            .animation(
                animated
                    ? .easeInOut(duration: 0.8)
                        .repeatForever(autoreverses: true)
                        .delay(delay)
                    : .default,
                value: isOn
            )
    }
}

/// The face and name over a reply in the free chat: Merc's, or Mars's in a
/// debate.
struct MercLine: View {
    /// Who said it (`ChatMessage.speaker`).
    var speaker = CastMember.merc
    /// The chat's Merc, when this is where he stands. Nil: a small still face.
    var merc: MercMotion? = nil
    var hasCard = false
    /// The answer waits behind this line: his place in front of it.
    var guards = false

    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = MercStageSize.badge.target
    @Environment(\.brandLook) private var look

    var body: some View {
        HStack(spacing: BrandSpacing.sm) {
            if let merc {
                MercSlot(merc: merc, spot: .home, hasCard: hasCard, guards: guards, speaker: speaker) { face }
            } else {
                // As wide as his place, so the name stays put when he goes.
                face.frame(width: MercStageSize.home(speaker, isWhite: look == .white).width)
            }
            name
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        // His wings are wider than his place: on white they start at the margin.
        .padding(.leading, look == .white ? BrandSpacing.xs : 0)
        .accessibilityHidden(true)
    }

    /// On white, in the speaker's own colour.
    @ViewBuilder private var name: some View {
        if look == .white {
            CastLabel(speaker)
        } else {
            Text(speaker.name)
                .font(BrandFont.caption.weight(.semibold))
                .foregroundStyle(BrandColor.textSecondary)
        }
    }

    /// `.bust` zooms the art onto Merc's face/visor so he's recognizable
    /// this small.
    private var face: some View {
        CastBadge(speaker, size: Self.faceSize(size))
    }

    static func faceSize(_ scaled: CGFloat) -> CGFloat {
        let range = MercStageSize.badge.range
        return min(max(scaled, range.lowerBound), range.upperBound)
    }
}
