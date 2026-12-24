import Foundation

/// The one way the app writes formulas and math (docs/r2-fixes/NOTATION.md):
/// plain Unicode text, so a chat reply, a card, a practice question, Study
/// and a History row draw the same thing. Every surface that shows text a
/// model wrote passes it through here just before drawing it; saved text
/// stays as it came, so an old "N2" is put right on screen without touching
/// the store.
///
/// Code, links, `[SOURCE: …]` tags and money are left alone.
public enum NotationText {
    // MARK: - Finished text

    /// A whole field or message in the contract.
    public static func display(_ text: String) -> String {
        guard NotationRules.mayNeedWork(text) else { return text }
        let key = text as NSString
        if let known = cache.object(forKey: key) { return known as String }
        let out = NotationRules.normalize(text)
        cache.setObject(out as NSString, forKey: key, cost: key.length)
        return out
    }

    /// Finished texts only: the growing pieces of a reply would push them out.
    /// `NSCache` is documented as thread-safe.
    nonisolated(unsafe) static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.totalCostLimit = 400_000
        return cache
    }()

    // MARK: - A reply as it arrives

    /// A chat reply. Finished, it is `display`: the same words as in Copy,
    /// VoiceOver and History. While it streams it goes line by line: a line is
    /// put in the contract once, when it is complete, and judged by itself and
    /// what came before it, so nothing already drawn changes while later text
    /// arrives. The end may settle one kind of thing once: a formula outside
    /// the common ones ("CuBr2") written before the first word that says this
    /// is chemistry. The line still being written stays as typed, apart from
    /// LaTeX that has already closed and stars between numbers.
    public static func reply(_ text: String, streaming: Bool) -> String {
        guard streaming else { return display(text) }
        guard NotationRules.mayNeedWork(text), text.utf16.count <= NotationRules.maxLength else { return text }
        var fold = memo.start(for: text)
        var lines = NotationRules.lines(String(text.unicodeScalars.dropFirst(fold.consumed)))
        // The last piece has no line break yet.
        let open = lines.removeLast()
        for line in lines { fold.take(line) }
        memo.keep(fold, of: text)
        return fold.finish(open: open)
    }

    /// The lines of a reply taken so far.
    struct Fold {
        /// Unicode scalars of the source used up, line breaks included.
        var consumed = 0
        /// Their text in the contract, a line break after each.
        var output = ""
        /// Lines of a span or code block that hasn't closed yet, as typed.
        var held: [String] = []
        private var lastLine = ""
        private var seesBlockMarker = false

        mutating func take(_ line: String) {
            consumed += line.unicodeScalars.count + 1
            held.append(line)
            if !Self.isOpen(held) { settle() }
        }

        private mutating func settle() {
            let source = held.joined(separator: "\n")
            held = []
            seesBlockMarker = seesBlockMarker || NotationRules.blockMarker.matches(source)
            let text = NotationRules.normalize(source, before: output)
            let lines = NotationRules.lines(text)
            // Two steps on neighbouring lines run together in Markdown.
            if !seesBlockMarker, NotationRules.isStep(lastLine), NotationRules.isStep(lines[0]) { output += "\n" }
            output += text + "\n"
            let isCode = source.contains("```") || source.contains("~~~")
            lastLine = isCode ? "" : lines[lines.count - 1]
        }

        /// The reply so far, with its last line `open`.
        func finish(open: String) -> String {
            output + (held.isEmpty ? NotationRules.openLine(open) : (held + [open]).joined(separator: "\n"))
        }

        /// Longest display math a model writes. Past it, or past a blank line,
        /// the opening mark was a stray one ("a dinner rated $$").
        private static let spanLimit = 12

        /// A code block still waiting for its end, or display math or an
        /// aligned block that may yet close. `\(` closes on its own line or
        /// is a stray mark, so it holds nothing past it.
        private static func isOpen(_ lines: [String]) -> Bool {
            let text = lines.joined(separator: "\n")
            func count(_ mark: String) -> Int { text.components(separatedBy: mark).count - 1 }
            for fence in ["```", "~~~"] where text.contains(fence) {
                if lines.filter({ $0.trimmingCharacters(in: .whitespaces).hasPrefix(fence) }).count % 2 == 1 { return true }
                if count(fence) > 0 { return false }
            }
            let isBlank = lines.last?.allSatisfy(\.isWhitespace) ?? false
            guard !isBlank, lines.count <= spanLimit else { return false }
            if text.contains("$$"), count("$$") % 2 == 1 { return true }
            guard text.contains("\\") else { return false }
            return count("\\[") > count("\\]") || count("\\begin{") > count("\\end{")
        }
    }

    /// The reply being streamed, so each delta only works on its new lines.
    private final class Memo: @unchecked Sendable {
        private let lock = NSLock()
        private var source = ""
        private var fold = Fold()

        func start(for text: String) -> Fold {
            lock.lock()
            defer { lock.unlock() }
            return !source.isEmpty && text.hasPrefix(source) ? fold : Fold()
        }

        func keep(_ fold: Fold, of text: String) {
            lock.lock()
            defer { lock.unlock() }
            source = String(text.unicodeScalars.prefix(fold.consumed))
            self.fold = fold
        }
    }
    private static let memo = Memo()

    // MARK: - VoiceOver

    /// `text` as VoiceOver should say it: "SO₄²⁻" as "S O 4 2 minus", "x²" as
    /// "x squared", "10⁻³" as "10 to the minus 3", "H₂O" as "H 2 O".
    public static func spoken(_ text: String) -> String {
        let shown = display(text)
        guard shown.unicodeScalars.contains(where: { spokenMarks.contains($0) }) else { return shown }
        return NotationSpeech.words(shown)
    }

    private static let spokenMarks = CharacterSet(charactersIn: "₀₁₂₃₄₅₆₇₈₉₊₋₍₎ₐₑᵢⱼₖₘₙₒₜₓ⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁽⁾ⁿⁱˣ×·÷−±√∛≤≥≠≈→⇌↔∝ᵃᵇᶜᵈᵉᶠᵍʰʲᵏˡᵐᵒᵖʳˢᵗᵘᵛʷʸᶻ^")
}

/// The spoken form of text that is already in the contract.
enum NotationSpeech {
    private static let supers = "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻ"
    private static let subs = "₀₁₂₃₄₅₆₇₈₉₊₋₍₎ₐₑᵢⱼₖₘₙₒₜₓ"
    /// A formula: element symbols and groups, with at least one subscript, or
    /// a charge after it. "NaCl" alone is said as written.
    private static let formula = Pattern(
        #"(?<![A-Za-z])((?:[A-Z][a-z]?[₀-₉]{0,3}|\((?:[A-Z][a-z]?[₀-₉]{0,3}){1,6}\)[₀-₉]{0,3}){1,12})([⁰¹²³⁴⁵⁶⁷⁸⁹]?[⁺⁻](?!["# + supers + #"]))?(?![a-z])"#)
    private static let electron = Pattern(#"(?<![A-Za-z])e([⁺⁻])(?!["# + supers + "])")
    private static let logBase = Pattern("log([" + subs + "]+)")
    private static let subscriptRun = Pattern("([" + subs + "]+)")
    private static let superscriptRun = Pattern("([" + supers + "]+)")
    private static let writtenPower = Pattern(#"\^\(([^()]*)\)"#)
    private static let negative = Pattern(#"(^|[\s(=×÷/·])−(?=\S)"#)
    private static let rootSign = Pattern(#"([√∛])"#)
    private static let spaces = Pattern(#" {2,}"#)
    private static let spaceAtBreak = Pattern(#" *\n *"#)
    private static let spaceBeforeMark = Pattern(#" +([,.;:!?)])"#)
    private static let symbol = Pattern(#"[A-Z][a-z]?|\(|\)|[₀-₉]+"#)

    private static let signs: [(String, String)] = [
        ("×", "times"), ("·", "times"), ("÷", "divided by"), ("−", "minus"), ("±", "plus or minus"),
        ("≤", "is at most"), ("≥", "is at least"), ("≠", "is not equal to"), ("≈", "is about"),
        ("⇌", "in equilibrium with"), ("↔", "goes both ways with"), ("∝", "is proportional to"),
    ]

    static func words(_ text: String) -> String {
        let chemistry = NotationRules.isChemistry(text)
        var s = formula.replace(in: text) { m in
            let charge = m[2]
            guard m[1].contains(where: { subs.contains($0) }) || !charge.isEmpty,
                  NotationRules.parseFormula(m[1]) != nil else { return m[0] }
            return " " + spell(m[1]) + (charge.isEmpty ? "" : " " + plain(charge)) + " "
        }
        s = electron.replace(in: s) { "e " + plain($0[1]) }
        s = logBase.replace(in: s) { "log base \(digits($0[1])) of " }
        s = superscriptRun.replace(in: s) { power(plain($0[1])) }
        s = writtenPower.replace(in: s) { power($0[1]) }
        s = subscriptRun.replace(in: s) { " sub \(digits($0[1]))" }
        s = rootSign.replace(in: s) { $0[1] == "√" ? "square root of " : "cube root of " }
        s = negative.replace(in: s) { $0[1] + "minus " }
        for (sign, words) in signs { s = s.replacingOccurrences(of: sign, with: " \(words) ") }
        s = s.replacingOccurrences(of: "→", with: chemistry ? " yields " : " gives ")
        s = s.replacingOccurrences(of: ")/(", with: ") over (")
        s = spaceBeforeMark.replace(in: spaces.replace(in: s) { _ in " " }) { $0[1] }
        s = spaceAtBreak.replace(in: s) { _ in "\n" }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// "Ca(OH)₂" → "C a O H 2"
    private static func spell(_ formula: String) -> String {
        symbol.ranges(in: formula).compactMap { range in
            let part = (formula as NSString).substring(with: range)
            if part == "(" || part == ")" { return nil }
            if part.allSatisfy({ subs.contains($0) }) { return digits(part) }
            return part.map(String.init).joined(separator: " ")
        }.joined(separator: " ")
    }

    private static func digits(_ run: String) -> String {
        String(run.map { NotationRules.fromSub[$0] ?? $0 })
    }

    /// "²⁻" → "2 minus"
    private static func plain(_ run: String) -> String {
        run.map { c in
            switch NotationRules.fromSup[c] ?? c {
            case "+": return " plus "
            case "-", "−": return " minus "
            case let other: return String(other)
            }
        }.joined().replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func power(_ exponent: String) -> String {
        switch exponent {
        case "2": return " squared"
        case "3": return " cubed"
        default: return " to the \(exponent)"
        }
    }
}
