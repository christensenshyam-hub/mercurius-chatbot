#if os(macOS)
import SwiftUI
import DesignSystem
import NetworkingKit

/// Daily Debate's card on the Mac's Today (plan decision 12), in Night
/// Studio: the same states as the iPhone's Home card (`DailyDebateCard`),
/// drawn with Night's eyebrow, lit card and capsule buttons. Hidden while the
/// server says off, exactly when the iPhone's card is.
///
/// Today's hero keeps Return (its Up next button) and the one prominent
/// button: the card's actions are secondary capsules, reached with Tab, or
/// with View ▸ Daily Debate (⌘5), which opens what the card's first action
/// opens (or, while the card offers Try again, reloads: View ▸ Reload Daily
/// Debate).
public struct DailyDebateTodayCard: View {
    private let center: DailyDebateCenter
    private let onOpen: (DailyDebateTarget) -> Void

    public init(center: DailyDebateCenter, onOpen: @escaping (DailyDebateTarget) -> Void) {
        self.center = center
        self.onOpen = onOpen
    }

    public var body: some View {
        if let model = DailyDebateTodayCardModel(center.card) {
            Group {
                if let target = model.opensWholeCard {
                    Button { onOpen(target) } label: { content(model) }
                        .buttonStyle(NightCardButtonStyle())
                        .nightFocusRing(RoundedRectangle(cornerRadius: Night.Radius.card, style: .continuous))
                        .help(DailyDebateCopy.macResultHelp)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(DailyDebateCopy.resultHint)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("dailyDebate.result")
                } else {
                    content(model)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("dailyDebate.card")
                }
            }
            .onAppear { center.cardVisibilityChanged(true) }
            .onDisappear { center.cardVisibilityChanged(false) }
        }
    }

    private func content(_ model: DailyDebateTodayCardModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NightEyebrow(model.eyebrow, systemImage: "quote.bubble")
            bodyView(model.body)
            if let detail = model.detail {
                Text(detail)
                    .nightFont(.callout)
                    .foregroundStyle(Night.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.showsCountdown {
                DailyDebateCountdownText(center: center)
                    .nightFont(.caption)
                    .foregroundStyle(Night.ink3)
            }
            if model.primary != nil || model.secondary != nil || model.offersRetry {
                actions(model)
                    .padding(.top, 2)
            }
            if model.isOffline {
                Text(DailyDebateCopy.offline)
                    .nightFont(.caption)
                    .foregroundStyle(Night.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Night.Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightLit()
    }

    @ViewBuilder
    private func bodyView(_ body: DailyDebateTodayCardModel.Body) -> some View {
        switch body {
        case .loading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(DailyDebateCopy.loading)
                    .nightFont(.callout)
                    .foregroundStyle(Night.ink2)
            }
            .accessibilityElement(children: .combine)
        case .teaser(let teaser):
            Text(NightTypography.curlQuotes(teaser))
                .nightFont(.title2)
                .foregroundStyle(Night.ink)
                .fixedSize(horizontal: false, vertical: true)
        case .tiles(let tiles):
            DebateTileRow(tiles.kinds, size: 22, spacing: 5)
        case .result(let tiles, let score):
            HStack(alignment: .center, spacing: 14) {
                DebateTileRow(tiles.kinds, size: 22, spacing: 5)
                Text(DailyDebateCopy.score(score))
                    .nightFont(.title2)
                    .monospacedDigit()
                    .foregroundStyle(Night.ink)
                    .accessibilityLabel(DailyDebateCopy.scoreSpoken(score))
            }
        case .line(let symbol, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Night.ink3)
                    .accessibilityHidden(true)
                Text(text)
                    .nightFont(.body)
                    .foregroundStyle(Night.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func actions(_ model: DailyDebateTodayCardModel) -> some View {
        HStack(spacing: 16) {
            if let primary = model.primary {
                NightSecondaryButton(primary.title, systemImage: "arrow.right") { onOpen(primary.target) }
                    .disabled(!primary.isEnabled)
                    .help(primary.help)
                    .accessibilityIdentifier(primary.identifier)
            }
            if let secondary = model.secondary {
                NightTextButton(secondary.title) { onOpen(secondary.target) }
                    .disabled(!secondary.isEnabled)
                    .help(secondary.help)
                    .accessibilityIdentifier(secondary.identifier)
            }
            if model.offersRetry {
                NightTextButton(DailyDebateCopy.tryAgain) {
                    Task { await center.refresh() }
                }
                .help(DailyDebateCopy.macRetryHelp)
                .accessibilityIdentifier("dailyDebate.retry")
            }
        }
    }
}

/// What the Mac's Today card says and does for a card state. A pure function
/// of `DailyDebateCard`, so every state is unit-tested; nil while hidden.
struct DailyDebateTodayCardModel: Equatable {
    enum Body: Equatable {
        case loading
        /// The topic's teaser (unplayed).
        case teaser(String)
        /// The tiles so far (started, or an earlier one left open).
        case tiles([DailyDebateTile])
        /// Tiles and score (played).
        case result(tiles: [DailyDebateTile], score: Int)
        /// One line with its symbol (resting, restarting, tomorrow, failed).
        case line(symbol: String, text: String)
    }

    struct Action: Equatable {
        let title: String
        let target: DailyDebateTarget
        let isEnabled: Bool
        let identifier: String
        /// The tooltip, by what the button opens (Finish #N opens the
        /// earlier debate, not today's).
        let help: String
    }

    let eyebrow: String
    let body: Body
    let detail: String?
    /// Play / Resume / Finish #N.
    let primary: Action?
    /// "Play #N" beside "Finish #M".
    let secondary: Action?
    /// Try again (a failed load, a deploy).
    let offersRetry: Bool
    /// Played: the whole card opens the result.
    let opensWholeCard: DailyDebateTarget?
    let showsCountdown: Bool
    let isOffline: Bool

    init?(_ card: DailyDebateCard) {
        let canPlay = card.canPlay
        var detail: String?
        var primary: Action?
        var secondary: Action?
        var offersRetry = false
        var opensWholeCard: DailyDebateTarget?
        var showsCountdown = false
        let eyebrow: String
        let body: Body
        switch card.content {
        case .hidden:
            return nil
        case .loading:
            eyebrow = DailyDebateCopy.name
            body = .loading
        case .unplayed(let number, let teaser, let rematch):
            eyebrow = DailyDebateCopy.eyebrow(number, rematch: rematch)
            body = .teaser(teaser)
            primary = Action(title: DailyDebateCopy.play, target: .today, isEnabled: canPlay,
                             identifier: "dailyDebate.play", help: DailyDebateCopy.macOpenTodayHelp)
        case .finishEarlier(let open, let todayNumber):
            eyebrow = DailyDebateCopy.numbered(open.puzzleNumber)
            body = .tiles(open.tiles)
            detail = DailyDebateCopy.finishEarlierDetail
            primary = Action(title: DailyDebateCopy.finish(open.puzzleNumber),
                             target: .earlier(puzzleNumber: open.puzzleNumber, side: open.side),
                             isEnabled: canPlay, identifier: "dailyDebate.finish",
                             help: DailyDebateCopy.macFinishHelp(open.puzzleNumber))
            secondary = todayNumber.map {
                Action(title: DailyDebateCopy.playToday($0), target: .todayOverEarlier, isEnabled: canPlay,
                       identifier: "dailyDebate.playToday", help: DailyDebateCopy.macPlayTodayHelp($0))
            }
        case .inProgress(let number, let tiles):
            eyebrow = DailyDebateCopy.numbered(number)
            body = .tiles(tiles)
            primary = Action(title: DailyDebateCopy.resume, target: .today, isEnabled: canPlay,
                             identifier: "dailyDebate.resume", help: DailyDebateCopy.macOpenTodayHelp)
        case .played(let number, let tiles, let score, _):
            eyebrow = DailyDebateCopy.numbered(number)
            body = .result(tiles: tiles, score: score)
            opensWholeCard = .today
            showsCountdown = true
        case .resting(let message):
            eyebrow = DailyDebateCopy.name
            body = .line(symbol: "moon.zzz", text: message)
        case .restarting:
            eyebrow = DailyDebateCopy.name
            body = .line(symbol: "arrow.clockwise", text: DailyDebateCopy.restarting)
            offersRetry = true
        case .comeBackTomorrow(let number):
            eyebrow = DailyDebateCopy.numbered(number)
            body = .line(symbol: "clock", text: DailyDebateCopy.comeBackTomorrow)
        case .failed:
            eyebrow = DailyDebateCopy.name
            body = .line(symbol: "exclamationmark.triangle", text: DailyDebateCopy.loadFailed)
            offersRetry = true
        }
        self.eyebrow = eyebrow
        self.body = body
        self.detail = detail
        self.primary = primary
        self.secondary = secondary
        self.offersRetry = offersRetry
        self.opensWholeCard = opensWholeCard
        self.showsCountdown = showsCountdown
        self.isOffline = card.isOffline
    }

    /// What View ▸ Daily Debate (⌘5) opens: the card's first action, or
    /// the result. Nil when the card offers nothing to open (resting, a
    /// deploy, offline, come back tomorrow).
    var menuTarget: DailyDebateTarget? {
        if let opensWholeCard { return opensWholeCard }
        guard let primary, primary.isEnabled else { return nil }
        return primary.target
    }

    /// ⌘5 reloads instead (View ▸ Reload Daily Debate): the card's Try again
    /// (a failed load, a deploy), which without Full Keyboard Access is
    /// otherwise out of the keyboard's reach.
    var menuReloads: Bool { menuTarget == nil && offersRetry }
}

public extension DailyDebateCenter {
    /// View ▸ Daily Debate (⌘5) on the Mac: what it opens right now, or nil
    /// (the item is then off; it is not in the menu at all while the card
    /// is hidden).
    var macMenuTarget: DailyDebateTarget? {
        DailyDebateTodayCardModel(card)?.menuTarget
    }

    /// ⌘5 reloads `/today` instead of opening (the card offers Try again).
    var macMenuReloads: Bool {
        DailyDebateTodayCardModel(card)?.menuReloads ?? false
    }
}
#endif
