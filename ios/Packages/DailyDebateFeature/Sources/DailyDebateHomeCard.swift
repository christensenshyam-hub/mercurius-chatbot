import SwiftUI
import DesignSystem
import NetworkingKit

/// Home's compact Daily Debate card, under the brand row and separate from
/// `HomeNotice` (it is not one of Home's one-time offers). Unplayed: #N, the
/// teaser and Play. Started: the tiles so far and Resume. Played: tiles,
/// score and the countdown. Hidden while the server says off.
public struct DailyDebateHomeCard: View {
    private let center: DailyDebateCenter
    private let onOpen: (DailyDebateTarget) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.brandLook) private var look

    public init(center: DailyDebateCenter, onOpen: @escaping (DailyDebateTarget) -> Void) {
        self.center = center
        self.onOpen = onOpen
    }

    public var body: some View {
        let card = center.card
        if card.isVisible {
            #if os(iOS)
            if look == .white {
                inPlace(whiteCard(card)).brandTheme(.mars)
            } else {
                inPlace(classicCard(card))
            }
            #else
            inPlace(classicCard(card))
            #endif
        }
    }

    private func inPlace(_ content: some View) -> some View {
        content
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("dailyDebate.card")
            .onAppear { center.cardVisibilityChanged(true) }
            .onDisappear { center.cardVisibilityChanged(false) }
    }

    private func classicCard(_ card: DailyDebateCard) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            content(card)
            if card.isOffline {
                Text(DailyDebateCopy.offline)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(BrandSpacing.md)
        .frame(maxWidth: 420, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                .fill(BrandColor.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg, style: .continuous)
                        .strokeBorder(isButton(card) ? BrandColor.controlEdge : BrandColor.border, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func content(_ card: DailyDebateCard) -> some View {
        switch card.content {
        case .hidden:
            EmptyView()
        case .loading:
            HStack(spacing: BrandSpacing.sm) {
                ProgressView()
                Text(DailyDebateCopy.loading)
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
        case .unplayed(let number, let teaser, let rematch):
            row(eyebrow: eyebrow(number, rematch: rematch)) {
                Text(teaser)
                    .font(BrandFont.roundedBodyEmphasized)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            } action: {
                actionButton(DailyDebateCopy.play, enabled: card.canPlay, id: "dailyDebate.play") { onOpen(.today) }
            }
        case .finishEarlier(let open, let todayNumber):
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                row(eyebrow: DailyDebateCopy.numbered(open.puzzleNumber)) {
                    VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                        DebateTileRow(open.tiles.kinds, size: 18, spacing: 4)
                        Text(DailyDebateCopy.finishEarlierDetail)
                            .font(BrandFont.caption)
                            .foregroundStyle(BrandColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } action: {
                    actionButton(DailyDebateCopy.finish(open.puzzleNumber), enabled: card.canPlay,
                                 id: "dailyDebate.finish") {
                        onOpen(.earlier(puzzleNumber: open.puzzleNumber, side: open.side))
                    }
                }
                if let todayNumber {
                    BrandButton(DailyDebateCopy.playToday(todayNumber), style: .ghost, isEnabled: card.canPlay) {
                        onOpen(.todayOverEarlier)
                    }
                    .accessibilityIdentifier("dailyDebate.playToday")
                }
            }
        case .inProgress(let number, let tiles):
            row(eyebrow: DailyDebateCopy.numbered(number)) {
                DebateTileRow(tiles.kinds, size: 22, spacing: 5)
            } action: {
                actionButton(DailyDebateCopy.resume, enabled: card.canPlay, id: "dailyDebate.resume") { onOpen(.today) }
            }
        case .played(let number, let tiles, let score, _):
            Button { onOpen(.today) } label: {
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    eyebrowText(DailyDebateCopy.numbered(number))
                    stacking(spacing: BrandSpacing.sm) {
                        DebateTileRow(tiles.kinds, size: 22, spacing: 5)
                        Text(DailyDebateCopy.score(score))
                            .font(BrandFont.roundedHeadline)
                            .foregroundStyle(BrandColor.text)
                            .accessibilityLabel(DailyDebateCopy.scoreSpoken(score))
                    }
                    DailyDebateCountdownText(center: center)
                        .font(BrandFont.roundedCaption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(DailyDebateCopy.resultHint)
            .accessibilityIdentifier("dailyDebate.result")
        case .resting(let message):
            line(icon: "moon.zzz", text: message)
        case .restarting:
            stacking(spacing: BrandSpacing.sm) {
                line(icon: "arrow.clockwise", text: DailyDebateCopy.restarting)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                retryButton
            }
        case .comeBackTomorrow(let number):
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                eyebrowText(DailyDebateCopy.numbered(number))
                line(icon: "clock", text: DailyDebateCopy.comeBackTomorrow)
            }
        case .failed:
            stacking(spacing: BrandSpacing.sm) {
                line(icon: "exclamationmark.triangle", text: DailyDebateCopy.loadFailed)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                retryButton
            }
        }
    }

    #if os(iOS)
    // MARK: - On white

    /// Mars's soft red. Once played the card is one button, so it gets a
    /// control's edge instead.
    private func whiteCard(_ card: DailyDebateCard) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            whiteContent(card)
            if card.isOffline {
                Text(DailyDebateCopy.offline)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(isButton(card) ? 0 : 14)
        .frame(maxWidth: 420, alignment: .leading)
        .byLook(!isButton(card)) { $0.quietCard() } classic: { $0 }
    }

    @ViewBuilder
    private func whiteContent(_ card: DailyDebateCard) -> some View {
        switch card.content {
        case .hidden:
            EmptyView()
        case .loading:
            HStack(spacing: BrandSpacing.sm) {
                ProgressView()
                whiteWords(DailyDebateCopy.loading)
            }
            .accessibilityElement(children: .combine)
        case .unplayed(let number, let teaser, let rematch):
            whiteRow(eyebrow: eyebrow(number, rematch: rematch)) {
                whiteWords(teaser, weight: .medium)
            } action: {
                pill(DailyDebateCopy.play, enabled: card.canPlay, id: "dailyDebate.play") { onOpen(.today) }
            }
        case .finishEarlier(let open, let todayNumber):
            whiteRow(eyebrow: DailyDebateCopy.numbered(open.puzzleNumber)) {
                DebateTileRow(open.tiles.kinds, size: 18, spacing: 4)
                Text(DailyDebateCopy.finishEarlierDetail)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } action: {
                pill(DailyDebateCopy.finish(open.puzzleNumber), enabled: card.canPlay, id: "dailyDebate.finish") {
                    onOpen(.earlier(puzzleNumber: open.puzzleNumber, side: open.side))
                }
            }
            if let todayNumber {
                pill(DailyDebateCopy.playToday(todayNumber), isPrimary: false, enabled: card.canPlay,
                     id: "dailyDebate.playToday") { onOpen(.todayOverEarlier) }
                    .frame(maxWidth: .infinity)
            }
        case .inProgress(let number, let tiles):
            whiteRow(eyebrow: DailyDebateCopy.numbered(number)) {
                DebateTileRow(tiles.kinds, size: 22, spacing: 5)
            } action: {
                pill(DailyDebateCopy.resume, enabled: card.canPlay, id: "dailyDebate.resume") { onOpen(.today) }
            }
        case .played(let number, let tiles, let score, _):
            Button { onOpen(.today) } label: { whitePlayed(number, tiles, score) }
                .buttonStyle(BrandPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint(DailyDebateCopy.resultHint)
                .accessibilityIdentifier("dailyDebate.result")
        case .resting(let message):
            whiteLine(icon: "moon.zzz", text: message)
        case .restarting:
            whiteRetry(icon: "arrow.clockwise", text: DailyDebateCopy.restarting)
        case .comeBackTomorrow(let number):
            whiteRow(eyebrow: DailyDebateCopy.numbered(number)) {
                whiteWords(DailyDebateCopy.comeBackTomorrow)
            } action: { EmptyView() }
        case .failed:
            whiteRetry(icon: "exclamationmark.triangle", text: DailyDebateCopy.loadFailed)
        }
    }

    private func whitePlayed(_ number: Int, _ tiles: [DailyDebateTile], _ score: Int) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            Label(DailyDebateCopy.numbered(number), systemImage: "quote.bubble.fill")
                .whiteEyebrow()
                .labelStyle(.titleAndIcon)
                .accessibilityAddTraits(.isHeader)
            stacking(spacing: BrandSpacing.sm) {
                DebateTileRow(tiles.kinds, size: 22, spacing: 5)
                Text(DailyDebateCopy.score(score))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(BrandColor.text)
                    .accessibilityLabel(DailyDebateCopy.scoreSpoken(score))
            }
            DailyDebateCountdownText(center: center)
                .font(BrandFont.caption)
                .foregroundStyle(BrandColor.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlSurface(radius: BrandRadius.card)
        .contentShape(RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous))
    }

    /// Mars, what there is to play, and the button. One over the other and
    /// without him at accessibility sizes.
    private func whiteRow<Words: View, Action: View>(eyebrow: String, @ViewBuilder words: () -> Words,
                                                     @ViewBuilder action: () -> Action) -> some View {
        stacking(spacing: BrandSpacing.md) {
            if !dynamicTypeSize.isAccessibilitySize {
                CastView(.mars, .ready, visible: 58, isOver: true)
                    .frame(width: 40)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(eyebrow).whiteEyebrow().accessibilityAddTraits(.isHeader)
                words()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
    }

    private func whiteWords(_ text: String, weight: Font.Weight = .regular) -> some View {
        Text(text)
            .whiteSmall(weight)
            .foregroundStyle(BrandColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func whiteLine(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            Image(systemName: icon)
                .whiteSmall()
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
            whiteWords(text)
        }
    }

    private func whiteRetry(icon: String, text: String) -> some View {
        stacking(spacing: BrandSpacing.sm) {
            whiteLine(icon: icon, text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
            pill(DailyDebateCopy.tryAgain, isPrimary: false, enabled: true, id: "dailyDebate.retry") {
                Task { await center.refresh() }
            }
        }
    }

    /// Small, inside 44 points to tap; a full button at accessibility sizes.
    @ViewBuilder
    private func pill(_ title: String, isPrimary: Bool = true, enabled: Bool, id: String,
                      action: @escaping () -> Void) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            BrandButton(title, style: isPrimary ? .primary : .secondary, isEnabled: enabled, action: action)
                .accessibilityIdentifier(id)
        } else {
            Button(action: action) {
                Text(title)
                    .whiteSmall(.semibold)
                    .lineLimit(1)
                    .foregroundStyle(!enabled ? BrandColor.textSecondary : isPrimary ? BrandColor.onAccent : BrandColor.text)
                    .padding(.horizontal, BrandSpacing.lg)
                    .padding(.vertical, 9)
                    .background(!enabled ? BrandColor.surfaceElevated : isPrimary ? BrandColor.accent : BrandColor.surface,
                                in: Capsule())
                    .overlay(Capsule().strokeBorder(!enabled ? .clear : isPrimary ? BrandColor.accentButtonEdge : BrandColor.controlEdge,
                                                    lineWidth: 1))
                    .tapTarget()
            }
            .buttonStyle(BrandPressStyle())
            .disabled(!enabled)
            .fixedSize()
            .accessibilityIdentifier(id)
        }
    }
    #endif

    // MARK: - Pieces

    /// Once played, the whole card opens the result.
    private func isButton(_ card: DailyDebateCard) -> Bool {
        if case .played = card.content { return true }
        return false
    }

    private func eyebrow(_ number: Int, rematch: Bool) -> String {
        DailyDebateCopy.eyebrow(number, rematch: rematch)
    }

    /// Side by side, or stacked at accessibility sizes (a 375 pt phone has
    /// about 300 pt inside the card).
    private func stacking<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        return layout(content)
    }

    private func eyebrowText(_ text: String) -> some View {
        Label(text, systemImage: "quote.bubble.fill")
            .font(BrandFont.roundedCaption)
            .foregroundStyle(BrandColor.accentText)
            .labelStyle(.titleAndIcon)
            .accessibilityAddTraits(.isHeader)
    }

    /// Eyebrow + body beside the action; stacked at accessibility sizes.
    private func row<Body: View, Action: View>(eyebrow: String, @ViewBuilder body: () -> Body,
                                               @ViewBuilder action: () -> Action) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BrandSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .center, spacing: BrandSpacing.md))
        return layout {
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                eyebrowText(eyebrow)
                body()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
    }

    private func actionButton(_ title: String, enabled: Bool, id: String,
                              action: @escaping () -> Void) -> some View {
        BrandButton(title, style: .primary, isEnabled: enabled, action: action)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
            .accessibilityIdentifier(id)
    }

    private func line(icon: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: BrandSpacing.sm) {
            Image(systemName: icon)
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
            Text(text)
                .font(BrandFont.roundedCaption)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var retryButton: some View {
        BrandButton(DailyDebateCopy.tryAgain, style: .ghost) {
            Task { await center.refresh() }
        }
        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
        .accessibilityIdentifier("dailyDebate.retry")
    }
}

/// "Next debate in 05:42:10", counted down once a second on the monotonic
/// clock from the server's `nextInSec`.
struct DailyDebateCountdownText: View {
    let center: DailyDebateCenter

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let text = DailyDebateCountdown.line(seconds: center.secondsUntilNext())
            Text(text)
                .monospacedDigit()
                .accessibilityLabel(DailyDebateCountdown.spoken(seconds: center.secondsUntilNext()))
        }
    }
}

/// Countdown wording.
enum DailyDebateCountdown {
    /// "Next debate in 05:42:10"; "at midnight" when unknown.
    static func line(seconds: Int?) -> String {
        guard let seconds else { return DailyDebateCopy.nextDebateSoon }
        return "\(DailyDebateCopy.nextDebate) \(clock(seconds))"
    }

    /// Two digits each, as on the website.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// "Next debate in 5 hours, 42 minutes" for VoiceOver (no ticking seconds).
    static func spoken(seconds: Int?) -> String {
        guard let seconds else { return DailyDebateCopy.nextDebateSoon }
        return "\(DailyDebateCopy.nextDebate) \(time(seconds))"
    }

    static func time(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        var parts: [String] = []
        if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        if minutes > 0 || hours == 0 { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
        return parts.joined(separator: ", ")
    }
}
