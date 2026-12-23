import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// "Mercurius" in the app's rounded heavy face, as outlines, so the dot over
/// the i can be left out and its exact place is known.
struct FirstLightWordmark: Equatable {
    static let text = "Mercurius"

    let size: CGSize
    /// Every letter, the i without its dot.
    let letters: Path
    let dot: Path

    static func == (a: FirstLightWordmark, b: FirstLightWordmark) -> Bool { a.size == b.size }

    init(fontSize: CGFloat) {
        let font = Self.font(fontSize)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: Self.text, attributes: [.font: font]))
        var letters = Path(), dot = Path()
        let i = Self.text.distance(from: Self.text.startIndex, to: Self.text.firstIndex(of: "i") ?? Self.text.startIndex)
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: count)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var places = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &places)
            CTRunGetStringIndices(run, all, &indices)
            for k in 0..<count {
                // Glyphs are drawn y up.
                var place = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: places[k].x, y: places[k].y)
                guard let outline = CTFontCreatePathForGlyph(font as CTFont, glyphs[k], &place) else { continue }
                guard indices[k] == i else { letters.addPath(Path(outline)); continue }
                let parts = Self.parts(of: outline)
                guard let top = parts.min(by: { $0.boundingBoxOfPath.midY < $1.boundingBoxOfPath.midY }), parts.count > 1 else {
                    // One piece: the glint lands where a dot would be.
                    letters.addPath(Path(outline))
                    let box = outline.boundingBoxOfPath
                    dot.addEllipse(in: CGRect(x: box.minX, y: box.minY, width: box.width, height: box.width))
                    continue
                }
                dot.addPath(Path(top))
                for part in parts where part !== top { letters.addPath(Path(part)) }
            }
        }
        var whole = letters
        whole.addPath(dot)
        let box = whole.boundingRect
        let toOrigin = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        size = box.size
        self.letters = letters.applying(toOrigin)
        self.dot = dot.applying(toOrigin)
    }

    #if canImport(UIKit)
    private static func font(_ size: CGFloat) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: .heavy)
        return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
    }
    #else
    private static func font(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .heavy)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }
    #endif

    /// The closed outlines a glyph is made of.
    private static func parts(of outline: CGPath) -> [CGPath] {
        var parts: [CGMutablePath] = []
        outline.applyWithBlock { element in
            let p = element.pointee.points
            if element.pointee.type == .moveToPoint { parts.append(CGMutablePath()) }
            guard let part = parts.last else { return }
            switch element.pointee.type {
            case .moveToPoint: part.move(to: p[0])
            case .addLineToPoint: part.addLine(to: p[0])
            case .addQuadCurveToPoint: part.addQuadCurve(to: p[1], control: p[0])
            case .addCurveToPoint: part.addCurve(to: p[2], control1: p[0], control2: p[1])
            case .closeSubpath: part.closeSubpath()
            @unknown default: break
            }
        }
        return parts
    }
}
