import SwiftUI
import DesignSystem

/// Daily Debate's own colours: the website's, fixed. The screen still wears
/// Mars's theme for its sheets and bars, but the two halves paint these, or
/// the student's side would turn Mars's orange.
enum FaceOff {
    static let night = hex(0x0A1130)
    static let marsPlane = hex(0x42162A)
    static let youPlane = hex(0x111C4C)
    static let seam = hex(0xFF7F50)
    static let blue = hex(0x3B63F5)
    static let bluePressed = hex(0x2546C9)
    static let ink = hex(0xF5F7FF)
    static let inkBody = hex(0xE7EBFA)
    static let ink2 = hex(0xAEB8E0)
    static let ink3 = hex(0x8F9BC7)
    static let periwinkle = hex(0x9DB2FF)
    static let gold = hex(0xFFD27A)
    static let tileEmpty = hex(0x121A42)
    static let lineStrong = hex(0x6874B8)
    static let marsInk2 = hex(0xE8CBCB)
    static let marsInk3 = hex(0xCFA9AC)
    static let marsWarm = hex(0xFFB596)

    /// Thin lines, and the edge of an empty tile. Under Increase Contrast
    /// both are the strong line.
    static func line(_ increasedContrast: Bool) -> Color { increasedContrast ? lineStrong : hex(0x26316A) }
    static func tileEdge(_ increasedContrast: Bool) -> Color { increasedContrast ? lineStrong : hex(0x243068) }

    /// Mars's night `accentText`, for a bar that can't follow the look.
    static func barTint(_ increasedContrast: Bool) -> Color { increasedContrast ? hex(0xFFD3BF) : marsWarm }

    static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}

/// The room Daily Debate has, without the keyboard.
struct FaceOffPage: Equatable {
    var width: CGFloat = 390
    var height: CGFloat = 700

    /// The planes stand side by side: the Mac's window, an iPad on its side.
    var isWide: Bool { width >= 900 }
    /// The page's side margin: 16 on a phone, a column of words on an iPad,
    /// the website's 1152 on a wide page.
    var margin: CGFloat {
        if isWide { return max(24, width / 2 - 576) }
        return width > 688 ? (width - 640) / 2 : 16
    }
    /// Between the planes' words, when they stand side by side.
    var gap: CGFloat { width < 1100 ? 88 : 128 }
}

// MARK: - Type

/// The website's sizes, each growing with its Dynamic Type style. The system
/// serif stands in for the website's Fraunces, as in the app's wordmark.
private struct FaceOffType: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let isItalic: Bool

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, isItalic: Bool, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
        self.isItalic = isItalic
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size, weight: weight, design: design)
        content.font(isItalic ? font.italic() : font)
    }
}

extension View {
    func debateSerif(_ size: CGFloat, _ weight: Font.Weight = .bold, isItalic: Bool = false,
                     relativeTo style: Font.TextStyle = .largeTitle) -> some View {
        modifier(FaceOffType(size: size, weight: weight, design: .serif, isItalic: isItalic, style: style))
    }

    /// What a student reads: 17 pt.
    func debateText(_ size: CGFloat = 17, _ weight: Font.Weight = .regular) -> some View {
        modifier(FaceOffType(size: size, weight: weight, design: .default, isItalic: false, style: .body))
    }

    /// Labels, counters and hints: 15 pt.
    func debateSmall(_ weight: Font.Weight = .regular) -> some View {
        modifier(FaceOffType(size: 15, weight: weight, design: .default, isItalic: false, style: .subheadline))
    }

    /// A small label in capitals over a heading.
    func debateEyebrow() -> some View {
        debateSmall(.semibold).textCase(.uppercase).tracking(1.4)
    }
}

/// Lines of about the same length, as the website's `text-wrap: balance`:
/// the narrowest width that doesn't need another line.
struct Balanced: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let full = text.sizeThatFits(proposal)
        guard let width = proposal.width, width.isFinite else { return full }
        var low = full.width / 2, high = full.width
        while high - low > 2 {
            let middle = (low + high) / 2
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > full.height {
                low = middle
            } else {
                high = middle
            }
        }
        return text.sizeThatFits(ProposedViewSize(width: high.rounded(.up), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Controls

/// The website's buttons: a 48 pt pill, blue or an outline.
struct FaceOffButtonStyle: ButtonStyle {
    enum Look { case primary, outline }
    let look: Look
    /// As wide as it is given, or as its words.
    var fills = true

    init(_ look: Look, fills: Bool = true) {
        self.look = look
        self.fills = fills
    }

    @Environment(\.isEnabled) private var isEnabled
    @FaceOffSettings private var settings

    func makeBody(configuration: Configuration) -> some View {
        #if os(iOS)
        if settings.isWhite {
            WhiteFaceOffButton(isPrimary: look == .primary, fills: fills, configuration: configuration)
        } else {
            face(configuration)
        }
        #else
        face(configuration)
        #endif
    }

    private func face(_ configuration: Configuration) -> some View {
        let isPrimary = look == .primary
        return configuration.label
            .debateText(17, .semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(isPrimary ? .white : FaceOff.ink)
            .padding(.horizontal, fills ? 12 : 28)
            .padding(.vertical, 10)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 48)
            .background {
                if isPrimary {
                    Capsule().fill(configuration.isPressed ? FaceOff.bluePressed : FaceOff.blue)
                } else {
                    Capsule().inset(by: 1).fill(FaceOff.ink.opacity(configuration.isPressed ? 0.1 : 0))
                        .stroke(FaceOff.lineStrong, lineWidth: 2)
                }
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
    }
}

extension View {
    /// Night's keyboard ring on the Mac, in the game's periwinkle.
    @ViewBuilder
    func faceOffFocusRing<S: InsettableShape>(_ shape: S) -> some View {
        #if os(macOS)
        nightFocusRing(shape, color: FaceOff.periwinkle)
        #else
        self
        #endif
    }
}

/// "You": the student's small bubble. No avatar and no name.
struct YouTag: View {
    var isOnBlue = false

    var body: some View {
        Text(DailyDebateCopy.youSpeaker)
            .debateSmall(.semibold)
            .foregroundStyle(isOnBlue ? FaceOff.bluePressed : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14,
                                               bottomTrailingRadius: 4, topTrailingRadius: 14)
                .fill(isOnBlue ? .white : FaceOff.blue))
    }
}

/// Three dots that take turns. Still under Reduce Motion.
struct ThinkingDots: View {
    let color: Color
    var fades = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                        .opacity(fades ? [1, 0.7, 0.45][index] : 1)
                        .offset(y: reduceMotion ? 0 : Self.lift(now - Double(index) * 0.15))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func lift(_ time: Double) -> CGFloat {
        let phase = time.truncatingRemainder(dividingBy: 1.2) / 1.2
        return phase < 0.6 ? -4 * sin(phase / 0.6 * .pi) : 0
    }
}

// MARK: - Motion

/// A part of the page that comes in `after` some seconds. Nil, and a tap can
/// make it nil on the way: it is simply there.
private struct Arrives: ViewModifier {
    let after: Double?
    var x: CGFloat = 0
    var y: CGFloat = 10
    var scale: CGFloat = 1
    var animation = Animation.easeOut(duration: 0.3)
    @State private var isHere = false
    @FaceOffSettings private var settings

    func body(content: Content) -> some View {
        content
            .modifier(Arrival(share: after == nil || isHere ? 1 : 0, isOver: settings.isWhite && after == nil,
                              x: x, y: y, scale: scale))
            .onAppear { arrive() }
            .onChange(of: after == nil) { arrive() }
    }

    private func arrive() {
        guard let after, !isHere else { return }
        withAnimation(animation.delay(after)) { isHere = true }
    }
}

/// How far in it is. An animation on its way runs on to its end, whatever its
/// value is set to since, so a tap ends it with `isOver`. (The Mac and the
/// night look let it run on, as they always have.)
private struct Arrival: ViewModifier, Animatable {
    var share: Double
    let isOver: Bool
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat

    nonisolated var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func body(content: Content) -> some View {
        let share = isOver ? 1 : share
        content
            .opacity(share)
            .scaleEffect(scale + (1 - scale) * share)
            .offset(x: x * (1 - share), y: y * (1 - share))
    }
}

extension View {
    func arrives(_ after: Double?, x: CGFloat = 0, y: CGFloat = 10, scale: CGFloat = 1,
                 animation: Animation = .easeOut(duration: 0.3)) -> some View {
        modifier(Arrives(after: after, x: x, y: y, scale: scale, animation: animation))
    }
}

/// The system's settings the game follows, and the look it has, on both apps.
@propertyWrapper
struct FaceOffSettings: DynamicProperty {
    struct Values {
        let increasedContrast: Bool
        let reduceMotion: Bool
        /// The white look: never on the Mac.
        var isWhite = false

        var colors: FaceOffColors { isWhite ? .white : .night(increasedContrast: increasedContrast) }
        var ringWidth: CGFloat { increasedContrast ? 3 : 2 }
        /// `animation`, or none under Reduce Motion.
        func animation(_ animation: Animation) -> Animation? { reduceMotion ? nil : animation }
    }

    #if os(macOS)
    @NightSettings private var night
    var wrappedValue: Values {
        Values(increasedContrast: night.increasedContrast, reduceMotion: night.reduceMotion)
    }
    #else
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.brandLook) private var look
    var wrappedValue: Values {
        Values(increasedContrast: contrast == .increased, reduceMotion: reduceMotion, isWhite: look == .white)
    }
    #endif
}
