import SwiftUI
import DesignSystem
import NetworkingKit

/// Every "not now" as words: resting, full, restarting, nothing to play, a
/// load or a start that failed. The server's own sentences are shown as sent.
struct DebateNote: Equatable {
    let title: String
    var words: String?
    /// The label over a running clock to the next debate.
    var clock: String?
    var canRetry = false
    /// It tries again by itself, a few seconds after it shows.
    var retriesItself = false
    /// "Finish #N": an earlier debate is still open.
    var finish: Int?

    static func blocked(message: String, failure: DailyDebateFailure?, today: DailyDebateToday?) -> DebateNote {
        let earlier = today?.openAttempt?.puzzleNumber
        switch failure {
        case .resting(let message, let streakSafe):
            return resting(message, streakSafe: streakSafe, finish: earlier)
        case .dailyLimit(let message):
            return resting(message, streakSafe: false, finish: earlier)
        case .notLive:
            // Midnight passed on the picker: Try again brings the new topic.
            return DebateNote(title: message, canRetry: true)
        case .some:
            return DebateNote(title: message)
        case nil:
            break
        }
        guard let today, today.enabled else { return DebateNote(title: message) }
        if today.reason == "not_started" {
            return DebateNote(title: DailyDebateCopy.notStartedTitle, words: DailyDebateCopy.notStartedWords,
                              clock: DailyDebateCopy.opensIn)
        }
        if today.puzzle != nil, !today.available {
            return resting(message, streakSafe: today.streakSafe ?? false, finish: earlier)
        }
        return tomorrow(finish: earlier)
    }

    static func failed(message: String, failure: DailyDebateFailure?, today: DailyDebateToday?) -> DebateNote {
        switch failure {
        case .restarting:
            return restarting
        case .transport(.offline):
            return DebateNote(title: DailyDebateCopy.offlineTitle, words: DailyDebateCopy.offlineWords, canRetry: true)
        case .transport(.timeout), .transport(.connectionLost), .transport(.server), .transport(.decoding),
             .transport(.invalidModelOutput), .transport(.unknown):
            return loadFailed
        case .some:
            // A school's filter, a certificate, the rate limit: its own words
            // are of more use than ours.
            return DebateNote(title: message, canRetry: true)
        case nil:
            return today?.reason == "restarting" ? restarting : loadFailed
        }
    }

    static func tomorrow(finish: Int?) -> DebateNote {
        DebateNote(title: DailyDebateCopy.tomorrowTitle, words: DailyDebateCopy.tomorrowWords,
                   clock: DailyDebateCopy.nextDebate, finish: finish)
    }

    private static func resting(_ message: String, streakSafe: Bool, finish: Int?) -> DebateNote {
        DebateNote(title: streakSafe ? DailyDebateCopy.restingTitle : DailyDebateCopy.fullTitle,
                   words: message, finish: finish)
    }

    private static let restarting = DebateNote(title: DailyDebateCopy.restartingTitle,
                                               words: DailyDebateCopy.restartingWords,
                                               canRetry: true, retriesItself: true)
    private static let loadFailed = DebateNote(title: DailyDebateCopy.loadFailedTitle,
                                               words: DailyDebateCopy.loadFailedWords, canRetry: true)
}

/// A note on the two halves: Mars on his, the words on the student's.
struct DebateNoteView: View {
    let note: DebateNote
    let center: DailyDebateCenter
    let page: FaceOffPage
    let onRetry: () -> Void
    let onFinish: () -> Void
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                IntroLine(text: DailyDebateCopy.introLine(center.today?.puzzle))
                FaceOffPlanes(page: page, minHeight: page.isWide ? 380 : 0, verticalPadding: 48, alignment: .center) {
                    if page.isWide {
                        MarsFigure(beat: nil, slot: 190).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        // A bust: the student's half comes up over the rest.
                        MarsFigure(beat: nil, slot: 104)
                            .frame(height: 112, alignment: .top)
                            .padding(.top, BrandSpacing.lg)
                    }
                } you: {
                    words
                        .padding(.top, page.isWide ? 0 : 12)
                        .padding(.bottom, page.isWide ? 0 : BrandSpacing.xxl)
                        .frame(minHeight: page.isWide ? 0 : 314, alignment: .top)
                }
            }
        }
        .task(id: note) {
            guard note.retriesItself else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { onRetry() }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(note.title)
                .debateSerif(page.isWide ? 32 : 26, relativeTo: .title)
                .foregroundStyle(FaceOff.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(note.words == nil ? "dailyDebate.stateMessage" : "dailyDebate.stateTitle")
            if let words = note.words {
                Text(words)
                    .debateText()
                    .lineSpacing(3)
                    .foregroundStyle(FaceOff.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dailyDebate.stateMessage")
            }
            if let label = note.clock {
                DebateClock(center: center, onZero: onRetry) { time, spoken in
                    if let time {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label).debateText().foregroundStyle(FaceOff.ink2)
                            Text(time)
                                .debateSerif(36)
                                .monospacedDigit()
                                .foregroundStyle(FaceOff.ink)
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(label) \(spoken)")
                    }
                }
                .padding(.top, BrandSpacing.xs)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                if let number = note.finish {
                    Button(DailyDebateCopy.finish(number), action: onFinish)
                        .buttonStyle(FaceOffButtonStyle(.primary, fills: page.width < 600))
                        .faceOffFocusRing(Capsule())
                        .macDefaultAction()
                        .accessibilityIdentifier("dailyDebate.finishFirst")
                }
                if note.canRetry {
                    Button(DailyDebateCopy.tryAgain, action: onRetry)
                        .buttonStyle(FaceOffButtonStyle(.primary, fills: page.width < 600))
                        .faceOffFocusRing(Capsule())
                        .macDefaultAction()
                        .accessibilityIdentifier("dailyDebate.retryLoad")
                }
                Button(DailyDebateCopy.close, action: onClose)
                    .buttonStyle(FaceOffButtonStyle(.outline, fills: page.width < 600))
                    .faceOffFocusRing(Capsule())
            }
            .padding(.top, BrandSpacing.sm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The small line under the bar, before a debate.
struct IntroLine: View {
    let text: String

    var body: some View {
        Text(text)
            .debateSmall()
            .foregroundStyle(FaceOff.ink2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, BrandSpacing.lg)
            .padding(.top, BrandSpacing.sm)
            .padding(.bottom, BrandSpacing.md)
            .frame(maxWidth: .infinity)
    }
}

/// The time to the next debate, once a second. `onZero`: the clock ran out
/// while it was on the screen. No time: it isn't known.
struct DebateClock<Content: View>: View {
    let center: DailyDebateCenter
    var onZero: () -> Void = {}
    @ViewBuilder let content: (_ time: String?, _ spoken: String) -> Content

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let seconds = center.secondsUntilNext()
            ZStack {
                content(seconds.map(DailyDebateCountdown.clock), seconds.map(DailyDebateCountdown.time) ?? "")
            }
            .onChange(of: seconds) { old, new in if new == 0, let old, old > 0 { onZero() } }
        }
    }
}
