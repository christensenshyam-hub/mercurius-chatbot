import SwiftUI

/// Daily Debate's three tiles. FIXED colours, the same on iPhone, Mac and in
/// share images (never the adaptive brand tokens: `BrandColor.success` is
/// #22C55E on the iPhone but Night's adaptive green on the Mac, and adaptive
/// tokens resolve against the renderer's traits in `ImageRenderer`).
///
/// Colour is never the only signal: each tile carries its own glyph, and
/// VoiceOver reads its name. `DebateTileContrastTests` pins the ratios.
public enum DebateTileKind: String, CaseIterable, Sendable {
    case green
    case yellow
    case gray
}

public enum DebateTilePalette {
    /// The fills, as hex. Green is the brand's success green, yellow the XP
    /// gold (`BrandColor.xpGold`), gray a new neutral for Daily Debate.
    public static let greenHex: UInt32 = 0x22C55E
    public static let yellowHex: UInt32 = 0xF2B53C
    public static let grayHex: UInt32 = 0x8A8FA8

    /// The glyph ink on every fill: the website's night.
    public static let inkHex: UInt32 = 0x0A1130

    /// A darker edge per tile, so a tile still reads at 3:1 on a light
    /// surface (the iPhone's white pages), where the fills alone are too pale.
    public static let greenEdgeHex: UInt32 = 0x15803D
    public static let yellowEdgeHex: UInt32 = 0xA16207
    public static let grayEdgeHex: UInt32 = 0x5B6078

    public static func fillHex(_ kind: DebateTileKind) -> UInt32 {
        switch kind {
        case .green: greenHex
        case .yellow: yellowHex
        case .gray: grayHex
        }
    }

    public static func edgeHex(_ kind: DebateTileKind) -> UInt32 {
        switch kind {
        case .green: greenEdgeHex
        case .yellow: yellowEdgeHex
        case .gray: grayEdgeHex
        }
    }

    public static func fill(_ kind: DebateTileKind) -> Color { color(fillHex(kind)) }
    public static func edge(_ kind: DebateTileKind) -> Color { color(edgeHex(kind)) }
    public static let ink = color(inkHex)

    /// The shape inside each tile, as on the website and in every share
    /// image: a check, a dash, a cross.
    public static func symbol(_ kind: DebateTileKind) -> String {
        switch kind {
        case .green: "checkmark"
        case .yellow: "minus"
        case .gray: "xmark"
        }
    }

    /// What VoiceOver says for a tile. Gray covers off-topic, a repeat,
    /// asking for a tile and no argument, so it says only that it didn't
    /// count (the round's reason says why).
    public static func spokenName(_ kind: DebateTileKind) -> String {
        switch kind {
        case .green: "green, strong"
        case .yellow: "yellow, partly there"
        case .gray: "gray, didn't count"
        }
    }

    /// The tile's square in share text.
    public static func emoji(_ kind: DebateTileKind) -> String {
        switch kind {
        case .green: "🟩"
        case .yellow: "🟨"
        case .gray: "⬜"
        }
    }

    /// An empty slot's dashes. The control edge is under 3:1 on the white
    /// look's soft cards.
    static func emptyEdge(_ look: BrandLook) -> BrandToken { look == .white ? .textSecondary : .controlEdge }

    static func emptyEdgeColor(_ look: BrandLook) -> Color {
        #if os(macOS)
        BrandColor.controlEdge
        #else
        BrandColor.token(emptyEdge(look))
        #endif
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
}

/// One tile: a rounded square in the tile's fixed colour with its glyph.
/// `nil` is an empty slot (a round not played yet): an outline.
public struct DebateTileView: View {
    private let kind: DebateTileKind?
    private let size: CGFloat
    private let isEdged: Bool
    @Environment(\.brandLook) private var look

    /// `isEdged`: the darker edge that carries a tile on a light surface. The
    /// dark face-off goes without; on white every tile has it.
    public init(_ kind: DebateTileKind?, size: CGFloat = 28, isEdged: Bool = true) {
        self.kind = kind
        self.size = size
        self.isEdged = isEdged
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        ZStack {
            if let kind {
                shape.fill(DebateTilePalette.fill(kind))
                if isEdged || look == .white { shape.strokeBorder(DebateTilePalette.edge(kind), lineWidth: max(1, size * 0.05)) }
                Image(systemName: DebateTilePalette.symbol(kind))
                    .font(.system(size: size * 0.46, weight: .heavy))
                    .foregroundStyle(DebateTilePalette.ink)
            } else {
                shape.strokeBorder(DebateTilePalette.emptyEdgeColor(look),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.map(DebateTilePalette.spokenName) ?? "not played yet")
    }
}

/// A row of five slots: played tiles, then empty outlines. VoiceOver reads
/// the whole row as one line.
public struct DebateTileRow: View {
    private let tiles: [DebateTileKind]
    private let slots: Int
    private let size: CGFloat
    private let spacing: CGFloat

    public init(_ tiles: [DebateTileKind], slots: Int = 5, size: CGFloat = 28, spacing: CGFloat = 6) {
        self.tiles = tiles
        self.slots = max(slots, tiles.count)
        self.size = size
        self.spacing = spacing
    }

    public var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<slots, id: \.self) { index in
                DebateTileView(index < tiles.count ? tiles[index] : nil, size: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenRow(tiles, slots: slots))
    }

    /// "Round 1 green, strong. Round 2 yellow, partly there. 3 rounds to go."
    public static func spokenRow(_ tiles: [DebateTileKind], slots: Int = 5) -> String {
        if tiles.isEmpty { return "No rounds played yet" }
        var parts = tiles.enumerated().map { "Round \($0.offset + 1) \(DebateTilePalette.spokenName($0.element))" }
        let left = slots - tiles.count
        if left > 0 { parts.append(left == 1 ? "1 round to go" : "\(left) rounds to go") }
        return parts.joined(separator: ". ")
    }
}
