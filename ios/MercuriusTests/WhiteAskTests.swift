import NetworkingKit
import SwiftUI
import Testing
import UIKit
@testable import ChatFeature
@testable import DesignSystem

/// The "Merc asks" card, the composer and the empty chat as the iPhone draws
/// them on white. The package tests run on the Mac, which has neither the look
/// nor the iPhone's composer.
@Suite("Ask on white")
@MainActor
struct WhiteAskTests {
    typealias Picture = WhiteComponentTests.Picture

    /// A card on a 393 point screen, less the thread's margins.
    private static let cardWidth: CGFloat = 361
    /// `CardFitsUITests` holds the whole app to the same number.
    private static let tallest = 340

    // MARK: The card

    /// The fullest card's words (`StubRelay.first`): two lines each.
    private static let prompt = "If you added 3 mol more hydrogen and no oxygen, what would happen to the water?"
    private static let labels = ["More water would form, up to one mole for each mole of hydrogen",
                                 "The same amount would form, with more hydrogen left over",
                                 "Less water would form, because hydrogen takes up the oxygen"]

    private static func state(_ status: CoachCardState.Status = .open, labels: [String] = labels,
                              kind: CoachCardKind = .singleChoice) -> CoachCardState {
        let choices = zip(["a", "b", "c"], labels).map { CoachChoice(id: $0, label: $1) }
        return CoachCardState(status: status,
                              card: CoachCardPayload(cardId: "c1", turn: 0, kind: kind, prompt: prompt, choices: choices),
                              token: "t0")
    }

    private static func card(_ state: CoachCardState, _ style: MercAsksPresentation.Style = .full(interactive: true)) -> some View {
        MercAsksCard(messageId: UUID(), card: state, presentation: .init(style: style), actions: .readOnlyActions)
    }

    private static func drawn(_ state: CoachCardState, _ style: MercAsksPresentation.Style = .full(interactive: true),
                              look: BrandLook = .white, scale: CGFloat = 2) throws -> Picture {
        try Picture(card(state, style), look: look, width: cardWidth, scale: scale)
    }

    /// More of a colour than the soft edges of letters and faces add up to,
    /// and less than any fill.
    private static let trace = 2_500

    /// Where the lines across the card at its right end are, in points: the
    /// top and bottom edges of its rows. A line, not a letter: 20 points of it.
    private static func edges(_ hex: UInt32, in picture: Picture) -> [Double] {
        let run = (picture.width - 2 * 40)..<(picture.width - 2 * 20)
        let hits = (0..<picture.height).filter { y in run.allSatisfy { picture.isNear(hex, $0, y) } }
        return hits.enumerated().filter { $0.offset == 0 || hits[$0.offset - 1] != $0.element - 1 }.map { Double($0.element) / 2 }
    }

    @Test("The fullest card is at most 340 points tall, and each answer at least 44")
    func fullestCard() throws {
        let card = try Self.drawn(Self.state())
        #expect(card.height <= 2 * Self.tallest, "\(Double(card.height) / 2) points")
        let edges = Self.edges(0x8F8F8F, in: card)
        try #require(edges.count == 6, "\(edges)")
        for row in stride(from: 0, to: 6, by: 2) { #expect(edges[row + 1] + 1 - edges[row] >= 44) }
    }

    @Test("Answers of one line are 44 points tall and 8 apart")
    func shortAnswers() throws {
        let card = try Self.drawn(Self.state(labels: ["It would increase", "It would stay the same", "It would decrease"]))
        let edges = Self.edges(0x8F8F8F, in: card)
        try #require(edges.count == 6, "\(edges)")
        for row in stride(from: 0, to: 6, by: 2) { #expect(abs(edges[row + 1] + 1 - edges[row] - 44) <= 0.5) }
        for row in [1, 3] { #expect(abs(edges[row + 1] - edges[row] - 1 - 8) <= 0.5, "8 between two") }
    }

    @Test("An open card has no panel: nothing on it is the soft fill, and its edges are grey")
    func openCard() throws {
        let card = try Self.drawn(Self.state())
        #expect(card.count(0xF1ECFE) < Self.trace && card.count(0xDDF5E6) < Self.trace)
        #expect(card.count(0x8F8F8F) > 3 * 2 * 600)
    }

    @Test("The answer that was sent has the soft fill and the accent's edge; the others lose theirs")
    func pickedRow() throws {
        var sent = Self.state()
        _ = sent.beginReply(serverMessageId: "m1", choiceId: "a", text: nil, submissionId: "s1")
        let card = try Self.drawn(sent, .full(interactive: false))
        #expect(card.count(0xF1ECFE) > 40_000)
        #expect(card.count(0x6D3BE8) > 2 * 600)
        #expect(Self.edges(0x8F8F8F, in: card).isEmpty)
        #expect(Self.edges(0xE0E0E0, in: card).count == 4)
    }

    @Test("Once it is over the right answer is green, whatever was picked")
    func rightRow() throws {
        func over(picked: String) throws -> Picture {
            var state = Self.state()
            _ = state.beginReply(serverMessageId: "m1", choiceId: picked, text: nil, submissionId: "s1")
            state.apply(CoachStateEvent(requestId: nil, messageId: "m1", cardId: "c1", turn: 1, status: .explained, token: "t1",
                                        pick: CoachPick(choiceId: picked, result: picked == "b" ? .correct : .incorrect),
                                        resolution: CoachResolution(by: .student, outcome: .explained, answer: .init(
                                            correctChoiceId: "b", correctLabel: Self.labels[1], why: "Oxygen runs out first."))))
            return try Self.drawn(state, .closed)
        }
        let wrong = try over(picked: "a"), right = try over(picked: "b")
        #expect(wrong.count(0xDDF5E6) > 40_000 && wrong.count(0xF1ECFE) > 40_000)
        #expect(right.count(0xDDF5E6) > 40_000 && right.count(0xF1ECFE) < Self.trace, "one row, not two fills")
        #expect(wrong.count(0x127A43) > 2 * 600)
    }

    @Test("The card that is coming is no taller than the one that comes")
    func skeleton() throws {
        let coming = try Self.drawn(CoachCardState(status: .pending), .pending)
        let short = try Self.drawn(Self.state(labels: ["It would increase", "It would stay the same", "It would decrease"]))
        #expect(coming.height <= 2 * Self.tallest && abs(coming.height - short.height) <= 2 * 8)
        #expect(coming.count(0xF1ECFE) < Self.trace)
        #expect(Self.edges(0x8F8F8F, in: coming).isEmpty && Self.edges(0xE0E0E0, in: coming).count == 6, "nothing to tap")
    }

    @Test("At night the card keeps its panel, its gaps and its small corners")
    func nightCard() throws {
        let night = try Self.drawn(Self.state(), look: .night)
        #expect(night.count(0xF1ECFE) < Self.trace && night.count(0xFFFFFF) < Self.trace)
        // `docs/r2-fixes/HANDOFF.md`: 337 for this one.
        #expect(abs(Double(night.height) / 2 - 337) <= 1.5, "\(Double(night.height) / 2)")
    }

    @Test("With no room for him at the top of the list his face is there instead; at night he shrinks as before")
    func facesAtTheTop() async throws {
        /// How much of the face shows, with that much of the list over it.
        func face(_ look: BrandLook, under top: CGFloat) async throws -> Int {
            let merc = MercMotion()
            let page = MercSlot(merc: merc, spot: .home) { Color(red: 0, green: 1, blue: 0).frame(width: 28, height: 28) }
                .padding(.top, top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .coordinateSpace(.named(messageListSpace))
                .mercWindow()
                .mercStage(merc)
            return try await Self.inWindow(page, look: look).count(0x00FF00)
        }
        let near = try await face(.white, under: 4), clear = try await face(.white, under: 40)
        let night = try await face(.night, under: 4)
        // 28 points square, two pixels to a point: all of it, so nobody stands on it.
        #expect(near > 3_000, "\(near)")
        #expect(clear < 100 && night < 100, "\(clear), \(night)")
    }

    // MARK: Before the answer

    @Test("The three ways to say where you are have a grey edge and room to tap")
    func commitLine() throws {
        let drawn = try Picture(CommitPromptView(onChoose: { _ in }), look: .white, width: Self.cardWidth, scale: 2)
        #expect(drawn.count(0x8F8F8F) > 3 * 2 * 100 && drawn.count(0x6D3BE8) > 100)
        #expect(drawn.count(0xF1ECFE) < Self.trace)
    }

    // MARK: The composer

    private static func composer(_ text: String, isSending: Bool = false, isLesson: Bool = false) -> some View {
        ChatInputBar(text: .constant(text), isSending: isSending, attachment: nil, isPreparingAttachment: false,
                     attachmentError: nil, characterLimit: 4000, onSend: {}, onCancel: {}, onAttachImage: { _ in },
                     onRemoveAttachment: {}, useBrandSend: isLesson, backgroundFade: isLesson, showsCamera: !isLesson)
    }

    /// The composer over an empty page in a window, two pixels to a point:
    /// `ImageRenderer` draws no text field.
    private static func inWindow(_ view: some View, look: BrandLook) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        window.rootViewController = UIHostingController(rootView: ZStack(alignment: .top) {
            BrandColor.background.ignoresSafeArea()
            view
        }.brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try Picture(try #require(image.cgImage))
    }

    /// A circle 44 points across, less its arrow, at two pixels to a point.
    private static let circle = 5_000...6_200

    @Test("Send is the accent with something to send and grey with nothing, in a chat and in a lesson", arguments: [false, true])
    func send(isLesson: Bool) async throws {
        let on = try await Self.inWindow(Self.composer("Hi", isLesson: isLesson), look: .white)
        let off = try await Self.inWindow(Self.composer("", isLesson: isLesson), look: .white)
        #expect(Self.circle.contains(on.count(0x6D3BE8)), "\(on.count(0x6D3BE8))")
        #expect(on.count(0xF1F1F4) < 500)
        #expect(Self.circle.contains(off.count(0xF1F1F4)), "\(off.count(0xF1F1F4))")
        #expect(off.count(0x6D3BE8) < 50, "the camera and the library are quiet")
        #expect(off.count(0x8F8F8F) > 2 * 300, "the field's edge")
    }

    @Test("While Merc replies the button is Stop: white with an edge")
    func stop() async throws {
        let stop = try await Self.inWindow(Self.composer("", isSending: true), look: .white)
        #expect(stop.count(0xF1F1F4) < 500 && stop.count(0x6D3BE8) < 50)
        #expect(stop.count(0x000000) > 400, "the square and the glyphs")
    }

    // MARK: The empty chat

    @Test("A starter prompt is a white row with a grey edge and no bar down its side")
    func starterPrompts() async throws {
        let empty = EmptyChatView(suggestions: ["What is a token?", "How do you learn?"], onSuggestion: { _ in })
        let white = try await Self.inWindow(empty, look: .white)
        let night = try await Self.inWindow(empty, look: .night)
        #expect(white.count(0x8F8F8F) > 800 && night.count(0x8F8F8F) < 100, "\(white.count(0x8F8F8F)), \(night.count(0x8F8F8F))")
        // The night one's bar, at the row's left end.
        let left = 2 * 16 + 4
        let bars = (0..<white.height).count { white.isNear(0x6D3BE8, left, $0) }
        #expect(bars == 0)
    }
}
