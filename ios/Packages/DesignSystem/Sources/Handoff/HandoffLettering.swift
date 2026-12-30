import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Words as outlines, laid out once: each letter or word then moves by
/// itself, and a test knows where every one of them lands.
struct HandoffLettering: Equatable, Sendable {
    /// What moves as one.
    enum Pieces: Sendable { case letters, words }

    struct Piece: Equatable, Sendable {
        /// About its own middle.
        let outline: Path
        /// Its ink, in the block.
        let box: CGRect
        /// The first word after a full stop or a question mark, not counting
        /// the very first: whoever speaks takes a breath before it.
        let startsSentence: Bool

        var middle: CGPoint { CGPoint(x: box.midX, y: box.midY) }
    }

    struct Style: Equatable, Sendable {
        var size: CGFloat
        var weight: CGFloat
        /// Shares of the size.
        var tracking: CGFloat = 0
        var lineHeight: CGFloat = 1.25
        /// How much smaller a line may be set to stay on one line.
        var smallest: CGFloat = 1

        static let regular: CGFloat = 0, medium: CGFloat = 0.23, semibold: CGFloat = 0.3, bold: CGFloat = 0.4
    }

    let pieces: [Piece]
    /// Middle to middle, the block is as wide as it was given; every line is
    /// centred in it.
    let size: CGSize

    static let none = HandoffLettering(pieces: [], size: .zero)

    private init(pieces: [Piece], size: CGSize) {
        self.pieces = pieces
        self.size = size
    }

    init(_ text: String, _ style: Style, width: CGFloat, by unit: Pieces) {
        var size = style.size
        let natural = Self.width(text, style, size)
        if natural > width, natural * style.smallest <= width { size *= width / natural }
        let font = Self.font(size, style.weight)
        let lineHeight = size * style.lineHeight
        var pieces: [Piece] = [], y = (lineHeight - (font.ascender - font.descender)) / 2 + font.ascender
        var startsSentence = false
        let lines = Self.lines(text, style, size, width)
        for line in lines {
            let typeset = CTLineCreateWithAttributedString(Self.attributed(line, style, size))
            let long = CTLineGetTypographicBounds(typeset, nil, nil, nil) - Double(style.tracking * size)
            var x = (width - long) / 2
            if x < 0 { x = 0 }
            // One path for every character that moves by itself.
            let characters = Array(line.utf16)
            var owner = [Int](repeating: 0, count: characters.count), count = 0
            for i in characters.indices {
                if i > 0, unit == .letters || characters[i - 1] == 32 { count += 1 }
                owner[i] = count
            }
            var outlines = [Path](repeating: Path(), count: count + 1)
            for run in CTLineGetGlyphRuns(typeset) as? [CTRun] ?? [] {
                let n = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: n)
                var glyphs = [CGGlyph](repeating: 0, count: n), places = [CGPoint](repeating: .zero, count: n)
                var indices = [CFIndex](repeating: 0, count: n)
                CTRunGetGlyphs(run, all, &glyphs)
                CTRunGetPositions(run, all, &places)
                CTRunGetStringIndices(run, all, &indices)
                // The font it was really set in: a glyph may come from a
                // fallback.
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let set = attributes[kCTFontAttributeName] as! CTFont? ?? (font as CTFont)
                for k in 0..<n {
                    // Glyphs are drawn y up.
                    var place = CGAffineTransform(translationX: x + places[k].x, y: y - places[k].y).scaledBy(x: 1, y: -1)
                    guard let outline = CTFontCreatePathForGlyph(set, glyphs[k], &place) else { continue }
                    outlines[owner[min(indices[k], owner.count - 1)]].addPath(Path(outline))
                }
            }
            var previous: UInt16 = 0
            for i in characters.indices where i == 0 || owner[i] != owner[i - 1] {
                if i > 1 { previous = characters[i - 2] }
                if i > 1, previous == 46 || previous == 63 { startsSentence = true }
                let outline = outlines[owner[i]]
                guard !outline.isEmpty else { continue }
                let box = outline.boundingRect
                pieces.append(Piece(outline: outline.applying(.init(translationX: -box.midX, y: -box.midY)), box: box,
                                    startsSentence: startsSentence && !pieces.isEmpty))
                startsSentence = false
            }
            if let last = characters.last, last == 46 || last == 63 { startsSentence = true }
            y += lineHeight
        }
        self.pieces = pieces
        self.size = CGSize(width: width, height: CGFloat(lines.count) * lineHeight)
    }

    /// One line where it fits; else a line for each sentence; else as many
    /// words as fit.
    private static func lines(_ text: String, _ style: Style, _ size: CGFloat, _ width: CGFloat) -> [String] {
        // The rounding of a width that was shrunk to fit.
        let room = width + 0.5
        if self.width(text, style, size) <= room { return [text] }
        var sentences: [String] = [], sentence = ""
        for word in text.split(separator: " ") {
            sentence += (sentence.isEmpty ? "" : " ") + word
            if word.hasSuffix(".") || word.hasSuffix("?") { sentences.append(sentence); sentence = "" }
        }
        if !sentence.isEmpty { sentences.append(sentence) }
        return sentences.flatMap { sentence -> [String] in
            if self.width(sentence, style, size) <= room { return [sentence] }
            var lines: [String] = []
            for word in sentence.split(separator: " ").map(String.init) {
                if let last = lines.last, self.width(last + " " + word, style, size) <= room {
                    lines[lines.count - 1] = last + " " + word
                } else {
                    lines.append(word)
                }
            }
            return lines
        }
    }

    private static func width(_ text: String, _ style: Style, _ size: CGFloat) -> CGFloat {
        CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed(text, style, size)), nil, nil, nil)
            - style.tracking * size
    }

    private static func attributed(_ text: String, _ style: Style, _ size: CGFloat) -> NSAttributedString {
        // The kit's lines are typed with straight apostrophes in the code and
        // drawn with curly ones, as in the pictures.
        NSAttributedString(string: text.replacingOccurrences(of: "'", with: "\u{2019}"),
                           attributes: [.font: font(size, style.weight), .kern: style.tracking * size])
    }

    #if canImport(UIKit)
    private static func font(_ size: CGFloat, _ weight: CGFloat) -> UIFont { .systemFont(ofSize: size, weight: .init(weight)) }
    #else
    private static func font(_ size: CGFloat, _ weight: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .init(weight)) }
    #endif
}
