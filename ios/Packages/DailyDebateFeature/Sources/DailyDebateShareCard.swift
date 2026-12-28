import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DesignSystem
import NetworkingKit
#if os(macOS)
import AppKit
#endif

/// The picture a student can share after a Daily Debate: a 4:5 card (540×675
/// pt, rendered at 2x → 1080×1350 px), the website's own (`paintCard` in its
/// `marketing/debate.js`), line for line.
///
/// It shows the number, the tiles, the score, the debate streak, Mars
/// cheering (still, and the same for every score) and the short link: never
/// the topic, the side or a word the student wrote. Everything is pinned so
/// the PNG is the same on every device: fixed colours (adaptive tokens
/// resolve against the renderer's traits, not the app's), the fixed tile
/// colours, the system serif where the website has its own.
struct DailyDebateShareCard: View {
    static let pointSize = CGSize(width: 540, height: 675)
    static let renderScale: CGFloat = 2

    let number: Int
    let tiles: [DailyDebateTile]
    let score: Int
    let streak: Int

    var body: some View {
        ZStack(alignment: .top) {
            FaceOff.night
            Circle()
                .fill(RadialGradient(stops: Self.glow, center: .center, startRadius: 0, endRadius: 210))
                .frame(width: 420, height: 420)
                .position(x: 270, y: 150)
            Circle()
                .stroke(FaceOff.hex(0x1C2A66), lineWidth: 1.5)
                .frame(width: 380, height: 380)
                .position(x: 570, y: -30)
            // His picture is 230 by 320 with air around him: 0.635 of it.
            CastPicture(.mars, .debate(.finish), visible: 280 * 0.635)
                .position(x: 270, y: 20 + 304 * 0.635 - 140 * 0.635)
            line(Text("Mercurius \(DailyDebateCopy.name)").font(.system(size: 32, weight: .bold, design: .serif))
                .foregroundStyle(FaceOff.ink), baseline: 250)
            line(Text("#\(number)").font(.system(size: 32, weight: .semibold, design: .serif).italic())
                .foregroundStyle(FaceOff.periwinkle), baseline: 290)
            HStack(spacing: 12) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                    RoundedRectangle(cornerRadius: 13)
                        .fill(DebateTilePalette.fill(tile.kind))
                        .overlay {
                            ShareMark(kind: tile.kind)
                                .stroke(DebateTilePalette.ink, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        }
                        .frame(width: 75, height: 75)
                }
            }
            .padding(.top, 325)
            line(Text("\(score)").font(.system(size: 75, weight: .bold, design: .serif)).foregroundStyle(FaceOff.ink)
                + Text(DailyDebateCopy.scoreOf).font(.system(size: 32, weight: .semibold, design: .serif))
                .foregroundStyle(FaceOff.ink2), baseline: 505)
            if streak > 0 {
                line(Text(DailyDebateCopy.debateStreak(streak)).font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(FaceOff.gold), baseline: 550)
            }
            line(Text("trymercurius.com/get").font(.system(size: 20, weight: .semibold))
                .foregroundStyle(FaceOff.ink2), baseline: 625)
        }
        .frame(width: Self.pointSize.width, height: Self.pointSize.height)
        .clipped()
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
    }

    /// The website's light: orange at 0.45 to red at 0.12, then to nothing. Its
    /// canvas mixes a colour and its opacity apart where SwiftUI mixes them
    /// together (browner), so the steps between are written out.
    private static let glow: [Gradient.Stop] = (0...20).map { step in
        let place = Double(step) / 20, mix = min(place / 0.6, 1)
        let color = Color(red: (255 - 49 * mix) / 255, green: (106 - 77 * mix) / 255, blue: (61 + 24 * mix) / 255)
        return .init(color: color.opacity(place < 0.6 ? 0.45 - 0.33 * mix : 0.3 * (1 - place)), location: place)
    }

    /// A centred line of words standing on `baseline`.
    private func line(_ text: Text, baseline: CGFloat) -> some View {
        text.alignmentGuide(.top) { $0[.firstTextBaseline] - baseline }
    }

    // MARK: - Rendering

    /// The card as a share-sheet item plus the thumbnail `SharePreview` shows.
    @MainActor
    func renderShareable() -> (item: DailyDebateShareImage, preview: Image)? {
        guard let cgImage = render(), let png = Self.png(from: cgImage) else { return nil }
        return (DailyDebateShareImage(png: png), Image(decorative: cgImage, scale: Self.renderScale))
    }

    /// PNG bytes at 1080×1350 px, or nil if the renderer fails.
    @MainActor
    func pngData() -> Data? {
        render().flatMap(Self.png(from:))
    }

    @MainActor
    private func render() -> CGImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = Self.renderScale
        return renderer.cgImage
    }

    private static func png(from cgImage: CGImage) -> Data? {
        #if os(iOS)
        return UIImage(cgImage: cgImage).pngData()
        #elseif os(macOS)
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
        #else
        return nil
        #endif
    }
}

/// The website's marks, stroke for stroke: a check, a dash, a cross.
private struct ShareMark: Shape {
    let kind: DebateTileKind

    func path(in rect: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + x, y: rect.midY + y) }
        return Path { path in
            switch kind {
            case .green: path.addLines([at(-18, 1.5), at(-5.5, 14), at(20, -13)])
            case .yellow: path.addLines([at(-17, 0), at(17, 0)])
            case .gray:
                path.addLines([at(-12, -12), at(12, 12)])
                path.addLines([at(12, -12), at(-12, 12)])
            }
        }
    }
}

/// Shares the exact rendered PNG.
struct DailyDebateShareImage: Transferable, Sendable {
    let png: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Mercurius Daily Debate.png")
    }
}

#if DEBUG
#Preview("Share card") {
    DailyDebateShareCard(number: 14, tiles: [.green, .yellow, .green, .gray, .green], score: 73, streak: 6)
        .scaleEffect(0.6)
}
#endif
