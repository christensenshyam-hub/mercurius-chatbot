import SwiftUI
import DesignSystem
import NetworkingKit

/// Today's topic, and For or Against. A tap on a half only picks it; "Start
/// the debate" is what starts the one try of the day.
struct DebatePick: View {
    let model: DailyDebateGameModel
    let page: FaceOffPage
    /// An earlier debate left open: the band over the topic.
    let earlier: DailyDebateOpenAttempt?
    /// Why Start didn't go through.
    let trouble: String?
    /// The server may already have the side: only Start is left.
    let isSideLocked: Bool
    @Binding var picked: DailyDebateSide?
    let onStart: () -> Void
    let onFinish: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FaceOffSettings private var settings
    @FocusState private var hasKeys: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                IntroLine(text: DailyDebateCopy.introLine(model.puzzle))
                if let earlier { band(earlier) }
                topic.padding(.horizontal, page.margin)
                SideRow(page: page, picked: $picked, isEnabled: canPick, hasKeys: hasKeys)
                    #if os(macOS)
                    .macSideKeys(focused: $hasKeys, isEnabled: canPick,
                                 onMove: { picked = DailyDebateMacKeys.movedSide(picked, by: $0) },
                                 onChoose: {
                                     guard picked != nil else { return false }
                                     onStart()
                                     return true
                                 })
                    #endif
                go
                    .padding(.horizontal, page.margin)
                    .padding(.vertical, page.isWide ? BrandSpacing.lg : BrandSpacing.md)
            }
        }
        .haptic(.selection, trigger: picked) { _, new in new != nil }
        .onChange(of: model.isStarting) { _, starting in
            if !starting, let trouble { AccessibilityNotification.Announcement(trouble).post() }
        }
        .onChange(of: picked) { _, side in
            if let side { AccessibilityNotification.Announcement(DailyDebateCopy.sidePicked(side)).post() }
        }
    }

    private var canPick: Bool { !model.isStarting && !isSideLocked }

    // MARK: - The topic

    private var topic: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.puzzle.map { $0.rematch ? DailyDebateCopy.rematchEyebrow(of: $0.rematchOf) : DailyDebateCopy.topicEyebrow }
                ?? DailyDebateCopy.topicEyebrow)
                .debateEyebrow()
                .foregroundStyle(FaceOff.ink3)
                .padding(.bottom, BrandSpacing.sm)
            Balanced {
                Text(model.puzzle?.title ?? "")
                    .debateSerif(page.isWide ? 50 : page.width >= 600 ? 46 : 34)
                    .foregroundStyle(FaceOff.ink)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: page.isWide ? 860 : .infinity, alignment: .leading)
            .padding(.bottom, BrandSpacing.md)
            .accessibilityAddTraits(.isHeader)
            if let teaser = model.puzzle?.teaser {
                Text(teaser)
                    .debateText()
                    .foregroundStyle(FaceOff.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(DailyDebateCopy.pickSidePrompt)
                .debateText(17, .semibold)
                .foregroundStyle(FaceOff.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, BrandSpacing.lg)
                .padding(.bottom, BrandSpacing.md)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func band(_ earlier: DailyDebateOpenAttempt) -> some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(DailyDebateCopy.unfinished(earlier.puzzleNumber, title: earlier.title))
                .debateText()
                .foregroundStyle(FaceOff.inkBody)
                .fixedSize(horizontal: false, vertical: true)
            Button(DailyDebateCopy.finish(earlier.puzzleNumber), action: onFinish)
                .buttonStyle(FaceOffButtonStyle(.outline, fills: false))
                .faceOffFocusRing(Capsule())
                .disabled(model.isStarting)
                .accessibilityIdentifier("dailyDebate.finishFirst")
            Text(DailyDebateCopy.startingClosesIt)
                .debateSmall()
                .foregroundStyle(FaceOff.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, page.margin)
        .padding(.bottom, BrandSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { FaceOff.line(settings.increasedContrast).frame(height: 1) }
        .padding(.bottom, BrandSpacing.lg)
    }

    // MARK: - Start

    @ViewBuilder
    private var go: some View {
        if page.isWide {
            HStack(spacing: BrandSpacing.xl) {
                if picked != nil { start }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    once
                    keys
                }
                status
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
        } else {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                once
                keys
                // No grayed-out button: until a side is picked its place is
                // kept, empty.
                ZStack(alignment: .leading) {
                    Color.clear.frame(height: 48)
                    if picked != nil { start }
                }
                status
            }
        }
    }

    private var start: some View {
        Button(DailyDebateCopy.start, action: onStart)
            .buttonStyle(FaceOffButtonStyle(.primary, fills: page.width < 600))
            .faceOffFocusRing(Capsule())
            .macDefaultAction()
            .disabled(model.isStarting)
            .arrives(settings.reduceMotion ? nil : 0, y: 0, scale: 0.9)
            .accessibilityIdentifier("dailyDebate.start")
    }

    private var once: some View {
        Text(DailyDebateCopy.pickSideDetail)
            .debateText(page.isWide ? 15 : 17)
            .foregroundStyle(FaceOff.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var keys: some View {
        #if os(macOS)
        Text(DailyDebateCopy.macSideKeys)
            .debateSmall()
            .foregroundStyle(FaceOff.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
        #endif
    }

    @ViewBuilder
    private var status: some View {
        if let picked {
            Text(model.isStarting ? DailyDebateCopy.starting : trouble ?? DailyDebateCopy.sidePicked(picked))
                .debateText(page.isWide ? 15 : 17)
                .foregroundStyle(FaceOff.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A half keeps its colours while the debate starts.
private struct SideStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// For and Against, one half each, with the seam between them and Mars on
/// it. When a side is picked he hops over to the other one.
private struct SideRow: View {
    let page: FaceOffPage
    @Binding var picked: DailyDebateSide?
    let isEnabled: Bool
    /// The Mac's arrow keys are on the row.
    let hasKeys: Bool

    @State private var hovered: DailyDebateSide?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FaceOffSettings private var settings

    private var height: CGFloat {
        if page.isWide { return min(max(200, page.height - 420), 352) }
        return page.height < 590 ? 184 : 208
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            half(.for)
            half(.against)
        }
        .frame(minHeight: height)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            ZStack {
                WideHalf(isLeft: true).fill(fill(.for))
                WideHalf(isLeft: false).fill(fill(.against))
                WideSeam().stroke(FaceOff.seam, lineWidth: 2)
                GeometryReader { room in
                    MarsFigure(beat: picked == nil ? nil : .cross, slot: marsWidth)
                        .position(x: room.size.width * marsPlace,
                                  y: room.size.height - marsHeight + MarsFigure.height(slot: marsWidth) / 2)
                }
            }
            .animation(settings.reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: picked)
            .clipped()
            .runsToTheSides()
        }
        .overlay {
            if hasKeys, isEnabled {
                // The keyboard is on the row: around both until one is picked.
                if let picked {
                    WideHalf(isLeft: picked == .for).inset(by: 6).stroke(.white, lineWidth: settings.ringWidth)
                } else {
                    Rectangle().inset(by: 6).stroke(FaceOff.periwinkle, lineWidth: settings.ringWidth)
                }
            }
        }
    }

    /// At the largest sizes each side is a row of its own, Mars on his.
    private var stacked: some View {
        VStack(spacing: 0) {
            ForEach(DailyDebateSide.allCases, id: \.self) { side in
                half(side)
                    .background {
                        ZStack(alignment: .bottomTrailing) {
                            fill(side)
                            if picked == side.other {
                                MarsFigure(beat: .cross, slot: 72)
                                    .frame(height: 90, alignment: .top)
                                    .padding(.trailing, page.margin)
                            }
                        }
                        .clipped()
                    }
                if side == .for { FaceOff.seam.frame(height: 2) }
            }
        }
    }

    // MARK: - Mars

    private var marsWidth: CGFloat {
        guard page.isWide else { return 112 }
        return page.width < 1100 ? 112 : min(max(135, (height - 20) * 0.75), 230)
    }
    private var marsHeight: CGFloat {
        guard page.isWide else { return 118 }
        return page.width < 1100 ? height - 92 : height - 20
    }
    private var marsPlace: CGFloat {
        // Where the words keep to a column he stays nearer the seam, or his
        // plume covers one.
        let step: CGFloat = page.width > 688 ? min(0.14, 160 / page.width) : 0.25
        switch picked {
        case nil: return 0.5
        case .for: return 0.5 + step
        case .against: return 0.5 - step
        }
    }

    // MARK: - A side

    private func fill(_ side: DailyDebateSide) -> Color {
        guard let picked else { return FaceOff.youPlane }
        return picked == side ? FaceOff.blue : FaceOff.marsPlane
    }

    private func half(_ side: DailyDebateSide) -> some View {
        let isPicked = picked == side
        let isLeading = side == .for || dynamicTypeSize.isAccessibilitySize
        return Button {
            picked = side
        } label: {
            VStack(alignment: isLeading ? .leading : .trailing, spacing: 4) {
                Text(DailyDebateCopy.sideButton(side))
                    .debateSerif(nameSize, isItalic: isPicked || hovered == side)
                    .foregroundStyle(isPicked ? .white : FaceOff.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(DailyDebateCopy.sideMeaning(side))
                    .debateText(page.isWide ? 18 : 17)
                    .foregroundStyle(isPicked ? .white : FaceOff.ink2)
                YouTag(isOnBlue: true)
                    .padding(.top, BrandSpacing.sm)
                    .opacity(isPicked ? 1 : 0)
            }
            .padding(.vertical, page.isWide ? BrandSpacing.xl : BrandSpacing.lg)
            .padding(isLeading ? .leading : .trailing, page.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeading ? .topLeading : .topTrailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(SideStyle())
        .disabled(!isEnabled)
        .onHover { hovered = $0 ? side : hovered == side ? nil : hovered }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(DailyDebateCopy.sideButton(side)). \(DailyDebateCopy.sideMeaning(side)).")
        .accessibilityHint(DailyDebateCopy.sideHint(side))
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if isEnabled { picked = side } }
        .accessibilityIdentifier("dailyDebate.side.\(side.rawValue)")
    }

    private var nameSize: CGFloat {
        if page.isWide { return page.width < 1100 ? 64 : 84 }
        return min(max(32, page.width * 0.095), 72)
    }
}
