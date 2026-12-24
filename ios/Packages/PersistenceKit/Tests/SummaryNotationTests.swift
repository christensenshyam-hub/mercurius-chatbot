import Foundation
import Testing
@testable import PersistenceKit

@Suite("History previews: the shared notation, no Markdown marks")
struct SummaryNotationTests {
    /// tests/fixtures/notation/strings.json, the file the server and
    /// `NotationText` are held to.
    private func strings() throws -> [(raw: String, text: String)] {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("tests/fixtures/notation/strings.json"))
        let file = try JSONDecoder().decode([String: [[String: String]]].self, from: Self.stringsOnly(data))
        return (file["strings"] ?? []).compactMap { line in
            guard let raw = line["raw"], let text = line["text"] else { return nil }
            return (raw, text)
        }
    }

    private static func stringsOnly(_ data: Data) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try JSONSerialization.data(withJSONObject: ["strings": object?["strings"] ?? []])
    }

    @Test("Each shared string is on one line, in the contract")
    func sharedStrings() throws {
        let lines = try strings()
        #expect(lines.count == 13)
        for line in lines {
            let oneLine = line.text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            #expect(SummaryText.preview(from: line.raw) == oneLine)
            #expect(SummaryText.title(from: line.text.components(separatedBy: "\n")[0]) == line.text.components(separatedBy: "\n")[0])
        }
    }

    @Test("Marks go, formulas stay")
    func markdownAndNotation() {
        #expect(SummaryText.preview(from: "**Water** is `H2O`-like: H2O, and 2*3*4 = 24.")
            == "Water is H2O-like: H₂O, and 2 × 3 × 4 = 24.")
        #expect(SummaryText.preview(from: "## Steps\n- \\frac{3}{4} of 80\n- N2 + 3H2 -> 2NH3")
            == "Steps 3/4 of 80 N₂ + 3H₂ → 2NH₃")
    }
}
