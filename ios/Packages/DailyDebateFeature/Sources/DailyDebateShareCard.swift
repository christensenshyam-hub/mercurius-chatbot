import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DesignSystem
import NetworkingKit
#if os(macOS)
import AppKit
#endif

/// The picture a student can share after a Daily Debate: a 4:5 card (540×675
/// pt, rendered at 2x → 1080×1350 px), the `LessonShareCard` pattern.
///
/// It shows the number, the tiles, the score, the debate streak, a still
/// celebrating Merc and the short link: never the topic, the side or a word
/// the student wrote. Everything is pinned so the PNG is the same on every
/// device: fixed colours (adaptive tokens resolve against the renderer's
/// traits, not the app's), the fixed tile colours, the rounded system face.
struct DailyDebateShareCard: View {
    static let pointSize = CGSize(width: 540, height: 675)
    static let renderScale: CGFloat = 2

    let number: Int
    let tiles: [DailyDebateTile]
    let score: Int
    let streak: Int

    private static let ink = Color.white
    /// The panel behind the tiles: Night's dark surface, fixed (the tile
    /// contrast test checks the fills against it).
    private static let panel = Color(red: 0x12 / 255, green: 0x16 / 255, blue: 0x41 / 255)

    var body: some View {
        ZStack {
            Rectangle().fill(BrandGradient.merc)

            VStack(spacing: 0) {
                Text("DAILY DEBATE #\(number)")
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .tracking(3)
                    .foregroundStyle(Self.ink.opacity(0.92))
                    .padding(.top, 48)

                ZStack {
                    Circle()
                        .fill(Self.ink.opacity(0.14))
                        .frame(width: 200, height: 200)
                    Merc(state: .celebrate, size: 170, ambient: false)
                        .offset(y: 4)
                }
                .padding(.top, 18)

                VStack(spacing: 18) {
                    DebateTileRow(tiles.kinds, size: 62, spacing: 12)
                    Text("\(score)/100")
                        .font(.system(size: 56, weight: .black, design: .rounded))
                        .foregroundStyle(Self.ink)
                    if streak > 0 {
                        Text("🔥 \(DailyDebateCopy.streak(streak))")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(Self.ink.opacity(0.9))
                    }
                }
                .padding(.vertical, 26)
                .padding(.horizontal, 30)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Self.panel))
                .padding(.top, 18)

                Spacer(minLength: 12)

                Text("trymercurius.com/get")
                    .font(.system(size: 19, weight: .heavy, design: .rounded))
                    .foregroundStyle(BrandColor.mercViolet)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Self.ink))
                    .padding(.bottom, 40)
            }
        }
        .frame(width: Self.pointSize.width, height: Self.pointSize.height)
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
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
