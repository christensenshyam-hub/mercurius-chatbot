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

    public init(center: DailyDebateCenter, onOpen: @escaping (DailyDebateTarget) -> Void) {
        self.center = center
        self.onOpen = onOpen
    }

    public var body: some View {
        let card = center.card
        if card.isVisible {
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
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("dailyDebate.card")
            .onAppear { center.cardVisibilityChanged(true) }
            .onDisappear { center.cardVisibilityChanged(false) }
        }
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
