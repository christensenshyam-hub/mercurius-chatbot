import DesignSystem
import SwiftUI
import Testing
import UIKit
@testable import LessonPlayer

/// The step player as the iPhone draws it, a whole page at a time, on the
/// lesson the app ships.
@Suite("The lesson player's pages in each look")
@MainActor
struct WhitePlayerPageTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let phone = CGSize(width: 393, height: 852)
    private static let small = CGSize(width: 375, height: 667)

    /// The lesson after these actions.
    private func model(_ actions: [PlayerAction], share: UnitShare? = nil,
                       grade: EvaluationOutcome = .evaluated(ResponseEvaluation(status: .meets, feedback: "That is the move."))) throws -> LessonPlayerModel {
        let lesson = LessonCatalog.u1_l3_v1
        let machine = try #require(LessonMachine(content: lesson, attempt: LessonAttempt(lesson: lesson, attemptId: UUID(), now: Date())))
        let model = LessonPlayerModel(machine: machine, host: LessonPlayerHost(
            saveAttempt: { _ in }, evaluate: { _ in grade }, lessonCompleted: { _, _ in }, askMerc: { _ in },
            unitShare: { share }, exit: { _ in }), resumed: false)
        for action in actions { model.send(action) }
        return model
    }

    /// The page in a window of its own, a while after these actions on it.
    private func page(_ model: LessonPlayerModel, size: CGSize = phone, look: BrandLook = .white, textSize: DynamicTypeSize = .large,
                      scale: CGFloat = 1, then actions: [PlayerAction] = []) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        window.rootViewController = UIHostingController(
            rootView: LessonPlayerView(model: model).dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(0.6))
        for action in actions { model.send(action) }
        try await Task.sleep(for: .seconds(1.4))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let folder = UserDefaults.standard.string(forKey: "PageShots") {
            let name = "player-\(model.step.id)-\(model.unitShare == nil)-\(model.record.phase)-\(Int(size.width))-\(look)-\(textSize)-\(model.record.lastSubmission.map { "\($0.status)".prefix(12) } ?? "").png".replacingOccurrences(of: "/", with: "")
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return try Picture(try #require(image.cgImage))
    }

    /// Where the result's fill starts, going up the screen's edge: only the
    /// foot reaches it.
    private func dockTop(_ fill: UInt32, in drawn: Picture) -> Int? {
        var top: Int?
        for y in stride(from: drawn.height - 2, to: 0, by: -1) {
            guard drawn.isNear(fill, 1, y) else { break }
            top = y
        }
        return top
    }

    private func count(_ hex: UInt32, in drawn: Picture, from top: Int) -> Int {
        (top..<drawn.height).reduce(0) { sum, y in sum + (0..<drawn.width).count { drawn.isNear(hex, $0, y) } }
    }

    private static let wrong: [PlayerAction] = [.choose("supported"), .submit]
    private static let right: [PlayerAction] = [.choose("unverified"), .submit]

    @Test("A step with Mina is teal and never violet; a teaching step is Merc's")
    func helperColours() async throws {
        let mina = try await page(model([]))
        #expect(mina.count(0x067A74) >= 5 && mina.count(0x6D3BE8) == 0 && mina.count(0xF1ECFE) == 0)
        #expect(mina.count(0xE3F6F3) > 1000, "the bar's track")
        let lesson = try model(Self.right)
        lesson.send(.advance(from: lesson.step.id))
        let merc = try await page(lesson)
        #expect(merc.count(0x6D3BE8) > 10_000 && merc.count(0xF1ECFE) > 10_000 && merc.count(0x067A74) == 0)
    }

    @Test("Not quite is quiet: a grey foot with no red in it", arguments: [phone, small])
    func miss(size: CGSize) async throws {
        let drawn = try await page(model([]), size: size, then: Self.wrong)
        let top = try #require(dockTop(0xF1F1F4, in: drawn))
        #expect(top > size.height.half && top < Int(size.height) - 150, "\(top)")
        #expect(count(0xDC2626, in: drawn, from: top) == 0 && count(0xFDECEC, in: drawn, from: top) == 0)
        #expect(count(0x000000, in: drawn, from: top) > 200, "its words")
        #expect(count(0x067A74, in: drawn, from: top) > 10_000, "its button")
        // The picked row over it is what says which one was wrong.
        #expect(drawn.count(0xFDECEC) > 5000)
    }

    @Test("A result that was there when the page came up is under it at once")
    func resumed() async throws {
        #expect(try await dockTop(0xDDF5E6, in: page(model(Self.right))) != nil)
    }

    @Test("Correct is green, and the answers stay in view over it", arguments: [phone, small])
    func hit(size: CGSize) async throws {
        let drawn = try await page(model([]), size: size, then: Self.right)
        let top = try #require(dockTop(0xDDF5E6, in: drawn))
        #expect(top > size.height.half, "\(top)")
        #expect(drawn.count(0xDDF5E6) - count(0xDDF5E6, in: drawn, from: top) > 5000, "the row that was right")
        #expect(drawn.count(0xDC2626) == 0)
    }

    @Test("When a second miss names the right answer, the last row ends clear of the result", arguments: [phone, small])
    func revealed(size: CGSize) async throws {
        let lesson = try model([.choose("supported"), .submit, .tryAgain])
        let drawn = try await page(lesson, size: size, then: [.choose("contradicted"), .submit])
        let top = try #require(dockTop(0xF1F1F4, in: drawn))
        // Going up from the result: the page, then the bottom edge of the
        // student's own row, the last one.
        let middle = drawn.width / 2
        // In the middle its fill starts higher than between its round corners,
        // after a soft row.
        let edge = top - 1 - (0..<top).reversed().prefix { drawn.isNear(0xF1F1F4, middle, $0) }.count
        let air = (0..<edge).reversed().prefix { drawn.isNear(0xFFFFFF, middle, $0) }.count
        #expect(air >= 8 && air < 40, "\(air)")
        #expect(drawn.isNear(0xFDECEC, middle, edge - air - 6), "the wrong row, whole")
        #expect(drawn.count(0xDDF5E6) > 5000, "the right one")
    }

    @Test("With very large text the result is on the page, not under it")
    func largeText() async throws {
        let drawn = try await page(model([]), textSize: .accessibility3, then: Self.right)
        #expect(dockTop(0xDDF5E6, in: drawn) == nil && drawn.isNear(0xFFFFFF, 1, 840))
        #expect(drawn.count(0xDDF5E6) > 5000)
    }

    private struct Hints: View {
        let asked: Int?
        @AccessibilityFocusState private var isFocused: Bool
        var body: some View {
            HintCard(hints: ["Look for a percentage."], asked: asked, isResting: true, newestFocused: $isFocused)
        }
    }

    @Test("A hint is a cream card, with Sol on it when it was asked for")
    func hint() throws {
        let asked = try Picture(Hints(asked: 0), look: .white, width: 345, scale: 2)
        let came = try Picture(Hints(asked: nil), look: .white, width: 345, scale: 2)
        for card in [asked, came] {
            #expect(card.isNear(0xFFF3D1, 1, card.height / 2) && card.isNear(0xFFF3D1, 688, card.height / 2))
            #expect(card.isNear(0xFFFFFF, 1, 1), "a round corner")
        }
        #expect(asked.count(0x8A5200) > 30 && came.count(0x8A5200) == 0, "his name")
        #expect(asked.height > came.height)
    }

    /// The lesson's last step, with every answer before it right.
    private func atTheEnd(share: UnitShare?) async throws -> LessonPlayerModel {
        let lesson = try model([], share: share)
        try await walk(lesson, to: "finish")
        return lesson
    }

    private func walk(_ lesson: LessonPlayerModel, to end: String) async throws {
        while lesson.step.id != end {
            let step = lesson.step.id
            if let activity = lesson.step.activity {
                switch activity.kind {
                case .choice(let choice): choice.correct.forEach { lesson.send(.choose($0)) }
                case .claimSelection(let claims): claims.correct.forEach { lesson.send(.toggleClaim($0)) }
                case .shortResponse, .practice: lesson.send(.editText("I would look for the study first."))
                }
                lesson.send(.submit)
                while lesson.record.phase == .awaitingGrade { try await Task.sleep(for: .milliseconds(20)) }
            }
            lesson.send(.advance(from: step))
            try #require(lesson.step.id != step, "stuck on \(step)")
        }
    }

    @Test("A written answer nobody could check, or not there yet, is quiet too, and its words fit", arguments: [phone, small])
    func written(size: CGSize) async throws {
        let long = String(repeating: "You found a good place to look, and there is one more thing to say about it. ", count: 5)
        for grade in [EvaluationOutcome.failed(.offline), .evaluated(ResponseEvaluation(status: .notYet, feedback: long))] {
            let lesson = try model([], grade: grade)
            try await walk(lesson, to: "transfer")
            let drawn = try await page(lesson, size: size, then: [.editText("I would look for the study first."), .submit])
            #expect((lesson.record.lastSubmission?.status == .ungraded(.offline)) == (grade == .failed(.offline)))
            let top = try #require(dockTop(0xF1F1F4, in: drawn))
            // The words scroll past a third of the page: the question keeps the rest.
            #expect(top > Int(size.height * 0.35), "\(top)")
            #expect(count(0xDC2626, in: drawn, from: top) == 0 && count(0x000000, in: drawn, from: top) > 200)
        }
    }

    @Test("The end has the unit's ring in Merc's violet; Basics and very large text do without")
    func finish() async throws {
        // The bar at the top has the soft violet too, so ask under it.
        let track = UInt32(0xF1ECFE), share = UnitShare(before: 2, done: 3, total: 4)
        for size in [Self.phone, Self.small] {
            let ring = try await page(atTheEnd(share: share), size: size)
            #expect(count(track, in: ring, from: 200) > 800, "\(size)")
            #expect(ring.count(0x067A74) == 0 && ring.count(0x6D3BE8) > 10_000)
        }
        #expect(try await count(track, in: page(atTheEnd(share: nil)), from: 200) < 50)
        #expect(try await count(track, in: page(atTheEnd(share: share), textSize: .accessibility3), from: 200) < 50)
    }

    @Test("At night nothing of the white page is there")
    func night() async throws {
        let drawn = try await page(model([]), look: .night, then: Self.right)
        for hex: UInt32 in [0xDDF5E6, 0xE3F6F3, 0xF1F1F4, 0x8F8F8F] { #expect(drawn.count(hex) < 60, "\(hex)") }
        #expect(dockTop(0xDDF5E6, in: drawn) == nil)
    }

    @Test("On an iPad the page is one column in the middle, and the foot reaches both sides")
    func pad() async throws {
        let drawn = try await page(model(Self.right), size: CGSize(width: 834, height: 1194))
        let top = try #require(dockTop(0xDDF5E6, in: drawn))
        #expect(drawn.isNear(0xDDF5E6, 832, 1190))
        // Its round corners start higher than its edge.
        for x in [40, 793] { #expect((200..<top - 40).allSatisfy { drawn.isNear(0xFFFFFF, x, $0) }) }
    }
}

private extension CGFloat {
    var half: Int { Int(self / 2) - 60 }
}
