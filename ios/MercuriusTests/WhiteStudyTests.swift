import DesignSystem
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ChatFeature
@testable import EngagementFeature
@testable import StudyFeature

/// Study, Practice and Progress as the iPhone draws them in each look: the
/// parts by themselves, and whole pages in windows of each size. The words and
/// the choices behind them are the package tests'.
@Suite("Study on white", .serialized)
@MainActor
struct WhiteStudyTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let accent: UInt32 = 0x6D3BE8
    private static let quiet: UInt32 = 0xF1ECFE
    private static let green: UInt32 = 0xDDF5E6
    private static let grey: UInt32 = 0xF1F1F4
    private static let edge: UInt32 = 0x8F8F8F

    // MARK: Parts

    @Test("Merc is on the review card where there's room beside the words, and not at the largest text")
    func reviewCard() throws {
        func card(page: CGFloat, textSize: DynamicTypeSize = .large) throws -> Picture {
            let run = StudyRun()
            run.finish()
            return try Picture(StudyReviewCard(line: "You practiced 4 topics this week.", isTitle: true, pageWidth: page, run: run) {
                BrandButton("Practice") {}
            }, look: .white, width: page - 32, textSize: textSize)
        }
        let with = try card(page: 393), without = try card(page: 350)
        #expect(with.isNear(Self.quiet, 30, 8) && without.isNear(Self.quiet, 30, 8))
        // In the middle of him, and where he would be.
        #expect(!with.isNear(Self.quiet, 361 - 12 - 34, 80) && without.isNear(Self.quiet, 318 - 12 - 34, 30))
        // He stands over the button, beside words that leave him 130 points.
        #expect(with.height == 20 + 104 + 16 + 52 + 20)
        #expect(without.height < with.height)
        #expect(StudyReviewCard<EmptyView>.hasMerc(pageWidth: 375, typeSize: .xxxLarge))
        #expect(!StudyReviewCard<EmptyView>.hasMerc(pageWidth: 834, typeSize: .accessibility1))
    }

    @Test("While Study asks whether to save topics, its button is whole over the tab bar all the same")
    func crowded() async throws {
        let drawn = try await page(.studyAsks, size: .standard, look: .white, scale: 2)
        let scale = drawn.height / 852
        // The tab bar and the home indicator take 83.
        // Beside its name the button is all white, and the card round it violet.
        let x = 100 * scale, seen = 0..<(852 - 83) * scale
        let card = seen.filter { drawn.isNear(Self.quiet, x, $0) }
        let first = try #require(card.first), last = try #require(card.last)
        #expect(last < seen.upperBound - 2 && (first..<last).filter { drawn.isNear(0xFFFFFF, x, $0) }.count >= 44 * scale)
    }

    @Test("The boxes to type in have a control's edge, the rest of the form a hairline",
          arguments: [Page.buildTest, .editSkill])
    func fields(_ page: Page) async throws {
        let drawn = try await self.page(page, size: .standard, look: .white, textSize: .large, scale: 2)
        #expect(drawn.count(Self.edge) > 400 && drawn.count(0xE0E0E0) > 400)
    }

    @Test("A starter is a chip in a control's edge, at least 44 tall")
    func chip() throws {
        let chip = try Picture(StarterChip(title: "Chain rule", detail: "Math") {}, look: .white)
        #expect(chip.height >= 44 && chip.count(Self.edge) > 40 && chip.count(0x000000) > 0)
        #expect(try Picture(StarterChip(title: "Chain rule", detail: "Math") {}.disabled(true), look: .white).count(Self.grey) > 400)
    }

    @Test("A disc is filled for each study day and for no other", arguments: [0, 3, 7])
    func studyDays(count: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.firstWeekday = 1
        let sunday = StudyDay(year: 2026, month: 12, day: 27)
        let log = StudyDayLog(days: Set((0..<count).map { sunday.adding($0) }))
        let week = StudyDays(log: log, now: sunday.adding(6).start(in: calendar).addingTimeInterval(3600), calendar: calendar)
        let drawn = try Picture(WeekDiscs(week: week, calendar: calendar).padding(.horizontal, 16).quietCard(), look: .white, width: 335)
        let column = (335.0 - 32) / 7
        for day in 0..<7 {
            let x = Int(16 + column * (Double(day) + 0.5))
            #expect(drawn.isNear(day < count ? Self.accent : 0xFFFFFF, x, drawn.height - 5), "day \(day)")
        }
    }

    @Test("Each result says how it stands in its words; green is for one that was kept, violet for one to check")
    func pills() throws {
        for label in ProgressLabel.allCases {
            let drawn = try Picture(StandingPill(label: label), look: .white)
            let fill = label == .keptIt ? Self.green : (label == .checkDue ? Self.quiet : Self.grey)
            #expect(drawn.count(fill) > 400, "\(label)")
        }
    }

    @Test("An answer row: a control's edge, violet once picked, and grey, not red, for a miss")
    func answerRow() throws {
        func row(isPicked: Bool = false, isWrong: Bool = false, mark: String? = nil, isOpen: Bool = true) throws -> Picture {
            try Picture(WhiteAnswerRow(letter: "A", label: "H2", isPicked: isPicked, isWrong: isWrong, mark: mark, isOpen: isOpen),
                        look: .white, width: 340)
        }
        let open = try row()
        #expect(open.height == 52 && open.isNear(0xFFFFFF, 170, 26) && open.isNear(Self.edge, 170, 0))
        let picked = try row(isPicked: true, mark: "largecircle.fill.circle")
        #expect(picked.isNear(Self.quiet, 170, 26) && picked.isNear(Self.accent, 170, 0))
        let wrong = try row(isPicked: true, isWrong: true, mark: "xmark.circle", isOpen: false)
        #expect(wrong.isNear(Self.grey, 170, 26) && wrong.countReds() == 0)
        #expect(try row(isOpen: false).isNear(0xE0E0E0, 170, 0))
    }

    @Test("The bars fill up to the question shown")
    func segments() throws {
        let drawn = try Picture(SessionSegments(index: 1, total: 5), look: .white, width: 324)
        #expect(drawn.height == 7)
        let filled = (0..<5).map { drawn.isNear(Self.accent, Int((Double($0) + 0.5) * 66 - 3), 3) }
        #expect(filled == [true, true, false, false, false])
    }

    @Test("An earned badge is violet on its soft disc, a locked one grey")
    func badges() throws {
        let locked = try Picture(EngagementSamples.badges(earned: false), look: .white, width: 343)
        #expect(locked.count(Self.grey) > 1_000 && locked.count(Self.quiet) == 0)
        let earned = try Picture(EngagementSamples.badges(earned: true), look: .white, width: 343)
        #expect(earned.count(Self.quiet) > 1_000 && earned.count(Self.accent) > 100)
        #expect(earned.count(Self.grey) < 200, "no locks")
    }

    // MARK: Pages

    enum Size: String, CaseIterable, Sendable {
        case small, standard, whole, tablet

        var points: CGSize {
            switch self {
            case .small: CGSize(width: 375, height: 667)
            case .standard: CGSize(width: 393, height: 852)
            // All of a page at once.
            case .whole: CGSize(width: 393, height: 2_000)
            case .tablet: CGSize(width: 834, height: 1194)
            }
        }
    }

    typealias Page = StudyPageSamples.Page

    /// `-PageShots <folder>` keeps what was drawn.
    @discardableResult
    private func page(_ page: Page, size: Size, look: BrandLook, textSize: DynamicTypeSize = .xxLarge,
                      increasedContrast: Bool = false, scale: CGFloat = 1) async throws -> Picture {
        let sample = page == .hub ? AnyView(EngagementSamples.hub) : await StudyPageSamples.view(page)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size.points)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        if increasedContrast { window.traitOverrides.accessibilityContrast = .high }
        window.rootViewController = UIHostingController(rootView: sample.dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1.6))
        let shots = UserDefaults.standard.string(forKey: "PageShots")
        let format = UIGraphicsImageRendererFormat()
        format.scale = shots == nil ? scale : 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size.points, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let shots {
            let contrast = increasedContrast ? "-hc" : ""
            try? image.pngData()?.write(to: URL(fileURLWithPath: shots)
                .appendingPathComponent("\(page)-\(size)-\(look)-\(textSize)\(contrast).png"))
        }
        return try Picture(try #require(image.cgImage))
    }

    @Test("Every page is drawn whole, on the app's own page colour", arguments: Page.allCases)
    func whole(_ page: Page) async throws {
        let look = BrandAppearance.look
        let drawn = try await self.page(page, size: .whole, look: look)
        #expect(drawn.count(look == .white ? 0xFFFFFF : 0x0C0E2C) > 20_000)
    }

    @Test("On a small phone Practice is on the screen, over the tab bar")
    func smallPhone() async throws {
        let drawn = try await page(.study, size: .small, look: .white, textSize: .large)
        let scale = drawn.height / 667
        let filled = (0..<(667 - 49) * scale).filter { drawn.isNear(Self.accent, 60 * scale, $0) }
        #expect(filled.count >= 44 * scale)
    }

    /// These only make pictures, in a few minutes, so they wait to be asked.
    private static let wantsPictures = UserDefaults.standard.string(forKey: "PageShots") != nil

    @Test("Every page is drawn on a small phone and an iPad", .enabled(if: wantsPictures), arguments: Page.allCases)
    func sizes(_ page: Page) async throws {
        try await self.page(page, size: .small, look: BrandAppearance.look)
        try await self.page(page, size: .standard, look: BrandAppearance.look, textSize: .large)
        try await self.page(page, size: .tablet, look: BrandAppearance.look)
    }

    @Test("Every page is drawn at the largest text", .enabled(if: wantsPictures), arguments: Page.allCases)
    func largest(_ page: Page) async throws {
        try await self.page(page, size: .whole, look: BrandAppearance.look, textSize: .accessibility3)
    }

    @Test("And with more contrast", .enabled(if: wantsPictures), arguments: [Page.study, .progress, .picked, .right, .miss])
    func contrast(_ page: Page) async throws {
        try await self.page(page, size: .whole, look: .white, increasedContrast: true)
    }

    @Test("A right answer is green and the way on stays violet; a miss is grey")
    func verdicts() async throws {
        let right = try await page(.right, size: .whole, look: .white)
        #expect(right.count(Self.green) > 10_000 && right.count(Self.accent) > 5_000)
        let miss = try await page(.miss, size: .whole, look: .white)
        #expect(miss.count(Self.green) == 0 && miss.count(Self.grey) > 10_000)
    }

    @Test("At night nothing of white's shows")
    func night() async throws {
        for page in [Page.study, .progress, .right] {
            let drawn = try await self.page(page, size: .whole, look: .night)
            // The night's words are nearly these, so a few edges match: a card doesn't.
            #expect([Self.quiet, Self.green, Self.grey].allSatisfy { drawn.count($0) < 1_500 }, "\(page)")
            #expect(drawn.isNear(0x0C0E2C, 4, 1_990), "the night's page")
        }
    }
}
