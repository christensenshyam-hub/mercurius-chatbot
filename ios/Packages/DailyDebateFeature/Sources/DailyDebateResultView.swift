import SwiftUI
import DesignSystem
import NetworkingKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The end of a Daily Debate: the five tiles, the score and Mars cheering,
/// the same for every score; then one thing done well, one to try tomorrow,
/// the debate streak, the countdown and three ways to share. No XP row: XP is
/// off, and it could never follow the score.
struct DailyDebateResultView: View {
    let model: DailyDebateGameModel
    let center: DailyDebateCenter
    let page: FaceOffPage
    /// The first look at it: the tiles turn over and the score counts up,
    /// until it is done or a tap ends it.
    @Binding var reveals: Bool
    let onPlayToday: () -> Void
    let onReport: DebateReport

    @State private var picture: (item: DailyDebateShareImage, preview: Image)?
    @State private var pictureFailed = false
    @State private var copied = false
    /// The score as it counts, and whether Mars has seen it.
    @State private var counted = 0.0
    @State private var cheers = false
    /// White: when the stars set off. Nil once they are gone.
    @State private var stars: Date?
    /// The reminder ask (after the first finished debate, once).
    @State private var reminderAsk: DailyDebateReminderAsk?
    @AccessibilityFocusState private var shareFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @FaceOffSettings private var settings

    private var times: DebateReveal { settings.isWhite ? .white : .classic }

    private var attempt: DailyDebateAttempt? { model.attempt }
    private var streak: Int { model.currentStreak ?? center.stats?.currentStreak ?? 0 }
    /// Today's own, so the clock runs to the next one. After an earlier
    /// debate, or past midnight, today's may still be there to play.
    private var isToday: Bool {
        center.today?.puzzle.map { $0.number == model.number } ?? true
    }
    private var canPlayToday: Bool {
        guard let today = center.today else { return false }
        return !isToday && today.canStart && today.attempt == nil
    }

    var body: some View {
        layout
            .simultaneousGesture(TapGesture().onEnded { endReveal() })
            .task { await reveal() }
            .task(id: attempt?.score) { renderPicture() }
            .task(id: attempt?.status) {
                let ask = reminderAsk ?? DailyDebateReminderAsk(center: center)
                reminderAsk = ask
                await ask.decide(complete: attempt?.status == .complete)
            }
            // The ask's buttons go away when it is answered: say what replaced
            // them, or (after "Not now") put VoiceOver on Share.
            .onChange(of: reminderAsk?.phase) { old, phase in
                guard let phase else { return }
                if let line = DailyDebateReminderCard.announcement(for: phase) {
                    AccessibilityNotification.Announcement(line).post()
                } else if phase == .closed, old == .offered {
                    shareFocused = true
                }
            }
    }

    @ViewBuilder
    private var layout: some View {
        #if os(iOS)
        if settings.isWhite { whiteLayout } else { classicLayout }
        #else
        classicLayout
        #endif
    }

    private var classicLayout: some View {
        ScrollView {
            VStack(spacing: 0) {
                FaceOffPlanes(page: page, minHeight: page.isWide ? 400 : 0) {
                    score
                } you: {
                    words
                }
                more
                    .padding(.horizontal, page.margin)
                    .padding(.top, BrandSpacing.lg)
                    .padding(.bottom, BrandSpacing.xxl)
            }
        }
    }

    /// Under the result: the reminder ask, the stats and the debate itself.
    private var more: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Secondary: it comes after the ways to share.
            if let reminderAsk {
                DailyDebateReminderCard(
                    phase: reminderAsk.phase,
                    time: Binding(get: { DailyDebateReminderCard.date(for: reminderAsk.time) },
                                  set: { reminderAsk.time = DailyDebateReminderCard.time(from: $0) }),
                    onAccept: { Task { await reminderAsk.accept() } },
                    onDecline: { reminderAsk.decline() }
                )
                .frame(maxWidth: settings.isWhite ? .infinity : nil)
                .padding(.bottom, BrandSpacing.sm)
            }
            FaceOffDisclosure(title: DailyDebateCopy.stats, id: "dailyDebate.resultStats") {
                DebateFigures(stats: center.stats ?? .empty, isWide: page.isWide)
            }
            if let attempt {
                FaceOffDisclosure(title: DailyDebateCopy.readDebate, id: "dailyDebate.readDebate") {
                    DebateThread(attempt: attempt, opener: model.opener, onReport: onReport)
                        .frame(maxWidth: 640)
                }
            }
        }
    }

    #if os(iOS)
    // MARK: - On white

    private var whiteLayout: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize {
                    WhiteMars(beat: reveals && !cheers ? nil : .finish, visible: WhiteFaceOff.resultMars(page),
                              isOver: !reveals && !cheers)
                        .arrives(reveals ? 0 : nil, y: 30, animation: Self.pop)
                }
                number
                    .arrives(reveals ? 0.45 : nil, y: 0, scale: 0.85, animation: Self.pop)
                    .background { if let stars { ScoreStarsView(began: stars) } }
                    .padding(.top, BrandSpacing.sm)
                tiles
                    .padding(.top, BrandSpacing.md)
                whiteCoaching
                    .padding(.top, BrandSpacing.xl)
                VStack(spacing: BrandSpacing.xs) { when }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, BrandSpacing.lg)
                VStack(spacing: BrandSpacing.sm) {
                    if canPlayToday { playToday }
                    share
                }
                .whiteControl()
                more
                    .padding(.top, BrandSpacing.xl)
            }
            .padding(.horizontal, WhiteFaceOff.margin)
            .padding(.top, BrandSpacing.sm)
            .padding(.bottom, BrandSpacing.xxl)
            .whiteColumn()
        }
    }

    private static let pop = Animation.spring(response: 0.45, dampingFraction: 0.6)

    /// One card, but each part is still its own to read and to report.
    @ViewBuilder
    private var whiteCoaching: some View {
        if attempt?.wellDone != nil || attempt?.tryTomorrow != nil {
            VStack(alignment: .leading, spacing: 14) {
                if let wellDone = attempt?.wellDone {
                    coaching(DailyDebateCopy.didWell, wellDone)
                }
                if let tryTomorrow = attempt?.tryTomorrow {
                    coaching(DailyDebateCopy.tryTomorrow, tryTomorrow).arrives(reveals ? times.tryTomorrow : nil)
                }
            }
            .padding(.vertical, BrandSpacing.lg)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .quietCard()
            // With its words: until then its place is kept, not shown empty.
            .arrives(reveals ? times.didWell : nil)
        }
    }
    #endif

    // MARK: - Mars's half

    private var score: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(model.number.map(DailyDebateCopy.numbered) ?? DailyDebateCopy.name)
                .debateEyebrow()
                .foregroundStyle(FaceOff.marsInk3)
                .fixedSize(horizontal: false, vertical: true)
            tiles
            if page.isWide { Spacer(minLength: 0) }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: BrandSpacing.lg) {
                    number.padding(.bottom, BrandSpacing.sm)
                    Spacer(minLength: 0)
                    mars
                }
                VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                    number
                    mars.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.top, page.isWide ? 0 : BrandSpacing.xs)
        }
        .padding(.top, page.isWide ? 0 : BrandSpacing.lg)
        .padding(.bottom, page.isWide ? 0 : BrandSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tiles: some View {
        let kinds = (attempt?.tiles ?? []).kinds
        let room = (page.width - 2 * page.margin - 32) / 5
        let size: CGFloat = settings.isWhite ? WhiteFaceOff.resultTile
            : page.isWide ? (page.width < 1100 ? 60 : 72) : min(max(44, (page.width - 64) / 5), 60, room)
        return HStack(spacing: settings.isWhite ? WhiteFaceOff.tileGap : page.isWide ? 10 : 8) {
            ForEach(Array(kinds.enumerated()), id: \.offset) { index, kind in
                BoardTile(number: index + 1, kind: kind, size: size,
                          landsAfter: reveals ? times.tile(index) : nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DebateTileRow.spokenRow(kinds))
    }

    private var numberSize: CGFloat {
        let base: CGFloat = settings.isWhite ? 76
            : page.isWide ? (page.width < 1100 ? 96 : 136)
            : page.width < 375 ? 72 : min(max(80, page.width * 0.25), 136)
        return min(base * scale, page.width * 0.38)
    }

    @ViewBuilder
    private var number: some View {
        if let score = attempt?.score {
            ScoreText(value: reveals ? counted : Double(score), final: score, isOver: settings.isWhite && !reveals, size: numberSize)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DailyDebateCopy.scoreSpoken(score))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("dailyDebate.score")
        }
    }

    private var mars: some View {
        MarsFigure(beat: reveals && !cheers ? nil : .finish,
                   slot: page.isWide ? (page.width < 1100 ? 128 : 172) : page.width < 375 ? 88 : 104,
                   isOver: !reveals && !cheers)
    }

    // MARK: - The student's half

    private var words: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.lg) {
            if let wellDone = attempt?.wellDone {
                coaching(DailyDebateCopy.didWell, wellDone).arrives(reveals ? times.didWell : nil)
            }
            if let tryTomorrow = attempt?.tryTomorrow {
                coaching(DailyDebateCopy.tryTomorrow, tryTomorrow).arrives(reveals ? times.tryTomorrow : nil)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: BrandSpacing.xl) { when.lineLimit(1) }
                VStack(alignment: .leading, spacing: BrandSpacing.xxs) { when }
            }
            .padding(.top, BrandSpacing.xs)
            if canPlayToday { playToday }
            share.frame(maxWidth: 416)
        }
        .padding(.top, page.isWide ? 0 : BrandSpacing.md)
        .padding(.bottom, page.isWide ? 0 : BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playToday: some View {
        Button(DailyDebateCopy.playTodays, action: onPlayToday)
            .buttonStyle(FaceOffButtonStyle(.outline, fills: settings.isWhite || page.width < 600))
            .faceOffFocusRing(Capsule())
            .accessibilityIdentifier("dailyDebate.playToday")
    }

    private func coaching(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
            Text(title)
                .byLook(settings.isWhite) {
                    $0.brandType(.hostName).foregroundStyle(BrandColor.accentText)
                } classic: {
                    $0.debateSmall(.semibold).foregroundStyle(FaceOff.ink2)
                }
            Text(text)
                .byLook(settings.isWhite) {
                    $0.brandType(.answer).foregroundStyle(BrandColor.text)
                } classic: {
                    $0.debateSerif(page.isWide ? 28 : 22, .semibold, relativeTo: .title2).foregroundStyle(FaceOff.ink)
                }
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .reportMenu { onReport(DailyDebateReportable(text), $0) }
        .accessibilityElement(children: .combine)
        .reportActions { onReport(DailyDebateReportable(text), $0) }
    }

    /// The streak, and the time to the next debate.
    @ViewBuilder
    private var when: some View {
        Text(DailyDebateCopy.debateStreak(streak))
            .debateSmall(.semibold)
            .foregroundStyle(streak > 0 ? (settings.isWhite ? BrandColor.rewardInk(.streak) : FaceOff.gold) : settings.colors.ink2)
        if isToday {
            DebateClock(center: center) { time, spoken in
                Group {
                    if let time {
                        Text("\(DailyDebateCopy.nextDebate) ").foregroundStyle(settings.colors.ink2)
                            + Text(time).fontWeight(.semibold).foregroundStyle(settings.colors.ink)
                    } else {
                        Text(DailyDebateCopy.nextDebateSoon).foregroundStyle(settings.colors.ink2)
                    }
                }
                .debateSmall()
                .monospacedDigit()
                .accessibilityLabel(time == nil ? DailyDebateCopy.nextDebateSoon : "\(DailyDebateCopy.nextDebate) \(spoken)")
            }
        }
    }

    // MARK: - Sharing

    @ViewBuilder
    private var share: some View {
        if let text = model.shareText {
            let pair = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: BrandSpacing.sm)) : AnyLayout(HStackLayout(spacing: BrandSpacing.sm))
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                ShareLink(item: text) { Text(DailyDebateCopy.share) }
                    .buttonStyle(FaceOffButtonStyle(.primary))
                    .faceOffFocusRing(Capsule())
                    .simultaneousGesture(TapGesture().onEnded { model.noteShared() })
                    .accessibilityIdentifier("dailyDebate.share")
                    .accessibilityFocused($shareFocused)
                pair {
                    Button(DailyDebateCopy.copy) { copy(text) }
                        .buttonStyle(FaceOffButtonStyle(.outline))
                        .faceOffFocusRing(Capsule())
                        .accessibilityIdentifier("dailyDebate.copy")
                    pictureLink
                }
                if copied || pictureFailed {
                    Text(copied ? DailyDebateCopy.copied : DailyDebateCopy.shareImageFailed)
                        .debateText()
                        .foregroundStyle(settings.colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, BrandSpacing.xs)
                }
            }
        }
    }

    private var pictureLink: some View {
        Group {
            if let picture, let number = model.number, let score = attempt?.score {
                ShareLink(item: picture.item,
                          preview: SharePreview(DailyDebateCopy.shareImageTitle(number: number, score: score),
                                                image: picture.preview)) {
                    Text(DailyDebateCopy.shareImage)
                }
                .simultaneousGesture(TapGesture().onEnded { model.noteShared() })
            } else {
                Button(DailyDebateCopy.shareImage) {}.disabled(true)
            }
        }
        .buttonStyle(FaceOffButtonStyle(.outline))
        .faceOffFocusRing(Capsule())
        .accessibilityIdentifier("dailyDebate.shareImage")
    }

    private func renderPicture() {
        guard let number = model.number, let attempt, attempt.status == .complete, let score = attempt.score else {
            return
        }
        picture = DailyDebateShareCard(number: number, tiles: attempt.tiles, score: score, streak: streak)
            .renderShareable()
        pictureFailed = picture == nil
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        model.noteShared()
        copied = true
        AccessibilityNotification.Announcement(DailyDebateCopy.copied).post()
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    // MARK: - The first look

    private func reveal() async {
        guard reveals, let score = attempt?.score else { return }
        let times = times
        withAnimation(.easeOut(duration: times.countLength).delay(times.count)) { counted = Double(score) }
        #if os(iOS)
        if settings.isWhite, !ProcessInfo.processInfo.isLowPowerModeEnabled { stars = .now }
        #endif
        try? await Task.sleep(for: .seconds(times.cheers))
        guard reveals else { return }
        cheers = true
        try? await Task.sleep(for: .seconds(times.end - times.cheers))
        endReveal()
    }

    private func endReveal() {
        guard reveals else { return }
        cheers = true
        reveals = false
        stars = nil
    }
}

/// "73/100", counting. It keeps the last number's width as it goes.
private struct ScoreText: View, Animatable {
    var value: Double
    let final: Int
    /// Counted, whatever is still on its way (`Arrival`).
    let isOver: Bool
    let size: CGFloat
    @FaceOffSettings private var settings

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: settings.isWhite ? BrandSpacing.xxs : 0) {
            Text("\(final)").hidden()
                .overlay(alignment: .trailing) { Text("\(isOver ? final : Int(value.rounded()))").fixedSize() }
                .font(.system(size: size, weight: settings.isWhite ? .medium : .bold, design: settings.isWhite ? .default : .serif))
                .monospacedDigit()
                .tracking(settings.isWhite ? -0.05 * size : 0)
                .foregroundStyle(settings.colors.ink)
            Text(DailyDebateCopy.scoreOf)
                .font(settings.isWhite ? .system(size: size * 34 / 76)
                    : .system(size: size * 0.34, weight: .semibold, design: .serif).italic())
                .foregroundStyle(settings.isWhite ? BrandColor.textSecondary : FaceOff.marsWarm)
        }
        .fixedSize()
    }
}
