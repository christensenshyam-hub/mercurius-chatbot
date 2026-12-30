import DesignSystem
import Foundation
import NetworkingKit
import SwiftUI
import Testing
import UIKit
@testable import DailyDebateFeature

/// Daily Debate as the iPhone draws it in each look: every state of the
/// screen in a window of its own, on phones and iPads of each size. The words
/// and the game are the package tests'.
@Suite("Daily Debate on white")
@MainActor
struct WhiteDebateTests {
    private typealias Picture = WhiteComponentTests.Picture

    /// What the screen can show.
    enum Scene: String, CaseIterable, Sendable {
        case loading, pick, pickOverEarlier, firstRound, thirdRound, sending, sendFailed, lastRound, crisis, result,
             resting, full, restarting, restartingCard, failed, offline, tomorrow, underThirteen
    }

    enum Size: String, CaseIterable, Sendable {
        case small, standard, large, tablet, wideTablet

        var points: CGSize {
            switch self {
            case .small: CGSize(width: 375, height: 667)
            case .standard: CGSize(width: 390, height: 844)
            case .large: CGSize(width: 430, height: 932)
            case .tablet: CGSize(width: 820, height: 1180)
            case .wideTablet: CGSize(width: 1180, height: 820)
            }
        }
    }

    // MARK: Drawing it

    /// A view in a window of its own, `after` seconds after it came up.
    /// `-PageShots <folder>` keeps what was drawn.
    private func drawn(_ view: some View, named name: String, size: CGSize, look: BrandLook, textSize: DynamicTypeSize = .large,
                       increasedContrast: Bool = false, after: Double = 1.6, scale: CGFloat = 1,
                       then act: () async throws -> Void = {}) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        if increasedContrast { window.traitOverrides.accessibilityContrast = .high }
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await act()
        try await Task.sleep(for: .seconds(after))
        func image(scale: CGFloat) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
        }
        if let shots = UserDefaults.standard.string(forKey: "PageShots") {
            let contrast = increasedContrast ? "-hc" : ""
            let file = "\(name)-\(Int(size.width))x\(Int(size.height))-\(look)-\(textSize)\(contrast).png"
            try? image(scale: 2).pngData()?.write(to: URL(fileURLWithPath: shots).appendingPathComponent(file))
        }
        return try Picture(try #require(image(scale: scale).cgImage))
    }

    @discardableResult
    private func page(_ scene: Scene, size: Size = .standard, look: BrandLook = .white, textSize: DynamicTypeSize = .large,
                      increasedContrast: Bool = false, after: Double = 1.6) async throws -> Picture {
        let stage = Stage(scene)
        let load = Task { await stage.center.activate(true) }
        if scene != .loading { await load.value }
        defer { load.cancel() }
        let model = stage.center.makeGame(.today)
        model.autoResends = 0
        let view = DailyDebateView(model: model, center: stage.center, onClose: {})
        return try await drawn(view, named: "debate-\(scene)", size: size.points, look: look, textSize: textSize,
                               increasedContrast: increasedContrast, after: after) {
            guard let draft = stage.draft else { return }
            try await Task.sleep(for: .seconds(0.5))
            model.draft = draft
            Task { await model.send() }
        }
    }
}

extension WhiteDebateTests {
    /// What Home's card can show, by the state the server is in.
    enum Card: String, CaseIterable, Sendable {
        case loading, unplayed, earlier, inProgress, played, resting, restarting, tomorrow, failed, offline

        fileprivate var scene: Scene {
            switch self {
            case .loading: .loading
            case .unplayed: .pick
            case .earlier: .pickOverEarlier
            case .inProgress: .thirdRound
            case .played: .result
            case .resting: .resting
            case .restarting: .restartingCard
            case .tomorrow: .tomorrow
            case .failed: .failed
            case .offline: .offline
            }
        }
    }

    private func card(_ card: Card, look: BrandLook = .white, width: CGFloat = 390, textSize: DynamicTypeSize = .large,
                      increasedContrast: Bool = false) async throws -> Picture {
        let center = await Stage.afterADay(card.scene)
        let load = Task { await center.activate(true) }
        if card != .loading { await load.value }
        defer { load.cancel() }
        let view = VStack {
            DailyDebateHomeCard(center: center) { _ in }
            Spacer(minLength: 0)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(BrandColor.background)
        let height: CGFloat = textSize.isAccessibilitySize ? 700 : 360
        return try await drawn(view, named: "card-\(card)", size: CGSize(width: width, height: height), look: look,
                               textSize: textSize, increasedContrast: increasedContrast, after: 0.6, scale: 2)
    }

    @discardableResult
    private func stats(size: Size = .standard, look: BrandLook = .white, textSize: DynamicTypeSize = .large) async throws -> Picture {
        try await drawn(DailyDebateStatsView(stats: Debate.stats, onClose: {}).brandTheme(.mars), named: "stats",
                        size: size.points, look: look, textSize: textSize, after: 0.6)
    }

    // MARK: What it has to be

    /// The dark face-off's page, its two halves and its buttons.
    private static let night: [UInt32] = [0x0A1130, 0x42162A, 0x3B63F5]
    private static let accent: UInt32 = 0xCF1F43, soft: UInt32 = 0xFDECEE, quiet: UInt32 = 0xF1F1F4
    /// Where a red letter's edge fades into the page a few pixels are the soft
    /// red's, so that many are not a fill. The smallest card is over 5,000.
    private static let edges = 300

    @Test("Every state is on a white page with nothing left of the dark one", arguments: Scene.allCases)
    func isWhite(_ scene: Scene) async throws {
        let drawn = try await page(scene)
        // Help comes up over the page, which then shows only dimmed.
        if scene != .crisis { #expect(drawn.isNear(0xFFFFFF, 4, 500) && drawn.isNear(0xFFFFFF, 385, 800)) }
        // The tiles' marks are the dark page's own ink.
        for hex in Self.night { #expect(drawn.count(hex) < 1_500, "\(String(hex, radix: 16))") }
    }

    @Test("At night every state is on the dark page", arguments: [Scene.pick, .thirdRound, .result, .resting, .underThirteen])
    func isDark(_ scene: Scene) async throws {
        let drawn = try await page(scene, look: .night)
        #expect(drawn.isNear(0x0A1130, 4, 70) && drawn.count(Self.soft) < Self.edges)
    }

    @Test("The help lines have none of Mars's red")
    func help() async throws {
        #expect(try await page(.crisis).countReds() == 0)
    }

    @Test("The under-13 stop is words and one button: no Mars, and nothing filled in his red")
    func underThirteen() async throws {
        let drawn = try await page(.underThirteen), note = try await page(.tomorrow)
        // The bar's red words are all there is; he is thousands of points.
        #expect(drawn.countReds() < 1_500 && note.countReds() > drawn.countReds() + 1_500)
        #expect(drawn.count(Self.soft) < Self.edges)
    }

    private func side(_ isPicked: Bool, textSize: DynamicTypeSize = .large) throws -> Picture {
        try Picture(WhiteSide(side: .for, isPicked: isPicked).brandTheme(.mars), look: .white, width: 165, textSize: textSize, scale: 2)
    }

    @Test("A side to pick has an edge; picked it is filled with a check, and is no taller")
    func sides() throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let off = try side(false, textSize: size), on = try side(true, textSize: size)
            #expect(off.width == on.width && off.height == on.height && off.height >= 96 * 2)
            #expect(off.isNear(Self.accent, off.width / 2, 0) && off.isNear(Self.soft, 60, 12))
            #expect(on.isNear(Self.accent, 60, 12) && on.count(Self.soft) < Self.edges)
            // White words and the mark, which the other one doesn't have.
            #expect(on.count(0xFFFFFF) > 300 && off.count(Self.accent) < on.count(Self.accent) / 4)
        }
    }

    @Test("The board has five tiles: the open one with an edge, the others quiet, the played ones in their colours")
    func board() async throws {
        let first = try await page(.firstRound), third = try await page(.thirdRound)
        // Five of 58, less the open one's edge and the numbers.
        #expect(first.count(Self.quiet) > 4 * 58 * 58 && first.count(0x22C55E) == 0)
        #expect(third.count(0x22C55E) > 2_000 && third.count(0xF2B53C) > 2_000)
        #expect(third.count(Self.quiet) < first.count(Self.quiet))
    }

    @Test("A tap ends the score's show in one frame: the tiles, the number and the words are all there")
    func revealEnds() async throws {
        func result(_ show: Show, named name: String, after: Double, then act: () async throws -> Void = {}) async throws -> Picture {
            let center = Stage(.result).center
            await center.activate(true)
            let model = center.makeGame(.today)
            await model.load()
            return try await drawn(ResultShow(show: show, model: model, center: center), named: "score-\(name)",
                                   size: Size.standard.points, look: .white, after: after, then: act)
        }
        let still = try await result(Show(reveals: false), named: "still", after: 1.6)
        let early = try await result(Show(), named: "early", after: 0.2)
        let show = Show()
        let tapped = try await result(show, named: "tapped", after: 0.05) {
            try await Task.sleep(for: .seconds(0.3))
            show.reveals = false
        }
        #expect(still.count(0x22C55E) > 2_000)
        #expect(early.count(0x22C55E) < still.count(0x22C55E) / 2, "it was still on its way")
        for hex in [0x22C55E, 0xF2B53C, 0x000000] as [UInt32] {
            #expect(abs(tapped.count(hex) - still.count(hex)) <= still.count(hex) / 20 + 60, "\(String(hex, radix: 16))")
        }
    }

    @Test("Send is grey without words and Mars's red with them")
    func composer() async throws {
        let empty = try await page(.thirdRound), written = try await page(.sendFailed)
        #expect(written.count(Self.accent) > empty.count(Self.accent) + 800)
    }

    @Test("Home's card is Mars's soft red in every state; once played it is one button with an edge", arguments: Card.allCases)
    func homeCard(_ kind: Card) async throws {
        let white = try await card(kind), night = try await card(kind, look: .night)
        // Four pixels to a point.
        if kind == .played {
            #expect(white.count(Self.soft) < 4 * Self.edges && white.count(0x8F8F8F) > 300)
        } else {
            #expect(white.count(Self.soft) > 20_000)
        }
        #expect(night.count(Self.soft) < 4 * Self.edges)
        // Only a button that works is filled.
        let isFilled = white.count(Self.accent) > 3_600
        #expect(isFilled == [.unplayed, .earlier, .inProgress].contains(kind), "\(white.count(Self.accent))")
    }

    // MARK: Looking at it

    /// These only make pictures, in a few minutes, so they wait to be asked.
    private static let wantsPictures = UserDefaults.standard.string(forKey: "PageShots") != nil

    @Test("Every state is drawn at every size", .enabled(if: wantsPictures), arguments: Scene.allCases, Size.allCases)
    func shots(_ scene: Scene, size: Size) async throws {
        try await page(scene, size: size, look: BrandAppearance.look)
    }

    @Test("The main pages are drawn at the largest text and with Increase Contrast", .enabled(if: wantsPictures),
          arguments: [Scene.pick, .pickOverEarlier, .thirdRound, .sendFailed, .result, .tomorrow])
    func largeAndHighContrast(_ scene: Scene) async throws {
        try await page(scene, look: BrandAppearance.look, textSize: .accessibility5)
        try await page(scene, look: BrandAppearance.look, increasedContrast: true)
    }

    @Test("Every card is drawn", .enabled(if: wantsPictures), arguments: Card.allCases)
    func cards(_ card: Card) async throws {
        _ = try await self.card(card, look: BrandAppearance.look)
        _ = try await self.card(card, look: BrandAppearance.look, width: 375, textSize: .accessibility3)
    }

    @Test("The reminder ask is a card with an edge and one filled button, and its answer is a line")
    func reminderAsk() async throws {
        func drawn(_ phase: DailyDebateReminderCard.Phase, _ look: BrandLook, _ textSize: DynamicTypeSize = .large) async throws -> Picture {
            let card = DailyDebateReminderCard(phase: phase, time: .constant(Date(timeIntervalSince1970: 1_800_000_000)),
                                               onAccept: {}, onDecline: {})
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(BrandColor.background).brandTheme(.mars)
            let height: CGFloat = textSize.isAccessibilitySize ? 760 : 360
            return try await self.drawn(card, named: phase == .offered ? "ask" : "asked", size: CGSize(width: 390, height: height),
                                        look: look, textSize: textSize, after: 0.4)
        }
        let offered = try await drawn(.offered, .white), set = try await drawn(.set(.init(hour: 17, minute: 0)), .white)
        #expect(offered.count(Self.accent) > 4_000 && offered.count(0x0A1130) == 0)
        #expect(set.count(Self.accent) < 300)
        #expect(try await drawn(.offered, .night).count(Self.accent) < 300)
        _ = try await drawn(.offered, .white, .accessibility3)
    }

    @Test("The stats are drawn", .enabled(if: wantsPictures))
    func statsPage() async throws {
        try await stats(look: BrandAppearance.look)
        try await stats(look: BrandAppearance.look, textSize: .accessibility3)
    }
}

/// The result by itself, and whether its show is on.
@MainActor @Observable
private final class Show {
    var reveals: Bool
    init(reveals: Bool = true) { self.reveals = reveals }
}

private struct ResultShow: View {
    @Bindable var show: Show
    let model: DailyDebateGameModel
    let center: DailyDebateCenter

    var body: some View {
        DailyDebateResultView(model: model, center: center, page: FaceOffPage(width: 390, height: 750),
                              reveals: $show.reveals, onPlayToday: {}, onReport: { _, _ in })
            .background(BrandColor.background)
            .brandTheme(.mars)
    }
}

/// The server's part of a state, and what the student sends in it.
@MainActor
private struct Stage {
    let center: DailyDebateCenter
    var draft: String?

    /// A phone that has seen Daily Debate before: without that Home has no card
    /// to show while it loads or when it can't.
    static func afterADay(_ scene: WhiteDebateTests.Scene) async -> DailyDebateCenter {
        let suite = "test.whiteDebate.\(UUID().uuidString)"
        await Stage(.pick, suite: suite).center.activate(true)
        return Stage(scene, suite: suite).center
    }

    init(_ scene: WhiteDebateTests.Scene, suite: String = "test.whiteDebate.\(UUID().uuidString)") {
        var today: Result<DailyDebateToday, DailyDebateFailure> = .success(Debate.today())
        var round: Result<DailyDebateRoundOutcome, DailyDebateFailure>?
        var isSlow = false, isBlocked = false
        switch scene {
        case .loading: isSlow = true
        case .pick: break
        case .pickOverEarlier:
            today = .success(Debate.today(open: DailyDebateOpenAttempt(
                puzzleNumber: 13, title: "Homework should be optional.", side: .against, tiles: [.green, .gray], nextRound: 3)))
        case .firstRound: today = .success(Debate.today(attempt: Debate.attempt([])))
        case .thirdRound: today = .success(Debate.today(attempt: Debate.attempt([.green, .yellow])))
        case .sending:
            today = .success(Debate.today(attempt: Debate.attempt([.green, .yellow])))
            (isSlow, round) = (true, .failure(.busy(retryAfter: 60)))
        case .sendFailed:
            today = .success(Debate.today(attempt: Debate.attempt([.green, .yellow])))
            round = .failure(.transport(.offline))
        case .lastRound:
            let tiles: [DailyDebateTile] = [.green, .yellow, .green, .gray]
            today = .success(Debate.today(attempt: Debate.attempt(tiles)))
            round = .success(.scored(round: Debate.round(5, .green), attempt: Debate.finished))
        case .crisis:
            today = .success(Debate.today(attempt: Debate.attempt([.green])))
            round = .success(.crisis(message: "Help is here.", round: 2))
        case .result: today = .success(Debate.today(attempt: Debate.attempt([.green, .yellow, .green, .gray, .green], score: 73)))
        case .resting:
            today = .success(Debate.today(canStart: false, available: false, reason: "resting", streakSafe: true,
                                          message: "Mars is resting for now. Your streak is safe."))
        case .full:
            today = .success(Debate.today(canStart: false, available: false, reason: "budget",
                                          message: "Daily Debate has had all the players it can take today."))
        case .restarting: today = .failure(.restarting(retryAfter: 60))
        case .restartingCard: today = .success(Debate.today(canStart: false, available: false, reason: "restarting"))
        case .failed: today = .failure(.transport(.server(status: 500)))
        case .offline: today = .failure(.transport(.offline))
        case .tomorrow: today = .success(Debate.today(canStart: false))
        case .underThirteen: isBlocked = true
        }
        let api = DebateServer(today: today, round: round, isSlow: isSlow)
        center = DailyDebateCenter(api: api, defaults: UserDefaults(suiteName: suite)!,
                                   sessionId: { "session-under-test" },
                                   ageBlock: DailyDebateAgeBlock(isActive: { isBlocked }, record: {}))
        if round != nil { draft = "Written feedback tells you what to fix. A letter only tells you how you did." }
    }
}

private actor DebateServer: DailyDebating {
    let today: Result<DailyDebateToday, DailyDebateFailure>
    let round: Result<DailyDebateRoundOutcome, DailyDebateFailure>?
    let isSlow: Bool

    init(today: Result<DailyDebateToday, DailyDebateFailure>, round: Result<DailyDebateRoundOutcome, DailyDebateFailure>?,
         isSlow: Bool) {
        (self.today, self.round, self.isSlow) = (today, round, isSlow)
    }

    func dailyDebateToday(sessionId: String?, timeZone: String) async throws -> DailyDebateToday {
        if isSlow, round == nil { try? await Task.sleep(for: .seconds(20)) }
        return try today.get()
    }

    func startDailyDebate(sessionId: String, puzzleNumber: Int, side: DailyDebateSide,
                          timeZone: String) async throws -> DailyDebateStartResult {
        throw DailyDebateFailure.transport(.offline)
    }

    func submitDailyDebateRound(sessionId: String, puzzleNumber: Int, round number: Int, argument: String,
                                timeZone: String) async throws -> DailyDebateRoundOutcome {
        if isSlow { try? await Task.sleep(for: .seconds(20)) }
        return try (round ?? .failure(.transport(.offline))).get()
    }

    func tallyDailyDebate(_ event: DailyDebateTallyEvent, timeZone: String) async {}
}

/// A debate with lines as long as the real ones.
private enum Debate {
    static let puzzle = DailyDebatePuzzle(
        number: 14, topicId: "grades-replaced-feedback", title: "Letter grades should be replaced with written feedback.",
        teaser: "Does a letter tell you how to improve, or just how you did?",
        opening: .init(for: "A letter hides more than it says. Two students can both get a B for opposite reasons.",
                       against: "Written feedback takes a teacher hours for each class. Who gives those hours back?"))

    static let stats = DailyDebateStats(played: 6, averageScore: 71, currentStreak: 6, bestStreak: 9,
                                        distribution: .init(green: 17, yellow: 9, gray: 4))

    static func today(attempt: DailyDebateAttempt? = nil, open: DailyDebateOpenAttempt? = nil, canStart: Bool = true,
                      available: Bool = true, reason: String? = nil, streakSafe: Bool? = nil,
                      message: String? = nil) -> DailyDebateToday {
        DailyDebateToday(enabled: true, timeZone: "America/Chicago", day: "2027-01-24", nextInSec: 20530,
                         limits: .init(rounds: 5, argumentMaxChars: 400), available: available, reason: reason,
                         streakSafe: streakSafe, message: message, puzzle: puzzle, attempt: attempt, openAttempt: open,
                         canStart: canStart, stats: stats)
    }

    static func round(_ number: Int, _ tile: DailyDebateTile) -> DailyDebateRound {
        DailyDebateRound(round: number, argument: "Written feedback says what to fix next, and a letter can't do that.",
                         rebuttal: "Most students read the grade first and skip the comments. What makes them read yours?",
                         tile: tile, reason: "You gave a reason, but not yet an example.")
    }

    static func attempt(_ tiles: [DailyDebateTile], score: Int? = nil) -> DailyDebateAttempt {
        DailyDebateAttempt(puzzleNumber: 14, topicId: puzzle.topicId, side: .for, status: score == nil ? .inProgress : .complete,
                           tiles: tiles, nextRound: score == nil ? tiles.count + 1 : nil, score: score,
                           wellDone: score == nil ? nil : "You answered Mars's point instead of repeating yours.",
                           tryTomorrow: score == nil ? nil : "Add one example from your own classes.",
                           rounds: tiles.enumerated().map { round($0.offset + 1, $0.element) })
    }

    static let finished = DailyDebateAttemptSummary(
        puzzleNumber: 14, status: .complete, tiles: [.green, .yellow, .green, .gray, .green], nextRound: nil, score: 73,
        wellDone: "You answered Mars's point instead of repeating yours.", tryTomorrow: "Add one example from your own classes.",
        currentStreak: 7, bestStreak: 9)
}
