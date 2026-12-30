import DesignSystem
import NetworkingKit
import SwiftUI
import Testing
import UIKit
@testable import ChatFeature
@testable import SettingsFeature

/// Settings, History and the quiz as the iPhone draws them in each look, in a
/// window of their own, on phones and iPads of each size.
@MainActor
@Suite("Settings, History and the quiz on white", .serialized)
struct WhiteRestTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let border: UInt32 = 0xE0E0E0, controlEdge: UInt32 = 0x8F8F8F
    private static let small = CGSize(width: 375, height: 667), standard = CGSize(width: 393, height: 852)
    private static let tablet = CGSize(width: 820, height: 1180)
    /// Fewer pixels than this are the soft edge of something else's letters.
    private static let speck = 200

    /// `-PageShots <folder>` keeps what was drawn.
    private func drawn(_ view: some View, named name: String, size: CGSize = standard, look: BrandLook = .white,
                       textSize: DynamicTypeSize = .large, increasedContrast: Bool = false, scrolledTo end: Bool = false,
                       after: Double = 0.6) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look == .white ? .light : .dark
        if increasedContrast { window.traitOverrides.accessibilityContrast = .high }
        window.rootViewController = UIHostingController(rootView: view.dynamicTypeSize(textSize).brandLook(look))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(after))
        if end, let list = Self.scroll(in: window) {
            // Twice: a list learns its height as its rows come up.
            for _ in 0..<2 {
                list.setContentOffset(CGPoint(x: 0, y: max(0, list.contentSize.height + list.adjustedContentInset.bottom
                                                               - list.bounds.height)), animated: false)
                try await Task.sleep(for: .seconds(0.3))
            }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        if let folder = UserDefaults.standard.string(forKey: "PageShots") {
            let file = "\(name)-\(Int(size.width))-\(look)-\(textSize)\(increasedContrast ? "-hc" : "")\(end ? "-end" : "").png"
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
        }
        return try Picture(try #require(image.cgImage))
    }

    private static func scroll(in view: UIView) -> UIScrollView? {
        (view as? UIScrollView) ?? view.subviews.lazy.compactMap { scroll(in: $0) }.first
    }

    // MARK: Groups of rows

    /// Groups of one, two and three rows, each row 60 tall.
    private struct Groups: View {
        @Environment(\.brandLook) private var look

        var body: some View {
            Form {
                ForEach(1..<4) { count in
                    Section {
                        ForEach(0..<count, id: \.self) { index in
                            Text(verbatim: " ").frame(height: 60).listRowInsets(EdgeInsets())
                                .whiteFormRow(FormRowPlace(index, of: count))
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(BrandColor.background)
        }
    }

    /// The parts of a picture its lines close off from the page round them:
    /// how many there are, leaving out specks.
    private static func closedParts(_ picture: Picture) -> Int {
        let width = picture.width, height = picture.height
        var seen = (0..<height).flatMap { y in (0..<width).map { picture.luminance($0, y) < 750 } }
        var parts = 0
        for start in seen.indices where !seen[start] {
            var size = 0, next = [start]
            seen[start] = true
            while let at = next.popLast() {
                size += 1
                let (x, y) = (at % width, at / width)
                for (near, isInside) in [(at - 1, x > 0), (at + 1, x < width - 1), (at - width, y > 0), (at + width, y < height - 1)]
                where isInside && !seen[near] {
                    seen[near] = true
                    next.append(near)
                }
            }
            if size > 2000 { parts += 1 }
        }
        return parts
    }

    /// A corner the system had cut off would let the page into its row.
    @Test("On white a hairline goes the whole way round each group, and nothing does at night")
    func groups() async throws {
        let white = try await drawn(Groups(), named: "groups")
        #expect(white.count(Self.border) > 2000)
        // The page and the three groups, whose lines between rows stop short
        // of the edge; or every row by itself, where they don't.
        #expect([1 + 3, 1 + 6].contains(Self.closedParts(white)))
        let night = try await drawn(Groups(), named: "groups", look: .night)
        #expect(night.count(Self.border) < Self.speck)
    }

    // MARK: Settings

    private final class Session: SessionResetting {
        func existing() throws -> String? { "0f8fad5b-d9cb-469f-a165-70867728950e" }
        func current() throws -> String { "0f8fad5b-d9cb-469f-a165-70867728950e" }
        func reset() throws {}
        func withdraw() throws {}
    }

    private func settings(hasSaved: Bool = true) -> SettingsViewModel {
        let model = SettingsViewModel(sessionStorage: Session(), themeStore: ThemePreferenceStore())
        model.coachAvailable = true
        model.keepsTestDates = true
        model.keepsStudyDays = true
        model.studyControls = .init(isOn: { true }, setOn: { _ in }, hasSaved: { hasSaved }, clear: {},
                                    canUndoClear: { !hasSaved }, undoClear: { true })
        model.usageControls = .init(isOn: { false }, setOn: { _ in })
        model.reminderControls = .init(isOn: { true }, setOn: { _ in })
        return model
    }

    @Test("Settings and its pages: white, with every group in its hairline", arguments: [small, standard, tablet])
    func settingsPages(size: CGSize) async throws {
        for end in [false, true] {
            let page = try await drawn(SettingsView(model: settings(), dismissAction: {}), named: "settings", size: size, scrolledTo: end)
            #expect(page.isNear(0xFFFFFF, 4, page.height / 2) && page.count(Self.border) > 1000)
            let privacy = try await drawn(NavigationStack { PrivacyChoicesView(model: settings()) }, named: "privacy", size: size,
                                          scrolledTo: end)
            #expect(privacy.isNear(0xFFFFFF, 4, privacy.height / 2) && privacy.count(Self.border) > 1000)
        }
        let undo = try await drawn(SettingsView(model: settings(hasSaved: false), dismissAction: {}), named: "settings-undo", size: size)
        #expect(undo.count(Self.border) > 1000)
        _ = try await drawn(NavigationStack { HowMercuriusTeachesView(answersFirst: true) }, named: "teaches", size: size)
        _ = try await drawn(NavigationStack { MercLimitsPage() }, named: "limits", size: size)
    }

    /// Opened from a debate, Settings is in Mars's colours.
    @Test("The device-only reset's words stand on a solid fill, whoever's colours are worn")
    func deviceReset() async throws {
        for (theme, ink, fill) in [(BrandTheme.merc, UInt32(0x6D3BE8), UInt32(0xF1ECFE)), (.mars, 0xCF1F43, 0xFDECEE),
                                   (.luna, 0x4F63CC, 0xEDF1FF)] {
            let sheet = DeviceOnlyResetSheet(notice: DeviceOnlyResetNotice(sessionId: "0f8fad5b-d9cb-469f-a165-70867728950e"),
                                             onReset: {}, onCancel: {})
            let page = try await drawn(sheet.brandTheme(theme), named: "device-reset-\(theme)", size: Self.small)
            #expect(page.count(fill) > 20_000 && page.count(ink) > 200, "\(theme)")
            #expect(page.count(0xFDECEC) > 20_000 && page.count(0xB91C1C) > 200)
        }
        let sheet = DeviceOnlyResetSheet(notice: DeviceOnlyResetNotice(sessionId: nil), onReset: {}, onCancel: {})
        _ = try await drawn(sheet, named: "device-reset", size: Self.small, look: .night)
    }

    @Test("The largest text, and Increase Contrast")
    func settingsSettings() async throws {
        for (text, contrast) in [(DynamicTypeSize.accessibility5, false), (.large, true)] {
            for end in [false, true] {
                _ = try await drawn(SettingsView(model: settings(), dismissAction: {}), named: "settings", size: Self.small,
                                    textSize: text, increasedContrast: contrast, scrolledTo: end)
            }
            _ = try await drawn(SettingsView(model: settings(), dismissAction: {}), named: "settings-whole",
                                size: CGSize(width: 375, height: 2000), textSize: text, increasedContrast: contrast)
            _ = try await drawn(NavigationStack { PrivacyChoicesView(model: settings()) }, named: "privacy", size: Self.small,
                                textSize: text, increasedContrast: contrast)
            _ = try await drawn(NavigationStack { HowMercuriusTeachesView(answersFirst: true) }, named: "teaches", size: Self.small,
                                textSize: text, increasedContrast: contrast)
        }
    }

    @Test("At the largest text the choice for new chats wraps under its name and is never cut short", arguments: TutoringStyle.allCases)
    func newChats(style: TutoringStyle) async throws {
        func ink(_ view: some View, _ name: String) async throws -> Int {
            try await drawn(view.frame(width: 303).frame(maxWidth: .infinity, maxHeight: .infinity).background(BrandColor.background),
                            named: "new-chats-\(name)-\(style)", size: Self.small, textSize: .accessibility5).count(0x6D3BE8)
        }
        let title = try await ink(Text(TutoringPreferenceStore.title(for: style)).foregroundStyle(BrandColor.accentText), "title")
        let row = try await ink(NewChatsRow(style: .constant(style)), "row")
        #expect(title > 1000 && row > title * 9 / 10)
    }

    @Test("At night Settings has none of white's edges")
    func settingsAtNight() async throws {
        let page = try await drawn(SettingsView(model: settings(), dismissAction: {}), named: "settings", look: .night)
        #expect(page.count(Self.border) < Self.speck && page.count(0xFFFFFF) < page.width * page.height / 10)
    }

    // MARK: History

    @Test("A row names its host in their own colour, whoever's chat is behind the sheet")
    func historyRows() throws {
        let modes: [(ChatMode, UInt32)] = [(.socratic, 0x6D3BE8), (.debate, 0xCF1F43), (.discussion, 0x4F63CC)]
        for (mode, accent) in modes {
            let row = ChatHistorySamples.row(mode.rawValue, label: "A mode")
            let white = try Picture(row.brandTheme(.mars), look: .white, width: 353)
            #expect(white.count(accent) > 10, "\(mode)")
            for (_, other) in modes where other != accent { #expect(white.count(other) < 6, "\(mode)") }
            // His face is there: something is drawn where it stands.
            #expect((0..<26).contains { !white.isNear(0xFFFFFF, $0, 27) }, "\(mode)")
            let night = try Picture(row, look: .night, width: 353)
            #expect(night.count(accent) == 0 && night.luminance(1, 1) < 200)
        }
        // A mode this build doesn't know: no face, and its words start the row.
        let unknown = try Picture(ChatHistorySamples.row("oracle", label: "Oracle"), look: .white, width: 353)
        let merc = try Picture(ChatHistorySamples.row("socratic", label: "Oracle"), look: .white, width: 353)
        #expect(unknown != merc && unknown.count(0x000000) > 0)
    }

    @Test("The list and its empty page", arguments: [small, standard, tablet])
    func historyPage(size: CGSize) async throws {
        let list = try await drawn(ChatHistorySamples.page(), named: "history", size: size)
        #expect(list.isNear(0xFFFFFF, 4, list.height / 2) && list.count(Self.border) > 500, "a line under each row")
        _ = try await drawn(ChatHistorySamples.page(isEmpty: true), named: "history-empty", size: size)
        if size == Self.small {
            _ = try await drawn(ChatHistorySamples.page(), named: "history", size: size, textSize: .accessibility5)
            _ = try await drawn(ChatHistorySamples.page(), named: "history", size: size, increasedContrast: true)
        }
        let night = try await drawn(ChatHistorySamples.page(), named: "history", size: size, look: .night)
        #expect(night.count(Self.border) < Self.speck)
    }

    // MARK: The quiz

    private struct OneQuiz: ToolsProviding {
        let quiz: Quiz
        func generateQuiz(sessionId: String) async throws -> Quiz { quiz }
        func generateReportCard(sessionId: String) async throws -> ReportCard { throw CancellationError() }
    }

    private static let quiz = Quiz(title: "Check what you learned", questions: [
        QuizQuestion(q: "What is a token?",
                     options: ["A) A password", "B) A piece of a word, or a whole short one, that the model reads",
                               "C) A picture", "D) A page"],
                     answer: "B", explanation: "Models read text in pieces called tokens, so a long word can be several."),
        QuizQuestion(q: "Why can a fluent answer still be wrong?",
                     options: ["A) It is slow", "B) It was typed", "C) It is likely words, not checked facts", "D) It is long"],
                     answer: "C", explanation: "The model picks likely words. Nothing in that checks a fact."),
    ])

    private func model(answers: [String]) async -> QuizViewModel {
        let model = QuizViewModel(tools: OneQuiz(quiz: Self.quiz), sessionIdProvider: { "test" })
        await model.load()
        for (question, letter) in zip(Self.quiz.questions, answers) { model.select(letter, for: question.id) }
        return model
    }

    @Test("An answer is white in a control's edge, violet once picked, then green or red with a mark")
    func quizStates() async throws {
        // Tall enough for both questions and the score.
        let size = CGSize(width: 393, height: 1500)
        func page(_ model: QuizViewModel) async throws -> Picture {
            try await drawn(QuizView(model: model, dismissAction: {}), named: "quiz-states-\(model.selections.count)-\(model.isSubmitted)", size: size)
        }
        let open = try await page(await model(answers: []))
        #expect(open.count(Self.controlEdge) > 2000)
        for fill: UInt32 in [0xF1ECFE, 0xDDF5E6, 0xFDECEC] { #expect(open.count(fill) < Self.speck) }

        // One right, one wrong.
        let answered = await model(answers: ["B", "A"])
        let picked = try await page(answered)
        #expect(picked.count(0xF1ECFE) > 4000 && picked.count(0x6D3BE8) > 1000)
        for fill: UInt32 in [0xDDF5E6, 0xFDECEC] { #expect(picked.count(fill) < Self.speck) }

        answered.submit()
        let graded = try await page(answered)
        #expect(graded.count(0xDDF5E6) > 4000 && graded.count(0x127A43) > 200, "the right answers, and their marks")
        #expect(graded.count(0xFDECEC) > 4000 && graded.count(0xB91C1C) > 40, "the wrong pick, and its mark")
        #expect(graded.count(0xF1ECFE) > 4000, "the score")
    }

    @Test("The quiz on each size of phone and iPad", arguments: [small, standard, tablet])
    func quizPages(size: CGSize) async throws {
        let graded = await model(answers: ["B", "A"])
        graded.submit()
        for end in [false, true] {
            let page = try await drawn(QuizView(model: graded, dismissAction: {}), named: "quiz-graded", size: size, scrolledTo: end)
            #expect(page.isNear(0xFFFFFF, 4, page.height / 2) && page.count(0xDDF5E6) > 4000)
        }
    }

    @Test("The quiz at the largest text, under Increase Contrast, and at night")
    func quizSettings() async throws {
        let graded = await model(answers: ["B", "A"])
        graded.submit()
        for end in [false, true] {
            _ = try await drawn(QuizView(model: graded, dismissAction: {}), named: "quiz-graded", size: Self.small,
                                textSize: .accessibility5, scrolledTo: end)
            _ = try await drawn(QuizView(model: graded, dismissAction: {}), named: "quiz-graded", size: Self.small,
                                increasedContrast: true, scrolledTo: end)
            let night = try await drawn(QuizView(model: graded, dismissAction: {}), named: "quiz-graded", look: .night, scrolledTo: end)
            #expect(night.count(0xDDF5E6) < Self.speck && night.count(0xFDECEC) < Self.speck && night.count(0xFFFFFF) < 4000)
        }
    }
}
