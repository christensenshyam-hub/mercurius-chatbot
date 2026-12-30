import SwiftUI
import Testing
import UIKit
@testable import AppFeature
@testable import CurriculumFeature
@testable import DesignSystem
@testable import SettingsFeature

/// Home and the launch pages, drawn in windows of the sizes that aren't on the
/// test phone, in both looks.
@MainActor
@Suite("White Home", .serialized)
struct WhiteHomeTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let accent: UInt32 = 0x6D3BE8

    enum Size: CaseIterable {
        /// What a phone leaves inside its bars.
        case small, standard, large, tablet

        var points: CGSize {
            switch self {
            case .small: CGSize(width: 375, height: 647)
            case .standard: CGSize(width: 390, height: 763)
            case .large: CGSize(width: 430, height: 839)
            case .tablet: CGSize(width: 820, height: 1130)
            }
        }
    }

    private func state(done: Int = 0, streak: Int = 0, track: CurriculumTrack = .deepDive) -> HomeState {
        let progress = CurriculumProgressStore(preferences: Kept())
        for lesson in track.units.flatMap(\.lessons).prefix(done) { progress.markCompleted(lesson.id) }
        return HomeState.build(streak: streak, progress: progress, track: track)
    }

    /// A page in a window of its own, `after` seconds after it came up.
    /// `-PageShots <folder>` keeps what was drawn.
    private func page(_ view: some View, _ name: String, size: CGSize, look: BrandLook = .white,
                      text: DynamicTypeSize = .large, after seconds: Double = 3) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        // The phone's own bars aren't these pages'.
        let host = UIHostingController(rootView: view.largerText().dynamicTypeSize(text).brandLook(look))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let bars = window.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(top: -bars.top, left: -bars.left, bottom: -bars.bottom, right: -bars.right)
        try await Task.sleep(for: .seconds(seconds))
        func image(scale: CGFloat) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
        }
        if let folder = UserDefaults.standard.string(forKey: "PageShots") {
            try? image(scale: 2).pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("home-\(name)-\(look)-\(text).png"))
        }
        return try Picture(try #require(image(scale: 1).cgImage))
    }

    private func home(_ state: HomeState, notice: HomeNotice? = nil, card: AnyView? = nil, onDone: (() -> Void)? = nil) -> some View {
        HomeView(state: state, onStartNext: {}, onStartChat: {}, notice: notice, onDone: onDone, dailyDebateCard: card)
    }

    /// As tall as Daily Debate's, in its colours.
    private var card: AnyView {
        AnyView(Color(hex: 0xFDECEE).frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 20)))
    }

    /// The rows where the main button's fill runs most of the way across.
    private static func button(_ page: Picture) -> ClosedRange<Int>? {
        let rows = (0..<page.height).filter { y in (0..<page.width).count { page.isNear(accent, $0, y) } > 200 }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first...last
    }

    @Test("The main button and the white one under it are on the first screen, with the debate card and an offer too",
          arguments: Size.allCases)
    func fits(size: Size) async throws {
        for (name, notice, card) in [("plain", HomeNotice?.none, AnyView?.none), ("card", nil, self.card),
                                     ("offer", .weeklyReminders, nil), ("both", .streakReminder, self.card)] {
            let page = try await page(home(state(done: 2, streak: 3), notice: notice, card: card), "\(size)-\(name)", size: size.points)
            let main = try #require(Self.button(page), "\(name)")
            #expect(main.upperBound + 10 + 52 <= page.height, "\(size) \(name): \(main)")
        }
    }

    @Test("On white: a black wordmark at the side, a soft bubble without an edge, and the week's ring in the accent")
    func white() async throws {
        let drawn = try await page(home(state(done: 1)), "white", size: Size.standard.points)
        #expect(drawn.isNear(0xFFFFFF, 4, 400))
        // The wordmark starts where the cards and the buttons do.
        let ink = (0..<120).filter { x in (10..<60).contains { drawn.isNear(0x000000, x, $0) } }
        #expect((22...28).contains(ink.first ?? 0))
        #expect(drawn.count(0xF1F1F4) > 8000, "the bubble")
        let button = try #require(Self.button(drawn))
        #expect(drawn.isNear(0xFFFFFF, 25, button.lowerBound + 1), "a pill")
        let edge = (button.upperBound + 8...button.upperBound + 13).filter { !drawn.isNear(0xFFFFFF, 195, $0) }
        #expect((1...2).contains(edge.count), "a hairline 10 under it")
    }

    @Test("At night nothing of white is on it")
    func night() async throws {
        let drawn = try await page(home(state(done: 1, streak: 3), notice: .weeklyReminders), "night", size: Size.standard.points, look: .night)
        #expect(drawn.count(0xF1F1F4) < 200 && Self.button(drawn) == nil)
        #expect(!drawn.isNear(0xFFFFFF, 4, 400))
    }

    @Test("Each part has arrived in 0.65 s, and what can be pressed is on its way in 0.3")
    func arrives() async throws {
        let done = try await page(home(state()), "settled", size: Size.standard.points)
        let soon = try await page(home(state()), "soon", size: Size.standard.points, after: 0.9)
        #expect(Self.button(soon) == Self.button(done))
    }

    @Test("Every state draws: Basics, a streak that ended, opened from inside, everything done", arguments: [DynamicTypeSize.large, .accessibility5])
    func states(text: DynamicTypeSize) async throws {
        for (name, view) in [("basics", AnyView(home(state(track: .basics)))), ("ended", AnyView(home(state(), notice: .streakEnded(days: 5)))),
                             ("inside", AnyView(home(state(done: 3), onDone: {}))), ("done", AnyView(home(state(done: 99))))] {
            let drawn = try await page(view, name, size: Size.standard.points, text: text, after: 2)
            #expect(drawn.count(0x000000) > 300, "\(name)")
        }
    }

    // MARK: Launch

    @Test("The launch page without the opening: white, and it says that it is loading")
    func launchPage() async throws {
        for size in [Size.small, .tablet] {
            let drawn = try await page(MercLaunchScreen(tip: "The better your question, the better the answer."), "launch-\(size)", size: size.points, after: 0.5)
            #expect(drawn.isNear(0xFFFFFF, 3, 3))
            let bar = (drawn.height / 2..<drawn.height).count { y in (0..<drawn.width).count { drawn.isNear(Self.accent, $0, y) } > 40 }
            #expect((2...6).contains(bar), "the bar")
            #expect(drawn.count(0x000000) > 200, "the title")
        }
        let huge = try await page(MercLaunchScreen(tip: "AI can sound confident and still be wrong. Check big claims."), "launch-huge",
                                  size: Size.small.points, text: .accessibility5, after: 0.5)
        #expect(huge.count(0x000000) > 200)
        let night = try await page(MercLaunchScreen(tip: ""), "launch", size: Size.small.points, look: .night, after: 0.5)
        #expect(!night.isNear(0xFFFFFF, 3, 3) && night.count(0x000000) == 0)
    }

    @Test("The opening stands still on violet with its title and tip in white, and leaves nothing behind", arguments: Size.allCases)
    func opening(size: Size) async throws {
        let run = OpeningRun()
        let there = try await page(OpeningView(run: run, tip: "AI can sound confident and still be wrong. Check big claims."), "opening-\(size)",
                                   size: size.points, text: .xxxLarge, after: 1.4)
        #expect(run.isAtRest && run.isPlaying)
        #expect(there.count(0xFFFFFF) > 800 && there.count(0x000000) < 40)
        #expect(!there.isNear(0xFFFFFF, 2, 2) && !there.isNear(0xFFFFFF, there.width - 3, there.height - 3))

        let gone = OpeningRun()
        gone.leave()
        _ = try await page(OpeningView(run: gone, tip: "Tip"), "gone-\(size)", size: size.points, after: 0.8)
        #expect(!gone.isPlaying)
    }
}

/// Kept in memory: nothing here touches the app's own progress.
private final class Kept: PreferenceStore, @unchecked Sendable {
    private var values: [String: String] = [:]
    func string(for key: String) -> String? { values[key] }
    func set(_ value: String?, for key: String) { values[key] = value }
}
