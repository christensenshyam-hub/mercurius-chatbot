import SwiftUI
import Testing
import UIKit
@testable import CurriculumFeature
@testable import DesignSystem
@testable import SettingsFeature

/// The learning path on white, drawn: what each stop is told apart by, and
/// that the night look's stops are still the old ones.
@MainActor
@Suite("White path", .serialized)
struct WhitePathTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let accent: UInt32 = 0x6D3BE8
    private static let done: UInt32 = 0xB9A3F7
    private static let locked: UInt32 = 0xF1F1F4

    private static func stop(_ status: PathNodeStatus, isFrontier: Bool = false) throws -> some View {
        let lesson = try #require(MercuriusCurriculum.units.first?.lessons.first)
        return LessonNode(lesson: lesson, status: status, labelSide: .trailing, isFrontier: isFrontier,
                          place: WhiteStopPlace(labelWidth: WhitePathMetrics.labelWidth(page: 390)))
    }

    /// In the disc, left of its icon.
    private static let disc = (x: 195 - 24, y: 67)

    @Test("Each state has its own fill and icon, and only the next stop is the accent")
    func states() throws {
        let done = try Picture(Self.stop(.completed), look: .white, width: 390)
        #expect(done.height == 134 && done.isNear(Self.done, Self.disc.x, Self.disc.y))
        #expect(done.count(0x9B80EA) > 100, "its lip")
        #expect(done.count(0x4F22BD) > 40, "the check")

        let next = try Picture(Self.stop(.current, isFrontier: true), look: .white, width: 390)
        #expect(next.height == 134 && next.isNear(Self.accent, Self.disc.x, Self.disc.y))
        #expect(next.count(0x4F22BD) > 100 && next.count(0xFFFFFF) > 0)

        let open = try Picture(Self.stop(.available), look: .white, width: 390)
        #expect(open.isNear(0xFFFFFF, Self.disc.x, Self.disc.y) && open.count(0x8F8F8F) > 40, "white in a control's edge")
        #expect(open.count(Self.accent) > 40, "its book")

        let locked = try Picture(Self.stop(.locked), look: .white, width: 390)
        #expect(locked.isNear(Self.locked, Self.disc.x, Self.disc.y) && locked.count(0x555555) > 40)
        #expect(locked.count(Self.accent) == 0 && locked.count(0x4F22BD) == 0 && locked.count(Self.done) == 0)
    }

    @Test("Under way, the next stop says so in its icon and its word")
    func underWay() throws {
        let start = try Picture(Self.stop(.current, isFrontier: true), look: .white, width: 390)
        let resume = try Picture(Self.stop(.inProgress, isFrontier: true), look: .white, width: 390)
        #expect(resume.isNear(Self.accent, Self.disc.x, Self.disc.y) && resume != start)
    }

    @Test("The line is grey ahead and violet behind, and two rows' halves meet without a gap")
    func line() throws {
        func segment(_ isDone: Bool) -> WhitePathLine.Segment { .init(from: -45, to: 45, index: 0, isDone: isDone) }
        for (isDone, colour) in [(false, Self.locked), (true, Self.done)] {
            let rows = VStack(spacing: 0) {
                WhitePathLine(arriving: nil, leaving: segment(isDone), run: nil).frame(height: 134)
                WhitePathLine(arriving: segment(isDone), leaving: nil, run: nil).frame(height: 134)
            }
            let drawn = try Picture(rows, look: .white, width: 390, scale: 3)
            #expect(drawn.count(isDone ? Self.locked : Self.done) == 0)
            // At each side of where the rows meet the line is as wide as above
            // and below it: 9 square to a line that leans there.
            let widths = (400..<404).map { y in (0..<1170).count { drawn.isNear(colour, $0, y) } }
            #expect(widths.allSatisfy { $0 >= 27 } && (widths.max() ?? 0) - (widths.min() ?? 0) <= 4, "\(widths)")
        }
    }

    @Test("At night a stop is the old one, with nothing of white's in it")
    func night() throws {
        for status in [PathNodeStatus.completed, .current, .available, .locked] {
            let plain = try #require(MercuriusCurriculum.units.first?.lessons.first)
            let old = try Picture(LessonNode(lesson: plain, status: status, labelSide: .trailing), look: .night, width: 390)
            // What the white path hands its stops changes nothing.
            #expect(try Picture(Self.stop(status), look: .night, width: 390) == old)
            #expect(old.height == Int(LearningPathMetrics.nodeCellHeight) && old.count(Self.done) == 0 && old.count(0x6D3BE8) == 0)
            // The words are the night's white, so it did draw; a locked stop is dim.
            #expect(status == .locked || old.count(0xFFFFFF) > 40, "\(status)")
        }
    }

    @Test("The unit test's rows: a control's edge, then green or red with a mark for the answer")
    func unitTestRows() throws {
        func row(isSelected: Bool = false, isSubmitted: Bool = true, isAnswer: Bool = false) throws -> Picture {
            let state = UnitTestOptionState(letter: "A", text: "Prediction", isSelected: isSelected,
                                            isSubmitted: isSubmitted, isAnswer: isAnswer)
            return try Picture(UnitTestOptionRow(state: state) {}, look: .white, width: 342)
        }
        let open = try row(isSubmitted: false)
        #expect(open.height == 48 && open.isNear(0xFFFFFF, 8, 24) && open.isNear(0x8F8F8F, 171, 0))
        #expect(try row(isSelected: true, isSubmitted: false).isNear(0xF1ECFE, 8, 24))
        #expect(try row(isSelected: true, isAnswer: true).isNear(0xDDF5E6, 8, 24))
        #expect(try row(isAnswer: true).isNear(0xDDF5E6, 8, 24))
        #expect(try row(isSelected: true).isNear(0xFDECEC, 8, 24))
        #expect(try row().isNear(0xFFFFFF, 8, 24))
    }

    // MARK: The page

    enum Size: CaseIterable {
        case small, standard, tablet

        var points: CGSize {
            switch self {
            case .small: CGSize(width: 375, height: 667)
            case .standard: CGSize(width: 393, height: 760)
            case .tablet: CGSize(width: 834, height: 1194)
            }
        }
    }

    /// The path in a window of its own, 2.8 seconds after it came up: past its
    /// opening. `-PageShots <folder>` keeps what was drawn.
    private func page(_ track: CurriculumTrack = .deepDive, done: Int, mastered: Int = 0, size: Size = .small,
                      look: BrandLook = .white, textSize: DynamicTypeSize = .large) async throws -> Picture {
        let preferences = Preferences()
        let progress = CurriculumProgressStore(preferences: preferences), tracks = CurriculumTrackStore(preferences: preferences)
        tracks.choose(track)
        for lesson in track.units.flatMap(\.lessons).prefix(done) { progress.markCompleted(lesson.id) }
        for unit in track.units.prefix(mastered) { progress.markUnitMastered(unit.id) }
        let view = CurriculumView(progress: progress, tracks: tracks, onStartLesson: { _ in }, onStartUnitTest: { _ in }) { EmptyView() }

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size.points)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2.8))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size.points, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let folder = UserDefaults.standard.string(forKey: "PageShots") {
            let name = "path-\(track.rawValue)-\(size)-\(done)-\(mastered)-\(look)-\(textSize).png"
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return try Picture(try #require(image.cgImage))
    }

    /// The next stop's disc is whole on the page: a row of the accent across
    /// it, over and under its star.
    private static func showsNextStop(_ page: Picture) -> Bool {
        let rows = (0..<page.height).filter { y in (0..<page.width).count { page.isNear(accent, $0, y) } >= 52 }
        return (rows.last ?? 0) - (rows.first ?? 0) >= 30
    }

    @Test("The path opens with the next stop in view, on the smallest iPhone, a standard one and an iPad",
          arguments: Size.allCases, [0, 1, 2, 3, 6])
    func opensOnTheNextStop(size: Size, done: Int) async throws {
        let page = try await page(done: done, size: size)
        #expect(Self.showsNextStop(page))
    }

    @Test("With everything done nothing is next: Merc is at the top, and every stop has its check")
    func allDone() async throws {
        let page = try await page(done: 35, mastered: 8, size: .standard)
        #expect(!Self.showsNextStop(page))
        #expect(page.count(Self.done) > 3000)
    }

    @Test("Basics opens on its next stop too, and so does a unit further down", arguments: [0, 2, 4, 17])
    func basics(done: Int) async throws {
        #expect(Self.showsNextStop(try await page(.basics, done: done)))
    }

    @Test("At the largest text the path is a list of rows")
    func largestText() async throws {
        let page = try await page(done: 2, size: .standard, textSize: .accessibility5)
        #expect(page.count(0x000000) > 500)
        // Every disc in one column at the side, none of it winding across.
        let discs = (0..<page.width).filter { x in
            (0..<page.height).contains { page.isNear(Self.done, x, $0) || page.isNear(Self.accent, x, $0) }
        }
        let first = try #require(discs.first)
        #expect(first < 40)
        let columns = (0..<page.width / 2).count { x in
            (0..<page.height).count { page.isNear(Self.done, x, $0) || page.isNear(Self.accent, x, $0) } > 20
        }
        #expect(columns >= 30)
        #expect(!Self.showsNextStop(page) || columns < 80)
    }

    @Observable @MainActor final class Cover { var isUp = true }

    /// The path in a window, with something over it or not, as the shell says.
    private struct Covered: View {
        let cover: Cover
        let progress: CurriculumProgressStore, tracks: CurriculumTrackStore
        var body: some View {
            CurriculumView(progress: progress, tracks: tracks, onStartLesson: { _ in }, onStartUnitTest: { _ in },
                           isCovered: cover.isUp) { EmptyView() }
        }
    }

    @Test("Under a lesson the path plays nothing: the opening, and then the way on, wait for the way back")
    func waitsUnderALesson() async throws {
        let preferences = Preferences(), cover = Cover()
        let progress = CurriculumProgressStore(preferences: preferences), tracks = CurriculumTrackStore(preferences: preferences)
        tracks.choose(.deepDive)
        for lesson in CurriculumTrack.deepDive.units[0].lessons.prefix(1) { progress.markCompleted(lesson.id) }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 760)
        window.overrideUserInterfaceStyle = .light
        let played = PathOpenings.shared.played
        defer { PathOpenings.shared.played = played }
        PathOpenings.shared.played = []
        window.rootViewController = UIHostingController(rootView: Covered(cover: cover, progress: progress, tracks: tracks).brandLook(.white))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func drawn() throws -> Picture {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            return try Picture(try #require(image.cgImage))
        }

        try await Task.sleep(for: .seconds(1))
        #expect(PathOpenings.shared.played.isEmpty)
        #expect(Self.showsNextStop(try drawn()), "at rest under the lesson")
        cover.isUp = false
        try await Task.sleep(for: .seconds(0.6))
        #expect(PathOpenings.shared.played == [.deepDive])
        #expect(!Self.showsNextStop(try drawn()), "the opening is on its way")
        try await Task.sleep(for: .seconds(2.6))
        #expect(Self.showsNextStop(try drawn()))

        cover.isUp = true
        try await Task.sleep(for: .seconds(0.3))
        progress.markCompleted(CurriculumTrack.deepDive.units[0].lessons[1].id)
        try await Task.sleep(for: .seconds(0.5))
        cover.isUp = false
        try await Task.sleep(for: .seconds(0.55))
        #expect(!Self.showsNextStop(try drawn()), "the line is on its way to it")
        try await Task.sleep(for: .seconds(2))
        #expect(Self.showsNextStop(try drawn()))
    }
}

/// Kept in memory: nothing here touches the app's own progress.
private final class Preferences: PreferenceStore, @unchecked Sendable {
    private var values: [String: String] = [:]
    func string(for key: String) -> String? { values[key] }
    func set(_ value: String?, for key: String) { values[key] = value }
}
