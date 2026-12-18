import CoreText
import Foundation
import Testing
@testable import DesignSystem

// The bundled reading fonts must register and resolve by FAMILY NAME —
// `Font.custom` falls back to SF silently on a wrong name, so these tests are
// the only tripwire against shipping an unresolved face.
@Suite("BrandFontRegistrar")
struct BrandFontRegistrarTests {

    @Test("registration succeeds for the bundled faces")
    func registers() {
        #expect(BrandFontRegistrar.registerReadingFonts())
    }

    @Test("bundled family names resolve via CoreText")
    func familiesResolve() {
        BrandFontRegistrar.registerReadingFonts()
        for family in ["Lexend", "Atkinson Hyperlegible"] {
            let font = CTFontCreateWithName(family as CFString, 16, nil)
            let resolved = CTFontCopyFamilyName(font) as String
            #expect(
                resolved == family,
                "expected \(family), resolved \(resolved) — wrong family name would silently fall back to SF"
            )
        }
    }

    @Test("Lexend's faces resolve by PostScript name after the reading set alone")
    func lexendResolvesAfterReadingSet() {
        #expect(BrandFontRegistrar.registerReadingFonts())
        for name in ["Lexend-Regular", "Lexend-SemiBold"] {
            let font = CTFontCreateWithName(name as CFString, 16, nil)
            #expect(CTFontCopyPostScriptName(font) as String == name)
        }
    }

    // The two lazy sets must split the bundle cleanly: every shipped .ttf in
    // exactly one set (a font added to Fonts/ but to neither list would never
    // register), and none of the ~3.5 MB certificate Garamonds in the set the
    // first chat bubble registers.
    @Test("The reading and certificate sets cover every bundled font exactly once")
    func setsPartitionTheBundle() {
        let bundled = Set(
            // DesignSystem's resource bundle (the test target has none).
            (CertificateArt.bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
                .map { $0.deletingPathExtension().lastPathComponent }
        )
        let reading = BrandFontRegistrar.readingFontFiles
        let certificate = BrandFontRegistrar.certificateFontFiles
        #expect(!bundled.isEmpty)
        #expect(Set(reading).isDisjoint(with: certificate))
        #expect(Set(reading).union(certificate) == bundled)
        #expect(reading.count + certificate.count == bundled.count)
    }

    @Test("The reading set holds no certificate face, and the certificate set no reading face")
    func setsStayApart() {
        #expect(!BrandFontRegistrar.readingFontFiles.contains { $0.contains("Garamond") })
        #expect(BrandFontRegistrar.certificateFontFiles.allSatisfy { $0.contains("Garamond") })
    }

    @Test("A name missing from the bundle reports failure instead of passing silently")
    func missingFileFails() {
        #expect(!BrandFontRegistrar.register(["NotABundledFont"]))
        #expect(!BrandFontRegistrar.register([]))
    }
}
