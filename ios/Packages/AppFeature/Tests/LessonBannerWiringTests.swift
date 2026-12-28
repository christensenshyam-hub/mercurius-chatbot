import Foundation
import Testing
@testable import AppFeature

/// Retention audit 2026-12-16, finding 17: no reminder banners while a
/// lesson or unit check is on screen. The router's half is tested in
/// EngagementFeature; these cover the shells that set its flag.
@Suite("Lesson-time banner wiring in the shells")
struct LessonBannerWiringTests {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // AppFeature
        .appendingPathComponent("Sources")

    /// The file's code with whole-line comments dropped, so the notes that
    /// explain the wiring don't count as wiring.
    private static func code(_ path: String) throws -> String {
        try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    @Test("The shell counts as covered while a lesson or check is open, or a check is queued")
    func coveredStates() {
        #expect(!AppShellView.isShellCovered(lessonOpen: false, unitTestOpen: false, unitTestQueued: false))
        #expect(AppShellView.isShellCovered(lessonOpen: true, unitTestOpen: false, unitTestQueued: false))
        #expect(AppShellView.isShellCovered(lessonOpen: false, unitTestOpen: true, unitTestQueued: false))
        #expect(AppShellView.isShellCovered(lessonOpen: false, unitTestOpen: false, unitTestQueued: true))
        #expect(AppShellView.isShellCovered(lessonOpen: false, unitTestOpen: false, unitTestQueued: false, arcadeOpen: true))
    }

    /// Presenting a `fullScreenCover` takes the TabView under it out of the
    /// window, so SwiftUI calls its onDisappear just after the lesson opens.
    /// A reset there would turn the flag off for the whole lesson.
    @Test("iPhone: only the covered-state onChange sets the flag; nothing clears it on disappear")
    func iPhoneShellWiring() throws {
        let code = try Self.code("AppShellView.swift")
        let writes = code.ranges(of: "NotificationRouter.shared.isInLesson =")
        #expect(writes.count == 1)
        // Keyed on the covered state, plus the Daily Debate game's cover
        // and the practice sheets (banners only; `isShellCovered` itself
        // stays lesson-and-check).
        let onChange = try #require(code.range(
            of: ".onChange(of: Self.quietsBanners(shellCovered: isShellCovered || isPracticing, debateOpen: debateTarget != nil),"))
        let write = try #require(writes.first)
        #expect(onChange.upperBound < write.lowerBound)
        #expect(code[onChange.upperBound..<write.lowerBound].count < 80)
        #expect(code[onChange.upperBound..<write.lowerBound].contains("initial: true"))
        #expect(code[write.upperBound...].hasPrefix(" quiet"))
        // The lessons really do open full screen on this view.
        #expect(code.contains(".fullScreenCover(item: $activeLesson"))
    }

    @Test("iPhone Home: the Daily Debate game over Home quiets banners too, and only its cover sets the flag")
    func iPhoneHomeDebateWiring() throws {
        let code = try Self.code("AppEntryView.swift")
        let writes = code.ranges(of: "NotificationRouter.shared.isInLesson =")
        #expect(writes.count == 1)
        let onChange = try #require(code.range(of: ".onChange(of: debateTarget != nil)"))
        let write = try #require(writes.first)
        #expect(onChange.upperBound < write.lowerBound)
        #expect(code[onChange.upperBound..<write.lowerBound].count < 40)
        #expect(code[write.upperBound...].hasPrefix(" playing"))
    }

    @Test("Mac: the flag follows the open lesson and clears when the window goes")
    func macShellWiring() throws {
        let code = try Self.code("Mac/MacShellView.swift")
        #expect(code.contains(".onDisappear { NotificationRouter.shared.isInLesson = false }"))
        #expect(code.contains("NotificationRouter.shared.isInLesson = covered"))
        // The onDisappear reset is only safe while nothing covers this view.
        #expect(!code.contains("fullScreenCover"))
    }
}
