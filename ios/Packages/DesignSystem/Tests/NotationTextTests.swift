import Foundation
import Testing
@testable import DesignSystem

/// The Swift half of the notation contract. Both files are the server's own
/// (tests/fixtures/notation), read from the repo, never copied.
struct NotationFixture: Decodable {
    struct Line: Decodable, Sendable {
        let id: String?
        let raw: String
        let text: String
    }
    let strings: [Line]

    static func load(_ name: String) throws -> [Line] {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("tests/fixtures/notation/\(name).json"))
        return try JSONDecoder().decode(NotationFixture.self, from: data).strings
    }
}

@Suite("One notation: the contract's strings")
struct NotationContractTests {
    @Test("Each shared string becomes the contract, and the contract stays put")
    func sharedStrings() throws {
        let strings = try NotationFixture.load("strings")
        #expect(strings.count == 13)
        for line in strings {
            #expect(NotationText.display(line.raw) == line.text, "\(line.id ?? "")")
            #expect(NotationText.display(line.text) == line.text, "\(line.id ?? "")")
        }
    }

    @Test("The port answers what lib/notation.js answers")
    func parity() throws {
        let strings = try NotationFixture.load("parity")
        #expect(strings.count > 150)
        for line in strings {
            #expect(NotationRules.normalize(line.raw) == line.text, "\(line.raw)")
        }
    }

    @Test("Code, links and money are left alone")
    func protected() {
        for text in ["Run `x^2 <= 5` first.", "```\nH2O -> x^2\n```", "See https://a.example/H2O_2?q=x^2 now",
                     "It costs $5 and $10.", "[SOURCE: H2O notes]", "[H2O](https://a.example/H2O)".replacingOccurrences(of: "[H2O]", with: "[water]")] {
            #expect(NotationText.display(text) == text)
        }
    }
}

@Suite("One notation: a reply as it streams")
struct NotationStreamTests {
    private let reply = """
    CuBr2 comes first.
    Water is H2O.

    \\[
    \\frac{1}{2} + x^2
    \\]
    3x + 7 = 22
    3x = 15
    Then $5 and `x^2`:

    ```
    H2O -> x^2
    ```
    CuBr2 again, and \\(x^2\\) with 10^-3 at the end.
    """

    private func snapshots(_ text: String) -> [String] {
        text.indices.map { NotationText.reply(String(text[...$0]), streaming: true) }
    }

    @Test("A finished line never changes again while streaming; at the end only a formula judged by the whole may settle")
    func settledLinesStay() {
        let shots = snapshots(reply)
        let end = NotationText.reply(reply, streaming: false)
        // Only the line being written (or a span still open) may change.
        for (shot, next) in zip(shots, shots.dropFirst()) {
            let settled = shot.lastIndex(of: "\n").map { String(shot[...$0]) } ?? ""
            let opened = settled.range(of: "\\[") ?? settled.range(of: "```", options: .backwards)
            let kept = opened.map { String(settled[..<$0.lowerBound]) } ?? settled
            #expect(next.hasPrefix(kept))
        }
        #expect(shots.last?.hasPrefix("CuBr2 comes first.\nWater is H₂O.\n\n1/2 + x²\n3x + 7 = 22\n\n3x = 15\n") == true)
        #expect(end.hasPrefix("CuBr₂ comes first.\nWater is H₂O.\n\n1/2 + x²\n3x + 7 = 22\n\n3x = 15\n"))
        #expect(end.contains("```\nH2O -> x^2\n```"))
        #expect(end.hasSuffix("CuBr₂ again, and x² with 10⁻³ at the end."))
    }

    @Test("A finished reply is what Copy, VoiceOver and History show")
    func finishedIsDisplay() throws {
        var texts = [reply, "Mix CuBr2 with KOH.\n\nThe reaction makes Cu(OH)2 and KBr, so CuBr2 is used up.",
                     "PH3 is one.\n\nIt is a molecule with 3 H atoms.", "A dinner rated $$ is cheap.\n\nWater is H2O."]
        texts += try NotationFixture.load("parity").map(\.raw)
        for text in texts {
            #expect(NotationText.reply(text, streaming: false) == NotationText.display(text), "\(text)")
        }
    }

    @Test("While a product is typed its stars are never Markdown's",
          arguments: ["So 2*3*4 = 24 g.", "Then n*3*x is 24, and 2*(3+1)*x too."])
    func starsWhileStreaming(line: String) throws {
        for shot in snapshots(line) {
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let drawn = try AttributedString(markdown: shot, options: options)
            let isEmphasised = drawn.runs.contains { $0.inlinePresentationIntent != nil }
            #expect(!isEmphasised, "\(shot)")
            #expect(!String(drawn.characters).contains("23"), "\(shot)")
        }
        #expect(!NotationText.reply(line, streaming: true).contains("*"))
    }

    @Test("A stray opening mark doesn't hold back the lines after it", arguments: [
        "A dinner rated $$ is cheap.\n\nWater is H2O.\n",
        "Use \\(x = 2 and go on.\nWater is H2O.\n",
        "It opens \\[ and never closes.\n\nWater is H2O.\n",
        "A \\begin{ alone.\n\nWater is H2O.\n",
        "Rated $$\n" + String(repeating: "word\n", count: 14) + "Water is H2O.\n",
    ])
    func strayMarks(text: String) {
        #expect(NotationText.reply(text, streaming: true).contains("H₂O"))
    }

    @Test("Display math over several lines still waits for its end, and code for any length")
    func heldSpans() {
        let math = "\\[\nx^2\n+ y^2\n"
        #expect(NotationText.reply(math, streaming: true) == math)
        #expect(NotationText.reply(math + "\\]\n", streaming: true).contains("x²"))
        let code = "```\n" + String(repeating: "x^2\n\n", count: 20)
        #expect(NotationText.reply(code, streaming: true) == code)
    }

    @Test("Windows line breaks settle like any other")
    func windowsLineBreaks() {
        #expect(NotationText.reply("Water is H2O.\r\nSo x^2", streaming: true) == "Water is H₂O.\r\nSo x^2")
    }

    @Test("The pieces of a streaming reply stay out of the shared cache")
    func piecesNotCached() {
        let text = "Streamed once: H2O and x^2 here.\nAnd CO2"
        for shot in text.indices { _ = NotationText.reply(String(text[...shot]), streaming: true) }
        #expect(NotationText.cache.object(forKey: text as NSString) == nil)
        _ = NotationText.reply(text, streaming: false)
        #expect(NotationText.cache.object(forKey: text as NSString) != nil)
    }

    @Test("An open span stays as typed; a closed one is drawn at once")
    func openSpans() {
        func live(_ text: String) -> String { NotationText.reply(text, streaming: true) }
        #expect(live("So \\(x + \\frac{1}{2}") == "So \\(x + \\frac{1}{2}")
        #expect(live("So \\(x + \\frac{1}{2}\\) is") == "So x + 1/2 is")
        #expect(live("So \\frac{1}") == "So \\frac{1}")
        #expect(live("So \\frac{1}{2} o") == "So 1/2 o")
        #expect(live("Take $x^2") == "Take $x^2")
        #expect(live("It costs $5 and") == "It costs $5 and")
        #expect(live("a \\ti") == "a \\ti")
        #expect(live("a \\times b ") == "a × b ")
    }

    @Test("In one line, a span goes from source to text once")
    func noFlicker() {
        let line = "Take \\frac{3}{4} of 80, then \\(x \\times 2\\) and stop."
        var seen: [String] = []
        let shots = snapshots(line)
        for shot in shots where shot.hasPrefix("Take 3/4") { seen.append(shot) }
        #expect(Array(shots.suffix(seen.count)) == seen)
        #expect(seen.first == "Take 3/4")
        #expect(NotationText.reply(line, streaming: false) == "Take 3/4 of 80, then x × 2 and stop.")
    }

    @Test("Shared strings read the same as a finished reply")
    func sameAsOtherSurfaces() throws {
        for line in try NotationFixture.load("strings") {
            #expect(NotationText.reply(line.raw, streaming: false) == line.text, "\(line.id ?? "")")
        }
    }

    @Test("A contract reply streams through untouched")
    func contractUntouched() {
        let text = "Glucose is C₆H₁₂O₆.\n\nx² − 5x = 0\n\nSo x = 5."
        for index in text.indices {
            let part = String(text[...index])
            #expect(NotationText.reply(part, streaming: true) == part)
        }
    }
}

@Suite("One notation: VoiceOver")
struct NotationSpeechTests {
    @Test("Formulas, ions and exponents are said, not skipped", arguments: [
        ("H₂O", "H 2 O"),
        ("SO4^2-", "S O 4 2 minus"),
        ("Na⁺ + Cl⁻ → NaCl", "N a plus + C l minus yields NaCl"),
        ("Ca(OH)₂", "C a O H 2"),
        ("x² and y³", "x squared and y cubed"),
        ("6.02 × 10²³", "6.02 times 10 to the 23"),
        ("10⁻³", "10 to the minus 3"),
        ("x^(1/2) = √x", "x to the 1/2 = square root of x"),
        ("log₂(8) = 3", "log base 2 of (8) = 3"),
        ("v₀ = −5", "v sub 0 = minus 5"),
        ("a = 4 m/s², so stop.", "a = 4 m/s squared, so stop."),
        ("e⁻", "e minus"),
        ("Plain words, $5.", "Plain words, $5."),
    ])
    func spoken(text: String, words: String) {
        #expect(NotationText.spoken(text) == words)
    }
}
