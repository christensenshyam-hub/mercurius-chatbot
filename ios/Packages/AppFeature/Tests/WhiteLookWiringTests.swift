import Foundation
import Testing

/// What the white look can't show on the Mac test host: which iPhone screens
/// stay dark in it, which keep their old buttons, and that no tint was left
/// see-through. A source scan, like `NightCrisisViewTests`; the colours
/// themselves are `WhiteContrastTests`'.
@Suite("The white look reaches the screens it should")
struct WhiteLookWiringTests {
    private static let packages = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // AppFeature
        .deletingLastPathComponent()   // Packages

    private static func source(_ path: String) throws -> String {
        try code(String(contentsOf: packages.appendingPathComponent(path), encoding: .utf8))
    }

    /// Code only, without its indentation.
    private static func code(_ text: String) -> String {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") }
            .joined(separator: "\n")
    }

    private static func count(_ word: String, in text: String) -> Int {
        text.components(separatedBy: word).count - 1
    }

    @Test("Daily Debate is dark at night and white on white, and asks again on each of its sheets")
    func debateFollowsTheLook() throws {
        let white = try Self.source("DailyDebateFeature/Sources/FaceOffWhite.swift")
        #expect(white.contains("if look == .white {\ncontent\n} else {\ncontent.brandLook(.night).preferredColorScheme(.dark)"))
        #expect(!white.contains("BrandFont.rounded"))
        for (file, text) in try Self.files("DailyDebateFeature") {
            #expect(Self.count("preferredColorScheme(", in: text) == (file == "FaceOffWhite.swift" ? 1 : 0), "\(file)")
        }
        let view = try Self.source("DailyDebateFeature/Sources/DailyDebateView.swift")
        #expect(Self.count(".sheet(", in: view) == 2)
        #expect(Self.count(".faceOffLook()", in: view) == 1 + Self.count(".sheet(", in: view))
    }

    @Test("The Arcade is dark at night and white on white")
    func arcadeFollowsTheLook() throws {
        let screen = try Self.source("Arcade/Sources/ArcadeScreen.swift")
        #expect(screen.contains(".brandLook(.night)\n.preferredColorScheme(.dark)"))
        #expect(!screen.contains(".sheet("))
        // Plain in a white app: `headline` is the night one.
        #expect(!screen.contains("BrandFont.rounded"))
        #expect(screen.contains("if look == .white {\nWhiteArcade(") && screen.contains("} else {\nNightArcade("))
        let white = try Self.source("Arcade/Sources/WhiteArcade.swift")
        #expect(white.contains(".brandLook(.white)\n.preferredColorScheme(.light)"))
        #expect(!white.contains(".night") && !white.contains(".sheet("))
    }

    @Test("The age question and the agreement keep their buttons")
    func gateKeepsItsButtons() throws {
        #expect(try Self.source("AppFeature/Sources/OnboardingFlow.swift").contains(".brandButtonShape(.classic)"))
        let debate = try Self.source("DailyDebateFeature/Sources/DailyDebateView.swift")
        let stop = try #require(debate.components(separatedBy: "private func underThirteen(").last?.components(separatedBy: "private ").first)
        #expect(stop.contains(".brandButtonShape(.classic)"))
    }

    @Test("The boxes a student types in have a control's edge")
    func fieldEdges() throws {
        let screens = try Self.files("StudyFeature")
        for (file, label) in [("BuildTestView.swift", "topicLabel"), ("SavedTopicsView.swift", "StudyCopy.topicFieldLabel"),
                              ("SavedTopicsView.swift", "StudyCopy.skillFieldLabel")] {
            let text = try #require(screens.first { $0.name.hasSuffix(file) }).text
            #expect(text.contains(".accessibilityLabel(\(label))\n.whiteFormRow(.only, isField: true)"), "\(label)")
        }
    }

    @Test("Every host in RootView follows the switch, not the old stored choice")
    func rootFollowsTheSwitch() throws {
        #expect(!(try Self.source("AppFeature/Sources/RootView.swift")).contains("themeStore.theme"))
    }

    // MARK: Every screen, by its source

    /// What the iPhone compiles of a file: no comments, and no
    /// `#if os(macOS)` parts.
    static func phoneCode(_ text: String) -> String {
        // One for each open `#if`: whether the iPhone has this part, and
        // whether it has had one of its parts for certain.
        var open: [(isOn: Bool, isSettled: Bool)] = []
        var kept: [String] = []
        for line in code(text).split(separator: "\n").map(String.init) {
            let isMac = line.contains(" os(macOS)"), isPhone = line.contains(" os(iOS)") || line.contains(" !os(macOS)")
            if line.hasPrefix("#if") {
                open.append((!isMac, isPhone))
            } else if line.hasPrefix("#elseif"), let last = open.popLast() {
                open.append((!last.isSettled && !isMac, last.isSettled || isPhone))
            } else if line.hasPrefix("#else"), let last = open.popLast() {
                open.append((!last.isSettled, true))
            } else if line.hasPrefix("#endif") {
                open.removeLast()
            } else if open.allSatisfy(\.isOn) {
                kept.append(line)
            }
        }
        return kept.joined(separator: "\n")
    }

    @Test("The scan reads the iPhone's side of a condition")
    func phoneSide() {
        let text = "a\n#if os(macOS)\nb\n#else\nc\n#endif\n#if os(iOS)\nd\n#if DEBUG\ne\n#endif\n#else\nf\n#endif\n// g\nh"
        #expect(Self.phoneCode(text) == "a\nc\nd\ne\nh")
    }

    /// Every iPhone source file of a package, by its path in there.
    private static func files(_ package: String) throws -> [(name: String, text: String)] {
        let folder = packages.appendingPathComponent("\(package)/Sources")
        return try #require(FileManager.default.enumerator(atPath: folder.path)).compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") && !$0.contains("Mac/") }
            .map { ($0, phoneCode(try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8))) }
    }

    private static let screens = ["AppFeature", "ChatFeature", "CurriculumFeature", "DailyDebateFeature", "StudyFeature",
                                  "EngagementFeature", "SettingsFeature", "Arcade", "LessonPlayer", "LessonInteractives"]

    @Test("Every alert and confirmation dialog is attached with brandPrompts, which keeps its buttons readable",
          arguments: screens)
    func prompts(package: String) throws {
        for (file, text) in try Self.files(package) {
            for prompt in ["alert(", "confirmationDialog("] {
                let all = Self.count(".\(prompt)", in: text) + Self.count("\n\(prompt)", in: text)
                #expect(all == Self.count(".brandPrompts {\n$0.\(prompt)", in: text), "\(file): \(prompt)")
            }
        }
    }

    @Test("Every switch has an edge while it is off", arguments: screens)
    func switches(package: String) throws {
        for (file, text) in try Self.files(package) {
            let all = text.matches(of: #/\bToggle\(/#).count
            #expect(all == Self.count(".brandSwitch()", in: text), "\(file)")
        }
    }

    @Test("The switches and the prompts found are the ones the app has")
    func scanFindsThem() throws {
        let all = try Self.screens.flatMap { try Self.files($0) }.map(\.text).joined(separator: "\n")
        #expect(Self.count(".brandSwitch()", in: all) == 8)
        #expect(Self.count(".brandPrompts {", in: all) == 17)
    }

    @Test("A reported question's buttons keep the old shape")
    func reportKeepsItsButtons() throws {
        let practice = try Self.source("ChatFeature/Sources/Practice/PracticeView.swift")
        let card = try #require(practice.components(separatedBy: "private var reportedCard: some View {").last?
            .components(separatedBy: "private ").first)
        #expect(card.contains(".brandButtonShape(.classic)"))
        #expect(try Self.source("StudyFeature/Sources/Views/StudySessionView.swift")
            .contains(".brandButtonShape(state.reported ? .classic : .standard)"))
    }

    @Test("Wherever Merc has a floor shadow behind him, his drawing is told to leave out its own")
    func oneShadow() throws {
        let glows = try (Self.screens + ["DesignSystem"]).flatMap { try Self.files($0) }
            .filter { $0.text.contains("MercGlow(height:") }
        #expect(Set(glows.map(\.name)) == ["EmptyChatView.swift", "MercMascot.swift", "MercMotion/MercHero.swift"])
        for (file, text) in glows {
            #expect(text.contains("hasFloor: lake == nil") || text.contains(".environment(\\.mercHasFloor, "), "\(file)")
        }
    }

    /// Faded on purpose, line by line, with the reason.
    private static let faded: [String: [String: String]] = [
        "LessonNode.swift": [
            ".stroke(BrandColor.accent.opacity(0.35), lineWidth: 4)": "the ring that pulses out from the next lesson: decoration",
        ],
        "BrandLogo.swift": [
            ".fill(BrandColor.accent.opacity(0.55))": "the hairlines beside the logo's small words: decoration",
        ],
        "Tools/QuizView.swift": [
            ": [BrandColor.accent.opacity(0.12), BrandColor.accentLight.opacity(0.08)],": "the night side of a choice by look",
        ],
        "BrandButton.swift": [
            "(pressed ? BrandColor.accent.opacity(0.15) : Color.clear)": "night only: WhiteButtonFace draws white's",
        ],
        "MercMascot.swift": [
            "BrandColor.accent.opacity(0.14),": "MercGlow's light: night only",
        ],
        "MacInteraction.swift": [
            ".fill(BrandColor.accent.opacity(0.07))": "under the Mac's pointer",
            ".strokeBorder(BrandColor.accent.opacity(0.45), lineWidth: 1)": "under the Mac's pointer",
        ],
    ]

    @Test("No accent, green or red is made see-through: on white a tint is a solid fill or an edge",
          arguments: ["AppFeature", "ChatFeature", "CurriculumFeature", "DesignSystem", "DailyDebateFeature", "StudyFeature",
                      "EngagementFeature", "SettingsFeature", "Arcade"])
    func noFadedTints(package: String) throws {
        let files = try Self.files(package)
        #expect(!files.isEmpty)
        let faded = ["accent", "accentText", "success", "successText", "error", "errorText"].map { "BrandColor.\($0).opacity(" }
        for (file, text) in files {
            let allowed = Self.faded[file] ?? [:]
            for line in text.split(separator: "\n").map(String.init) where allowed[line] == nil {
                for word in faded { #expect(!line.contains(word), "\(file): \(line)") }
            }
        }
    }
}
