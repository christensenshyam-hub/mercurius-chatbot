#if os(macOS)
import Foundation
import Testing

/// The fill indigo (`BrandColor.accent` / `Night.accent`, #6366F1) is 3.86:1
/// on the iPhone's card surface and 4.21:1 on its canvas: below 4.5:1, so
/// never a text colour (`BrandContrastTests.accentFillFailsAsText`). Text in
/// the indigo takes `accentText`. A source scan of every package: a
/// `.foregroundStyle` that names the raw accent must belong to an `Image`
/// (a glyph, held to the 3:1 non-text minimum, which the fill passes), not
/// to a `Text`, `Button`, `Link` or `Label`. Reads the repo's own files, so
/// it runs when the package is built inside the repo (CI and local).
@Suite("The fill indigo is never a text colour")
struct AccentTextUsageTests {
    private static let packages = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // DesignSystem
        .deletingLastPathComponent()   // Packages

    /// `.foregroundStyle(...)` naming `BrandColor.accent` or `Night.accent`
    /// (not `accentText`, `accentLight`, `accentDark`).
    private static let rawAccentForeground = try! NSRegularExpression(
        pattern: #"\.foregroundStyle\(.*\b(BrandColor|Night)\.accent\b(?![A-Za-z])"#)

    /// Every `Sources` Swift file under the packages.
    private static func sourceFiles() -> [URL] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: packages, includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter {
            $0.pathExtension == "swift"
                && $0.pathComponents.contains("Sources")
                && !$0.pathComponents.contains(".build")
        }
    }

    /// The view a modifier line belongs to: walk back over modifier lines
    /// (`.font(...)`), compiler directives and comments to the first line
    /// that isn't one.
    static func owner(of index: Int, in lines: [Substring]) -> String? {
        var i = index - 1
        while i >= 0 {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(".") || line.hasPrefix("#") || line.hasPrefix("//") {
                i -= 1
                continue
            }
            return line
        }
        return nil
    }

    @Test("The scan finds the package sources")
    func findsSources() {
        let files = Self.sourceFiles().map(\.lastPathComponent)
        #expect(files.contains("RemindersSection.swift"))
        #expect(files.contains("Color+Brand.swift"))
    }

    @Test("A modifier names its own view: a text button is caught, a glyph is not")
    func ownerWalk() {
        let button: [Substring] = ["Button(\"Open Settings\") { open() }",
                                   "    .font(.caption)", "    .foregroundStyle(BrandColor.accent)"]
        #expect(Self.owner(of: 2, in: button)?.hasPrefix("Button(") == true)
        let glyph: [Substring] = ["Image(systemName: \"photo\")", "    #if os(macOS)",
                                  "    .font(.body)", "    #endif", "    .foregroundStyle(BrandColor.accent)"]
        #expect(Self.owner(of: 4, in: glyph)?.hasPrefix("Image(") == true)
    }

    @Test("Every raw-accent foreground in the packages colours a glyph, never words")
    func rawAccentOnlyOnGlyphs() throws {
        var offenders: [String] = []
        for file in Self.sourceFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                let range = NSRange(trimmed.startIndex..., in: trimmed)
                guard Self.rawAccentForeground.firstMatch(in: trimmed, range: range) != nil else { continue }
                let owner = Self.owner(of: index, in: lines) ?? ""
                if !owner.hasPrefix("Image(") {
                    offenders.append("\(file.lastPathComponent):\(index + 1) on \(owner)")
                }
            }
        }
        #expect(offenders.isEmpty, "Use accentText for text in the indigo: \(offenders)")
    }
}
#endif
