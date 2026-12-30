import SwiftUI
import DesignSystem
import NetworkingKit

typealias DebateReport = (DailyDebateReportable, ReportReason) -> Void

/// A line in the debate: Mars's is white, the student's blue.
struct DebateBubble: View {
    enum Speaker { case mars, student }
    let speaker: Speaker
    let text: String
    var size: CGFloat = 17
    /// Beside Mars on a wide page the small corner is at the top, by his head.
    var pointsUp = false
    @FaceOffSettings private var settings

    var body: some View {
        bubble
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(speaker == .mars ? DailyDebateCopy.opponent : DailyDebateCopy.youSpeaker): \(text)")
    }

    @ViewBuilder
    private var bubble: some View {
        #if os(iOS)
        if settings.isWhite { whiteLine } else { classicBubble }
        #else
        classicBubble
        #endif
    }

    private var classicBubble: some View {
        Text(text)
            .debateText(size, .medium)
            .foregroundStyle(speaker == .mars ? FaceOff.night : .white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(shape.fill(speaker == .mars ? .white : FaceOff.blue))
            #if os(iOS)
            .contentShape(.contextMenuPreview, shape)
            #endif
    }

    #if os(iOS)
    /// As in the chat: his words on the page under his name, the student's on
    /// a soft fill.
    @ViewBuilder
    private var whiteLine: some View {
        switch speaker {
        case .mars:
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                Text(DailyDebateCopy.opponent).brandType(.hostName).foregroundStyle(BrandColor.accentText)
                Text(text)
                    .brandType(.reading)
                    .foregroundStyle(BrandColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .student:
            Text(text)
                .brandType(.answer)
                .foregroundStyle(BrandColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, BrandSpacing.lg)
                .padding(.vertical, BrandSpacing.md)
                .background(BrandColor.accentSoft, in: Self.whiteStudent)
                .contentShape(.contextMenuPreview, Self.whiteStudent)
        }
    }

    private static let whiteStudent = UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22,
                                                             bottomTrailingRadius: 6, topTrailingRadius: 22)
    #endif

    private var shape: UnevenRoundedRectangle {
        switch speaker {
        case .student: Self.student
        case .mars:
            UnevenRoundedRectangle(topLeadingRadius: pointsUp ? 6 : 20, bottomLeadingRadius: pointsUp ? 20 : 6,
                                   bottomTrailingRadius: 20, topTrailingRadius: 20)
        }
    }

    /// The student's corners: the sent line's, and the box's it came from.
    static let student = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20,
                                                bottomTrailingRadius: 5, topTrailingRadius: 20)
}

extension DailyDebateRound {
    /// What Mars said back, with the argument he answered.
    var answer: DailyDebateReportable { DailyDebateReportable(rebuttal, answering: argument) }
}

/// Mars's bubble, which can be reported.
struct MarsBubble: View {
    let line: DailyDebateReportable
    var size: CGFloat = 17
    var pointsUp = false
    let onReport: DebateReport

    var body: some View {
        DebateBubble(speaker: .mars, text: line.content, size: size, pointsUp: pointsUp)
            .reportMenu { onReport(line, $0) }
            .reportActions { onReport(line, $0) }
    }
}

/// A round's tile and why, with the privacy notice when there is one. The
/// three colours look equally calm.
struct DebateVerdict: View {
    let round: DailyDebateRound
    /// On Mars's half; else on the page's night.
    var isOnMars = false
    let onReport: DebateReport
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 28
    @FaceOffSettings private var settings

    var body: some View {
        let line = DailyDebateReportable(round.reason, answering: round.argument)
        let colors = settings.colors
        HStack(alignment: .top, spacing: 10) {
            DebateTileView(round.tile.kind, size: min(tile, 44), isEdged: false)
            VStack(alignment: .leading, spacing: BrandSpacing.sm) {
                (Text("\(DailyDebateCopy.verdict(round.round, round.tile)) ").fontWeight(.semibold)
                    .foregroundStyle(colors.ink)
                    + Text(round.reason).foregroundStyle(isOnMars ? colors.marsInk2 : colors.ink2))
                    .debateText()
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = round.noticeMessage {
                    Text(notice)
                        .debateText()
                        .foregroundStyle(colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 13)
                        .overlay(alignment: .leading) {
                            (isOnMars ? colors.marsWarm : colors.accent).frame(width: 3)
                        }
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .reportMenu { onReport(line, $0) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(DailyDebateCopy.roundLabel(round.round)): \(DebateTilePalette.spokenName(round.tile.kind)). "
                + round.reason + (round.noticeMessage.map { " \($0)" } ?? ""))
        .reportActions { onReport(line, $0) }
    }
}

/// The rounds already played, newest first, each closed to one line.
struct EarlierRounds: View {
    let attempt: DailyDebateAttempt
    let opener: String?
    /// The round whose tile is still turning over on the board: its row waits.
    var landing: Int?
    let onReport: DebateReport
    @FaceOffSettings private var settings

    /// The last round of a finished debate is still on the planes above.
    private var rounds: [DailyDebateRound] {
        attempt.rounds.reversed().filter { $0.round < DailyDebateRules.rounds }
    }

    var body: some View {
        if !rounds.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(DailyDebateCopy.earlierRounds)
                    .debateSmall(.semibold)
                    .foregroundStyle(settings.colors.ink3)
                    .padding(.bottom, BrandSpacing.xs)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rounds) { round in
                    EarlierRound(round: round, point: point(before: round), onReport: onReport)
                        .arrives(round.round == landing ? 0.62 : nil)
                }
            }
        }
    }

    /// What the round's argument answered: Mars's line before it.
    private func point(before round: DailyDebateRound) -> DailyDebateReportable? {
        attempt.rounds.last { $0.round < round.round }?.answer ?? opener.map { DailyDebateReportable($0) }
    }
}

private struct EarlierRound: View {
    let round: DailyDebateRound
    let point: DailyDebateReportable?
    let onReport: DebateReport

    @State private var isOpen = false
    @FaceOffSettings private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(settings.animation(.easeOut(duration: 0.2))) { isOpen.toggle() }
            } label: {
                HStack(spacing: BrandSpacing.md) {
                    DebateTileView(round.tile.kind, size: 28, isEdged: false)
                    Text(DailyDebateCopy.roundRow(round.round))
                        .debateText(17, .semibold)
                        .foregroundStyle(settings.colors.ink)
                        .fixedSize()
                    Text(round.argument)
                        .debateText()
                        .foregroundStyle(settings.colors.ink2)
                        .lineLimit(1)
                        .opacity(isOpen ? 0 : 1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(settings.colors.ink3)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .faceOffFocusRing(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("\(DailyDebateCopy.roundRow(round.round)), "
                + "\(DebateTilePalette.spokenName(round.tile.kind)). \(round.argument)")
            .accessibilityDisclosure(isOpen)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    if let point {
                        MarsBubble(line: point, onReport: onReport)
                            .padding(.trailing, settings.isWhite ? 0 : BrandSpacing.xxl)
                    }
                    StudentLine(text: round.argument)
                    DebateVerdict(round: round, onReport: onReport)
                }
                .padding(.bottom, BrandSpacing.lg)
            }
        }
        .overlay(alignment: .bottom) { settings.colors.line.frame(height: 1) }
    }
}

/// The student's line, on their side of the page.
private struct StudentLine: View {
    let text: String
    @FaceOffSettings private var settings

    var body: some View {
        DebateBubble(speaker: .student, text: text)
            .frame(maxWidth: settings.isWhite ? 300 : nil, alignment: .trailing)
            .padding(.leading, BrandSpacing.xxl)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The whole debate, in order.
struct DebateThread: View {
    let attempt: DailyDebateAttempt
    let opener: String?
    let onReport: DebateReport
    @FaceOffSettings private var settings

    var body: some View {
        let inset = settings.isWhite ? 0 : BrandSpacing.xxl
        VStack(alignment: .leading, spacing: settings.isWhite ? BrandSpacing.lg : 10) {
            if let opener {
                MarsBubble(line: DailyDebateReportable(opener), onReport: onReport).padding(.trailing, inset)
            }
            ForEach(attempt.rounds) { round in
                StudentLine(text: round.argument)
                MarsBubble(line: round.answer, onReport: onReport)
                    .padding(.trailing, inset)
                DebateVerdict(round: round, onReport: onReport).padding(.bottom, BrandSpacing.md)
            }
        }
    }
}

/// "Your stats", "Read your debate": closed until asked for.
struct FaceOffDisclosure<Content: View>: View {
    let title: String
    let id: String
    @ViewBuilder let content: Content
    @State private var isOpen = false
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 11
    @FaceOffSettings private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Button {
                withAnimation(settings.animation(.easeOut(duration: 0.2))) { isOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: settings.isWhite ? "chevron.right" : "arrowtriangle.right.fill")
                        .font(settings.isWhite ? .system(size: mark, weight: .bold) : .system(size: mark))
                        .foregroundStyle(settings.isWhite ? settings.colors.ink3 : settings.colors.ink)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(title).debateText(17, .semibold)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(settings.colors.ink)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .faceOffFocusRing(RoundedRectangle(cornerRadius: 6))
            .accessibilityDisclosure(isOpen)
            .accessibilityIdentifier(id)
            if isOpen {
                content.padding(.bottom, BrandSpacing.lg)
            }
        }
        .overlay(alignment: .bottom) { settings.colors.line.frame(height: 1) }
    }
}

private extension View {
    func accessibilityDisclosure(_ isOpen: Bool) -> some View {
        accessibilityValue(isOpen ? DailyDebateCopy.expanded : DailyDebateCopy.collapsed)
    }
}
