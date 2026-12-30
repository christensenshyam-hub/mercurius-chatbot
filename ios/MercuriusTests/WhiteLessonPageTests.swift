import DesignSystem
import EngagementFeature
import NetworkingKit
import SwiftUI
import Testing
import UIKit
@testable import ChatFeature

/// The chat lesson as the iPhone draws it. Every lesson and reply here is
/// invented.
@Suite("The lesson in each look")
@MainActor
struct WhiteLessonPageTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let quiz = QuizBlock(stem: "Which one is a token?", options: ["A whole page", "A piece of a word"],
                                        answerIndex: 1, isComplete: true)

    private func check(_ look: BrandLook, pick: Int? = nil, isEnabled: Bool = true) throws -> Picture {
        try Picture(CheckQuizCard(quiz: Self.quiz, bodySize: 17, stemFont: .system(size: 17, weight: .semibold),
                                  isEnabled: isEnabled, answeredIndex: pick, onSelect: { _ in }),
                    look: look, width: 320)
    }

    /// Runs of a colour down the middle of a picture: the rows of a check.
    private func rows(of hex: UInt32, in picture: Picture, x: Int) -> [Range<Int>] {
        var found: [Range<Int>] = [], start: Int?
        for y in 0...picture.height {
            let isIn = y < picture.height && picture.isNear(hex, x, y)
            if isIn, start == nil { start = y }
            if !isIn, let from = start { found.append(from..<y); start = nil }
        }
        return found
    }

    // MARK: The check

    @Test("A check has no panel on white; its rows are at least 48 tall with a grey edge")
    func openCheck() throws {
        let drawn = try check(.white)
        // A smooth edge can be any shade: a fill is thousands.
        #expect(drawn.count(0xF1ECFE) < 40, "no panel, no fill")
        // Up the left edge of the rows: the edge, 8 apart.
        let edges = rows(of: 0x8F8F8F, in: drawn, x: 0)
        #expect(edges.count == 2, "\(edges)")
        // The corners curve away from x = 0, 14 at each end.
        #expect(edges.allSatisfy { $0.count >= 48 - 2 * 15 }, "\(edges)")
        #expect(drawn.isNear(0xFFFFFF, 2, 2), "the question stands on the page")
    }

    @Test("One on an older reply is a hairline: it can't be tapped")
    func oldCheck() throws {
        let drawn = try check(.white, isEnabled: false)
        #expect(rows(of: 0x8F8F8F, in: drawn, x: 0).isEmpty && rows(of: 0xE0E0E0, in: drawn, x: 0).count == 2)
        // And its words are as dark as ever.
        #expect(drawn.count(0x000000) > 100)
    }

    @Test("Right is green with a check, a wrong pick red with a cross, and nothing moves")
    func gradedCheck() throws {
        let open = try check(.white), wrong = try check(.white, pick: 0), right = try check(.white, pick: 1)
        #expect(wrong.height == open.height && right.height == open.height)
        #expect(wrong.count(0xDDF5E6) > 5000 && wrong.count(0xFDECEC) > 5000)
        #expect(right.count(0xDDF5E6) > 5000 && right.count(0xFDECEC) == 0)
        #expect(wrong.count(0x127A43) > 100 && wrong.count(0xDC2626) > 100)
    }

    @Test("At night the check is what it was")
    func nightCheck() throws {
        let drawn = try check(.night, pick: 0)
        #expect(drawn.count(0xDDF5E6) == 0 && drawn.count(0xFDECEC) == 0)
        #expect(!drawn.isNear(0x0B0E2E, 160, 4), "it has its panel")
    }

    // MARK: The cards

    @Test("The key idea is the soft fill, the example the quiet one, neither with an edge")
    func cards() throws {
        let font = Font.system(size: 17)
        for (card, fill) in [(AnyView(KeyIdeaCard(text: "A token is a piece of text.", bodySize: 17, font: font)), UInt32(0xF1ECFE)),
                             (AnyView(ExampleCard(text: "“un” and “happy”.", bodySize: 17, font: font)), 0xF1F1F4)] {
            let drawn = try Picture(card, look: .white, width: 320)
            let y = drawn.height / 2
            #expect(drawn.isNear(fill, 0, y) && drawn.isNear(fill, 319, y))
            #expect(drawn.isNear(0xFFFFFF, 1, 1), "a round corner")
            #expect(drawn.count(0x000000) > 50)
        }
    }

    @Test("A question to tap has a control's edge, one to read is a soft card")
    func callout() throws {
        func drawn(isTappable: Bool) throws -> Picture {
            let message = ChatMessage(role: .assistant, content: "[CHECK]What would you try first?[/CHECK]")
            return try Picture(MessageBubbleView(message: message, lessonStyle: true, onCheckTap: isTappable ? {} : nil),
                               look: .white, width: 393)
        }
        let tappable = try drawn(isTappable: true), plain = try drawn(isTappable: false)
        #expect(tappable.count(0x8F8F8F) > 300 && tappable.count(0xF1ECFE) < 40)
        #expect(plain.count(0xF1ECFE) > 5000 && plain.count(0x8F8F8F) < 60)
    }

    @Test("A lesson reply stands on the page at the margin, under his name in his colour, with no green dot")
    func reply() throws {
        let message = ChatMessage(role: .assistant, content: "Models read text in small pieces called tokens.")
        let white = try Picture(MessageBubbleView(message: message, lessonStyle: true), look: .white, width: 393, scale: 2)
        #expect(white.count(0x6D3BE8) > 20 && white.count(0x127A43) == 0)
        let left = try #require((0..<white.width).first { x in (0..<white.height).contains { white.isNear(0x000000, x, $0) } })
        #expect((32...36).contains(left), "the first letter at \(left) of 2x")
        let night = try Picture(MessageBubbleView(message: message, lessonStyle: true), look: .night, width: 393, scale: 2)
        #expect(night.count(0x6D3BE8) == 0 && !night.isNear(0x0B0E2E, 200, night.height - 20), "at night it has its bubble")
    }

    // MARK: The coach

    @Test("The coach has no panel on white, and Mina's words are teal in her lessons")
    func coach() throws {
        let merc = try Picture(MercCoachCard(line: "I'll help you see how a model reads."), look: .white, width: 393)
        #expect(merc.isNear(0xFFFFFF, 20, merc.height / 2) && merc.isNear(0xFFFFFF, 390, merc.height / 2))
        #expect(merc.isNear(0xFFFFFF, 380, merc.height - 6) && merc.count(0x6D3BE8) > 20)
        let mina = try Picture(MercCoachCard(line: "We'll check a source.", performer: .mina), look: .white, width: 393, scale: 2)
        #expect(mina.count(0x067A74) > 40 && mina.count(0x6D3BE8) == 0)
        let night = try Picture(MercCoachCard(line: "I'll help you see how a model reads."), look: .night, width: 393)
        #expect(!night.isNear(0x0B0E2E, 24, night.height / 2), "at night it has its panel")
    }

    // MARK: The game

    @Test("The game's card is white with a control's edge and Sol's fill behind its picture only")
    func game() throws {
        let offer = PracticeGameOffer(title: "Play Catch Merc", detail: "Spot the detail Merc made up.") {}
        let drawn = try Picture(PracticeGameButton(offer), look: .white, width: 342)
        #expect(drawn.height >= 80 && drawn.isNear(0x8F8F8F, 171, 0) && drawn.isNear(0xFFFFFF, 300, 8))
        let cream = drawn.count(0xFFF3D1)
        #expect(cream > 1500 && cream < 56 * 56, "\(cream)")
        #expect(drawn.count(0x8A5200) > 20)
        let art = PracticeGameArt(picture: Image(systemName: "square.fill"), background: .white, inkHC: .black)
        let pictured = PracticeGameOffer(title: "Play", detail: "One.", art: art) {}
        #expect(try Picture(PracticeGameButton(pictured), look: .white, width: 342).count(0x8A5200) == 0)
        // The slim row stays as it was, without the tile.
        #expect(try Picture(PracticeGameButton(offer, style: .row), look: .white, width: 342).count(0xFFF3D1) == 0)
    }

    // MARK: Whole pages

    /// A page in a window of its own, `seconds` after it came up.
    private func page(_ view: some View, size: CGSize = CGSize(width: 375, height: 667), look: BrandLook = .white,
                      textSize: DynamicTypeSize = .large, after seconds: Double = 1.8) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(seconds))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let folder = UserDefaults.standard.string(forKey: "PageShots") {
            let name = "\(Int(size.width))-\(look)-\(textSize)-\(Int(seconds * 10))-\(UUID().uuidString.prefix(4)).png"
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return try Picture(try #require(image.cgImage))
    }

    private func complete(isCalm: Bool = false, basics: Bool = false, before: Int = 2, hasGame: Bool = true) -> LessonCompleteOverlay {
        LessonCompleteOverlay(
            lessonTitle: "Reward hacking & specification gaming", nextStop: .lesson(number: 4, title: "Review: ethics & alignment"),
            unitLabel: "UNIT 05", lessonNumber: 3, reduceMotion: false, onNext: {}, onBackToLessons: {}, onDismiss: {},
            basicsWrapUp: basics ? BasicsWrapUp(tryThisToday: "Ask a chatbot one question.") : nil,
            share: UnitShare(before: before, done: 3, total: 4),
            practiceGame: hasGame ? PracticeGameOffer(title: "Play Ethics Adventure", detail: "Decide how a voice clone gets used.") {} : nil,
            isCalm: isCalm)
    }

    /// The main button's fill, between its round end and its words.
    private func button(in drawn: Picture) -> Range<Int>? {
        rows(of: 0x6D3BE8, in: drawn, x: 52).filter { $0.count >= 44 }.last
    }

    @Test("On the smallest iPhone the complete page is white, with its ring and its main button in view")
    func completePage() async throws {
        for textSize in [DynamicTypeSize.large, .xxxLarge, .accessibility3] {
            let drawn = try await page(complete(), textSize: textSize, after: 3.6)
            let main = try #require(button(in: drawn), "\(textSize)")
            #expect(main.upperBound < 667, "\(textSize): \(main)")
            #expect(drawn.isNear(0xFFFFFF, 2, 300) && drawn.isNear(0xFFFFFF, 2, 2) && drawn.isNear(0xFFFFFF, 372, 660))
            // The track of the ring, only where the text leaves it room.
            let hasRing = drawn.count(0xF1ECFE) > 400
            #expect(hasRing == !textSize.isAccessibilitySize, "\(textSize): \(drawn.count(0xF1ECFE))")
        }
    }

    @Test("With a certificate the main button stays in view, and only a chosen way out leaves")
    func certificate() async throws {
        let card = CertificateReadyCard(kind: .basics, name: "Sample Student", compact: true, onOpen: {}, onDeepDive: {})
        for size in [CGSize(width: 375, height: 667), CGSize(width: 402, height: 874)] {
            let drawn = try await page(complete(basics: true).environment(\.lessonCompleteAccessory, AnyView(card)),
                                       size: size, after: 1.8)
            let main = try #require(button(in: drawn))
            #expect(main.upperBound < Int(size.height))
        }
        #expect(!LessonCompleteOverlay.offersDismiss(holdsAccessory: true))
    }

    @Test("The keyboard the last answer left up gives way to the page")
    func keyboard() async throws {
        struct Host: View {
            @State private var isDone = false
            @FocusState private var isTyping: Bool
            let page: LessonCompleteOverlay
            var body: some View {
                ZStack {
                    TextField("Answer", text: .constant("")).focused($isTyping)
                    if isDone { page }
                }
                .task {
                    isTyping = true
                    try? await Task.sleep(for: .seconds(1))
                    isDone = true
                }
            }
        }
        let drawn = try await page(Host(page: complete()), after: 4.5)
        let main = try #require(button(in: drawn))
        #expect(main.lowerBound > 440, "\(main)")
    }

    @Test("On an iPad, either way up, the words and the buttons stay in one column in the middle")
    func wide() async throws {
        for size in [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)] {
            let drawn = try await page(complete(), size: size, after: 3.6)
            let y = try #require((0..<drawn.height).last { drawn.isNear(0x6D3BE8, drawn.width / 2 - 180, $0) }) - 20
            let left = try #require((0..<drawn.width).first { drawn.isNear(0x6D3BE8, $0, y) })
            let right = try #require((0..<drawn.width).last { drawn.isNear(0x6D3BE8, $0, y) })
            #expect(right - left <= 480 - 48 && abs((left + right) / 2 - drawn.width / 2) <= 1, "\(left) to \(right)")
            _ = try await page(lesson(isBasics: false), size: size, after: 1.5)
        }
    }

    @Test("Confetti flies once for a new lesson, and never for a calm one, Basics, or one done before")
    func confetti() async throws {
        /// Pixels in the two colours nothing else on the page has.
        func pieces(_ view: LessonCompleteOverlay, at seconds: Double) async throws -> Int {
            let drawn = try await page(view, after: seconds)
            return drawn.count(0x17B39B) + drawn.count(0xCF1F43)
        }
        let isStill = UIAccessibility.isReduceMotionEnabled
        #expect(try await (pieces(complete(), at: 1.2) > 100) == !isStill)
        #expect(try await pieces(complete(), at: 4) == 0)
        #expect(try await pieces(complete(isCalm: true), at: 1.2) == 0)
        #expect(try await pieces(complete(basics: true), at: 1.2) == 0)
        #expect(try await pieces(complete(before: 3), at: 1.2) == 0)
    }

    @Test("At night the complete screen is still a sheet over the lesson")
    func nightComplete() async throws {
        let drawn = try await page(complete(), look: .night, after: 1.5)
        #expect(drawn.count(0xFFFFFF) < 20_000 && drawn.count(0xF1ECFE) < 100)
    }

    /// A lesson on its intro: nothing is sent before its button is tapped.
    private func lesson(isBasics: Bool) throws -> some View {
        let api = APIClient(environment: APIEnvironment(baseURL: try #require(URL(string: "https://lesson.invalid"))),
                            sessionIdentity: SessionIdentity())
        return CurriculumLessonView(
            lessonId: isBasics ? "b9_l1" : "u9_l1", unitLabel: "UNIT 09", lessonNumber: 1, title: "What happens when you type a message",
            objective: "Send your first message to a chatbot.", starter: "", resumeConversationId: nil, apiClient: api,
            sessionIdentity: SessionIdentity(), chatStore: nil, onStarted: { _, _ in }, onLessonComplete: { _ in }, onExit: {},
            completedInUnit: 0, totalInUnit: 4, basics: isBasics ? BasicsLessonOptions() : nil,
            practiceGame: isBasics ? nil : PracticeGameOffer(title: "Play Catch Merc", detail: "Spot the detail Merc made up.") {})
    }

    @Test("The lesson opens on one page with a full-width button 52 tall")
    func intro() async throws {
        for basics in [false, true] {
            let view = try lesson(isBasics: basics)
            for textSize in [DynamicTypeSize.large, .accessibility5] {
                let drawn = try await page(view, textSize: textSize, after: 1.5)
                let main = try #require(button(in: drawn))
                // A row at each end is part of a point.
                #expect(textSize == .large ? (49...52).contains(main.count) : main.count > 52, "\(main)")
                #expect(main.upperBound <= 667 - 15)
                #expect(drawn.isNear(0x6D3BE8, 187, main.lowerBound + 3) && drawn.isNear(0xFFFFFF, 22, main.lowerBound + 26))
            }
        }
    }
}
