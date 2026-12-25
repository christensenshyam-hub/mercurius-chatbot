import SwiftUI
import DesignSystem
import NetworkingKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The end of a Daily Debate: the five tiles, the score, one thing done well,
/// one to try tomorrow, the debate streak and the countdown, then Share
/// (text + picture) and Copy. No XP row: XP is off, and it could never
/// follow the score.
struct DailyDebateResultView: View {
    let model: DailyDebateGameModel
    let center: DailyDebateCenter
    let onShowStats: () -> Void
    let onReport: (DailyDebateReportable, ReportReason) -> Void

    @State private var shareImage: (item: DailyDebateShareImage, preview: Image)?
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var entered = false
    /// The reminder ask (after the first finished debate, once).
    @State private var reminderAsk: DailyDebateReminderAsk?
    @AccessibilityFocusState private var shareFocused: Bool

    private var attempt: DailyDebateAttempt? { model.attempt }
    private var streak: Int { model.currentStreak ?? center.stats?.currentStreak ?? 0 }

    var body: some View {
        ScrollView {
            VStack(spacing: BrandSpacing.lg) {
                MercMascot(.celebrate, size: dynamicTypeSize.isAccessibilitySize ? 90 : 130,
                           mood: .celebrating, activity: .success)
                    .scaleEffect(entered || reduceMotion ? 1 : 0.6)
                    .opacity(entered || reduceMotion ? 1 : 0)

                DebateTileRow((attempt?.tiles ?? []).kinds, size: 44, spacing: 8)

                if let score = attempt?.score {
                    Text(DailyDebateCopy.score(score))
                        .font(.system(.largeTitle, design: .rounded, weight: .black))
                        .foregroundStyle(BrandColor.text)
                        .accessibilityLabel(DailyDebateCopy.scoreSpoken(score))
                        .accessibilityIdentifier("dailyDebate.score")
                }

                if streak > 0 {
                    Label(DailyDebateCopy.streak(streak), systemImage: "flame.fill")
                        .font(BrandFont.roundedHeadline)
                        .foregroundStyle(BrandColor.text)
                        .labelStyle(StreakLabelStyle())
                }

                VStack(alignment: .leading, spacing: BrandSpacing.md) {
                    if let wellDone = attempt?.wellDone {
                        coachingRow(title: DailyDebateCopy.didWell, text: wellDone, icon: "hand.thumbsup.fill")
                    }
                    if let tryTomorrow = attempt?.tryTomorrow {
                        coachingRow(title: DailyDebateCopy.tryTomorrow, text: tryTomorrow, icon: "lightbulb.fill")
                    }
                }
                .frame(maxWidth: 520)

                DailyDebateCountdownText(center: center)
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)

                actions
                    .frame(maxWidth: 420)

                // After Share and Stats: the ask is secondary, and Share
                // stays next to the score at large text sizes.
                if let reminderAsk {
                    DailyDebateReminderCard(
                        phase: reminderAsk.phase,
                        time: Binding(get: { DailyDebateReminderCard.date(for: reminderAsk.time) },
                                      set: { reminderAsk.time = DailyDebateReminderCard.time(from: $0) }),
                        onAccept: { Task { await reminderAsk.accept() } },
                        onDecline: { reminderAsk.decline() }
                    )
                }
            }
            .padding(BrandSpacing.xl)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            guard !reduceMotion else { entered = true; return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { entered = true }
        }
        .task(id: attempt?.score) { renderShareImage() }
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

    private func coachingRow(title: String, text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: BrandSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(BrandColor.accentText)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                Text(title)
                    .font(BrandFont.roundedCaption)
                    .foregroundStyle(BrandColor.textSecondary)
                Text(text)
                    .font(BrandFont.body)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(BrandSpacing.md)
        .background(RoundedRectangle(cornerRadius: BrandRadius.md, style: .continuous).fill(BrandColor.surface))
        .reportMenu { onReport(DailyDebateReportable(text), $0) }
        .accessibilityElement(children: .combine)
        .reportActions { onReport(DailyDebateReportable(text), $0) }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: BrandSpacing.sm) {
            if let text = model.shareText {
                shareLink(text: text)
                    .simultaneousGesture(TapGesture().onEnded { model.noteShared() })
                    .accessibilityIdentifier("dailyDebate.share")
                    .accessibilityFocused($shareFocused)
                BrandButton(copied ? DailyDebateCopy.copied : DailyDebateCopy.copy, style: .secondary) {
                    copy(text)
                }
                .accessibilityIdentifier("dailyDebate.copy")
            }
            BrandButton(DailyDebateCopy.stats, style: .ghost, action: onShowStats)
                .accessibilityIdentifier("dailyDebate.resultStats")
            BrandButton(DailyDebateCopy.readDebate, style: .ghost) { model.showTranscript() }
                .accessibilityIdentifier("dailyDebate.readDebate")
        }
    }

    @ViewBuilder
    private func shareLink(text: String) -> some View {
        if let shareImage {
            ShareLink(item: shareImage.item, message: Text(text),
                      preview: SharePreview(DailyDebateCopy.name, image: shareImage.preview)) {
                shareLabel
            }
            .buttonStyle(BrandButtonLook(.primary))
        } else {
            ShareLink(item: text) { shareLabel }
                .buttonStyle(BrandButtonLook(.primary))
        }
    }

    /// Drawn as the Copy BrandButton below it is (same fill, corner and
    /// pressed state).
    private var shareLabel: some View {
        BrandButton.label(DailyDebateCopy.share, systemImage: "square.and.arrow.up")
    }

    private func renderShareImage() {
        guard let number = model.number, let attempt, attempt.status == .complete, let score = attempt.score else {
            return
        }
        shareImage = DailyDebateShareCard(number: number, tiles: attempt.tiles, score: score, streak: streak)
            .renderShareable()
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
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// The streak flame in the streak orange.
private struct StreakLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: BrandSpacing.xs) {
            configuration.icon.foregroundStyle(BrandColor.streakFlame)
            configuration.title
        }
    }
}
