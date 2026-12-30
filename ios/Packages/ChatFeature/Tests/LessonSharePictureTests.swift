#if os(macOS)
import AppKit
import ImageIO
import SwiftUI
import Testing
@testable import ChatFeature
@testable import DesignSystem

/// The picture shared after a lesson keeps its dark look when the iPhone's
/// screens go white (docs/white-ui/PLAN.md, Q9): it matches what students
/// have already shared. The picture it is held to is from e88af178: if this
/// fails, fix the card, not the picture.
@Suite("The lesson share picture is what it was")
@MainActor
struct LessonSharePictureTests {
    @Test("The same picture")
    func picture() throws {
        // The card is painted in the front screen's theme: a lesson's, Merc's.
        final class Screen {}
        let screen = ObjectIdentifier(Screen.self)
        FrontBrandTheme.shared.change { $0.show(.merc, by: screen) }
        defer { FrontBrandTheme.shared.change { $0.hide(screen) } }
        let card = LessonShareCard(lessonTitle: "Reward hacking & specification gaming", unitLabel: "UNIT 01", lessonNumber: 3)
        let png = try #require(card.pngData())
        let image = try #require(NSBitmapImageRep(data: png)?.cgImage)
        let pixels = try Pixels(image)
        #expect(pixels.width == 1080 && pixels.height == 1350)
        let changes = try pixels.changes(from: Pixels(kept: "lesson-share"))
        #expect(changes == nil)
    }
}

/// A picture in sRGB, 8 bits a channel, whatever display this Mac has.
private struct Pixels {
    let width: Int
    let height: Int
    /// r, g, b, x for each pixel, the top row first.
    let bytes: [UInt8]

    /// `draw` paints `width` by `height` pixels.
    init(width: Int, height: Int, draw: (CGContext) -> Void) throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        draw(context)
        let data = try #require(context.data)
        self.width = width
        self.height = height
        bytes = [UInt8](UnsafeRawBufferPointer(start: data, count: width * height * 4))
    }

    init(_ image: CGImage) throws {
        try self.init(width: image.width, height: image.height) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    /// The picture made at e88af178, kept beside this module's tests (not in
    /// them, where the package would ask what it is for).
    init(kept name: String) throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestPictures/\(name).png")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil), "no \(url.path)")
        try self.init(#require(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    /// The mean colour of each `cell` by `cell` pixels, row by row.
    private func means(cell: Int) -> [[Int]] {
        var means: [[Int]] = []
        for top in stride(from: 0, to: height, by: cell) {
            for left in stride(from: 0, to: width, by: cell) {
                let rows = top..<min(top + cell, height), columns = left..<min(left + cell, width)
                var sum = [0, 0, 0]
                for y in rows {
                    for x in columns {
                        let at = (y * width + x) * 4
                        for channel in 0..<3 { sum[channel] += Int(bytes[at + channel]) }
                    }
                }
                means.append(sum.map { $0 / (rows.count * columns.count) })
            }
        }
        return means
    }

    /// What changed from `was`: nothing, when the two are the same picture.
    ///
    /// The renderer rounds a pixel up or down by one from run to run, so two
    /// levels of 255 are let go. Text is smoothed a little differently from
    /// one macOS to the next, so pixel by pixel holds only on the one that
    /// made the kept picture. Anywhere else, the mean of each 54 px square.
    func changes(from was: Pixels) -> String? {
        guard width == was.width, height == was.height else { return "\(width) by \(height) px" }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if system.majorVersion == 27, system.minorVersion == 2 {
            let changed = (0..<width * height).filter { pixel in
                (0..<3).contains { abs(Int(bytes[pixel * 4 + $0]) - Int(was.bytes[pixel * 4 + $0])) > 2 }
            }
            guard let first = changed.first else { return nil }
            return "\(changed.count) pixels, the first at \(first % width), \(first / width)"
        }
        let changed = zip(means(cell: 54), was.means(cell: 54)).filter { now, then in
            zip(now, then).contains { abs($0 - $1) > 4 }
        }
        return changed.isEmpty ? nil : "\(changed.count) squares, the first \(changed[0].1) and now \(changed[0].0)"
    }
}
#endif
