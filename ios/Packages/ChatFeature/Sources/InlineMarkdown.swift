import DesignSystem
import SwiftUI

/// Inline Markdown (emphasis, code, links) for the lesson cards' `Text`.
///
/// `Text(_: String)` shows a string verbatim, so a key idea the model wrote as
/// "**Hallucination** is…" printed its asterisks. The cards render through
/// this instead: inline syntax only, whitespace kept, and the text unchanged
/// if it doesn't parse. The same rules as the Mac's `nightInlineMarkdown`.
/// Formulas and math go through `NotationText`, so a card, a practice
/// question and Study write them as the chat does.
public enum InlineMarkdown {
    public static func attributed(_ text: String) -> AttributedString {
        let shown = NotationText.display(text)
        return (try? AttributedString(markdown: shown,
                                      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(shown)
    }

    /// The words as drawn, without Markdown marks, for a one-line `Text`.
    static func plain(_ text: String) -> String {
        String(attributed(text).characters)
    }

    /// The words without Markdown, for VoiceOver (so it doesn't read "star
    /// star"), with formulas and exponents spelled out ("H 2 O", "x squared").
    public static func spoken(_ text: String) -> String {
        NotationText.spoken(plain(text))
    }

    /// A reply's words as its Markdown draws them, for VoiceOver: no heading,
    /// bullet or quote marks, rules or code fences, and a table row as its
    /// cells. A numbered list keeps its numbers, which are drawn too.
    static func plainBlocks(_ text: String) -> String {
        let lines = NotationText.display(text)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        var paragraph: [String] = []
        func endParagraph() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: "\n")
            let parsed = try? AttributedString(markdown: joined,
                                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            out.append(parsed.map { String($0.characters) } ?? joined)
            paragraph = []
        }
        var isCode = false
        var isTable = false
        for line in lines {
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                endParagraph()
                isCode.toggle()
                isTable = false
            } else if isCode {
                out.append(line)
            } else if line.isEmpty || line.wholeMatch(of: #/[-*_=](?: *[-*_=]){2,}/#) != nil {
                endParagraph()
                isTable = false
            } else if line.contains("|"), line.wholeMatch(of: #/[|:\- ]*-[|:\- ]*/#) != nil, let header = paragraph.last {
                paragraph[paragraph.count - 1] = cells(of: header)
                isTable = true
            } else if isTable, line.contains("|") {
                paragraph.append(cells(of: line))
            } else {
                paragraph.append(line.replacing(#/^(?:#{1,6} +|> ?|[-*+] +)+/#, with: ""))
            }
        }
        endParagraph()
        return out.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func cells(of row: String) -> String {
        row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// `spoken` for a whole reply or a block of one.
    static func spokenBlocks(_ text: String) -> String {
        NotationText.spoken(plainBlocks(text))
    }

    /// VoiceOver's words for a block of a reply that holds a formula or an
    /// exponent. Nil: its own reading will do, or the reply is still coming
    /// (its row says only that Merc is replying, and working the words out
    /// for every delta is the costliest part of a stream).
    static func blockLabel(_ text: String, isFinished: Bool) -> String? {
        guard isFinished else { return nil }
        let plain = plainBlocks(text)
        let words = NotationText.spoken(plain)
        return words == plain ? nil : words
    }
}

extension View {
    /// VoiceOver's words for a one-paragraph `text` with a formula or an
    /// exponent in it. Any other text keeps its own reading (and its links).
    func speaksNotation(in text: String) -> some View {
        let words = InlineMarkdown.spoken(text)
        return modifier(SpokenLabel(words: words == InlineMarkdown.plain(text) ? nil : words))
    }

    /// The same for a block of a reply drawn as full Markdown, once the reply
    /// is finished.
    func speaksNotation(inBlock text: String, isFinished: Bool) -> some View {
        modifier(SpokenLabel(words: InlineMarkdown.blockLabel(text, isFinished: isFinished)))
    }
}

/// Replaces what VoiceOver reads when there are `words`.
private struct SpokenLabel: ViewModifier {
    let words: String?

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            // One path, so a first formula never rebuilds the text's view.
            content.accessibilityLabel(Text(verbatim: words ?? ""), isEnabled: words != nil)
        } else if let words {
            // iOS 17 has no way to leave a label out. The words come once,
            // when the reply is finished.
            content.accessibilityLabel(words)
        } else {
            content
        }
    }
}
