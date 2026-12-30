#if os(macOS)
import ImageIO
import PDFKit
import SwiftUI
import Testing
@testable import DesignSystem

/// The certificate, on screen and printed, stays as it is when the iPhone's
/// screens go white (docs/white-ui/PLAN.md, Q9). The pictures it is held to
/// are from e88af178: if this fails, fix the certificate, not the pictures.
@Suite("The certificate is what it was")
@MainActor
struct CertificatePictureTests {
    private static let name = "Alexandria Montgomery-Vasquez", date = "October 21, 2026"

    @Test("The same certificate on screen", arguments: CertificateKind.allCases)
    func screen(kind: CertificateKind) throws {
        let renderer = ImageRenderer(content: CertificateView(kind: kind, name: Self.name, dateText: Self.date))
        renderer.scale = 2
        let pixels = try Pixels(#require(renderer.cgImage))
        #expect(pixels.width == 1584 && pixels.height == 1224)
        let changes = try pixels.changes(from: Pixels(kept: "certificate-\(kind)"))
        #expect(changes == nil)
    }

    /// The PDF leaves the paper to the paper, so it is drawn on the screen's.
    @Test("The same certificate in print", arguments: CertificateKind.allCases)
    func print(kind: CertificateKind) throws {
        let data = try #require(CertificatePDF.data(kind: kind, name: Self.name, dateText: Self.date))
        let page = try #require(PDFDocument(data: data)?.page(at: 0)?.pageRef)
        let pixels = try Pixels(width: 1584, height: 1224) { context in
            context.setFillColor(CGColor(srgbRed: 0xFD / 255, green: 0xFD / 255, blue: 0xFB / 255, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1584, height: 1224))
            context.scaleBy(x: 2, y: 2)
            context.drawPDFPage(page)
        }
        let changes = try pixels.changes(from: Pixels(kept: "certificate-\(kind)-print"))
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
