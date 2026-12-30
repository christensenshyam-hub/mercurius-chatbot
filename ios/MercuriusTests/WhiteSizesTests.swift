import SwiftUI
import Testing
import UIKit
@testable import AppFeature
@testable import Arcade
@testable import ChatFeature
@testable import CurriculumFeature
@testable import DesignSystem
@testable import EngagementFeature
@testable import LessonPlayer
@testable import SettingsFeature
@testable import StudyFeature

/// The white pages laid out on every size of iPhone and iPad, at the usual
/// text and at the largest. It asks the page what VoiceOver finds on it and
/// where: nothing hangs over the side, what can be tapped is 44 points, and a
/// long page scrolls until its last control is whole.
@Suite("The white pages on every size", .serialized)
@MainActor
struct WhiteSizesTests {
    enum Size: String, CaseIterable, Sendable {
        case small, standard, large, tablet, wideTablet

        var points: CGSize {
            switch self {
            case .small: CGSize(width: 375, height: 667)
            case .standard: CGSize(width: 393, height: 852)
            case .large: CGSize(width: 440, height: 956)
            case .tablet: CGSize(width: 834, height: 1194)
            case .wideTablet: CGSize(width: 1194, height: 834)
            }
        }

        var isTablet: Bool { self == .tablet || self == .wideTablet }
    }

    // MARK: A page in a window of its own

    private struct Stop {
        let name: String
        let frame: CGRect
        let isControl: Bool
        /// Drawn by the system, which says less than it takes: a bar's
        /// buttons, a stepper, a segmented control, a date, a switch.
        let isSystems: Bool
    }

    /// One page, whose size and text change while it is up.
    @MainActor
    private final class Stage {
        let window: UIWindow
        private let host: UIHostingController<AnyView>
        private let page: AnyView

        private let look: BrandLook

        init(_ page: some View, look: BrandLook = .white) throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            self.page = AnyView(page)
            self.look = look
            window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = look == .white ? .light : .dark
            host = UIHostingController(rootView: self.page)
            window.rootViewController = host
        }

        func show(_ size: Size, text: DynamicTypeSize, increasedContrast: Bool = false) async throws {
            window.frame = CGRect(origin: .zero, size: size.points)
            window.traitOverrides.horizontalSizeClass = size.isTablet ? .regular : .compact
            window.traitOverrides.userInterfaceIdiom = size.isTablet ? .pad : .phone
            window.traitOverrides.accessibilityContrast = increasedContrast ? .high : .normal
            host.rootView = AnyView(page.dynamicTypeSize(text).brandLook(look))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(0.4))
            window.layoutIfNeeded()
            // As it opens: the last size may have been left at its end.
            for scroll in Self.scrolls(in: window) {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top), animated: false)
            }
            try await Task.sleep(for: .seconds(0.1))
        }

        func scrollToEnd() async throws {
            guard let scroll = Self.scrolls(in: window).max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
            // Twice: a lazy page learns its height as its rows come up.
            for _ in 0..<2 {
                let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top, end)), animated: false)
                try await Task.sleep(for: .seconds(0.2))
            }
        }

        private static func scrolls(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrolls(in: $0) }
        }

        /// What VoiceOver can stop at, and where it is in the window.
        func stops() -> [Stop] { Self.stops(under: window, isSystems: false, in: window) }

        private static func stops(under root: NSObject, isSystems: Bool, in window: UIWindow, depth: Int = 0) -> [Stop] {
            guard depth < 80, !root.accessibilityElementsHidden, (root as? UIView)?.isHidden != true else { return [] }
            let isSystems = isSystems || root is UINavigationBar || root is UITabBar || root is UIToolbar
                || root is UIStepper || root is UISegmentedControl || root is UIDatePicker
            if root.isAccessibilityElement {
                let traits = root.accessibilityTraits
                return [Stop(name: root.accessibilityLabel ?? "", frame: window.convert(root.accessibilityFrame, from: nil),
                             isControl: traits.contains(.button) || traits.contains(.link) || traits.contains(.adjustable),
                             isSystems: isSystems || traits.contains(.toggleButton))]
            }
            let children = root.accessibilityElements?.compactMap { $0 as? NSObject } ?? (root as? UIView)?.subviews ?? []
            return children.flatMap { stops(under: $0, isSystems: isSystems, in: window, depth: depth + 1) }
        }

        /// `-PageShots <folder>` keeps what is drawn.
        func keep(_ name: String) {
            guard let folder = UserDefaults.standard.string(forKey: "PageShots") else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = window.bounds.width > 700 ? 1.2 : 1.5
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.jpegData(compressionQuality: 0.85)?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).jpg"))
        }
    }

    // MARK: What a page has to be

    private static let figures: Set<String> = ["Merc", "Mars", "Luna", "Mina", "Sol"]

    /// A figure's frame is its canvas, clear edges and all, so it may run past
    /// the side though the figure is whole. A form's menu row says 40 and
    /// takes the whole row.
    private func check(_ stops: [Stop], on size: Size, _ what: String) {
        let page = CGRect(origin: .zero, size: size.points)
        for stop in stops where !stop.isSystems && !Self.figures.contains(stop.name) && !stop.name.isEmpty && stop.frame.intersects(page) {
            #expect(stop.frame.minX >= -1 && stop.frame.maxX <= page.width + 1, "over the side: \(what): \(stop.name) \(stop.frame)")
            guard stop.isControl, !stop.name.hasPrefix("Subject, ") else { continue }
            #expect(stop.frame.height >= 43.5 && stop.frame.width >= 43.5, "small: \(what): \(stop.name) \(stop.frame)")
        }
    }

    private func walk(_ view: some View, named name: String) async throws {
        let stage = try Stage(view)
        defer { stage.window.isHidden = true }
        try await stage.show(.standard, text: .large)
        try await Task.sleep(for: .seconds(0.8))
        // Every size when somebody is looking; else the two hardest, or the
        // suite takes six minutes.
        for size in UserDefaults.standard.string(forKey: "PageShots") == nil ? [Size.small, .tablet] : Size.allCases {
            for text in [DynamicTypeSize.large, .accessibility5] {
                let what = "\(name)__\(Int(size.points.width))_\(text == .large ? "large" : "ax5")"
                try await stage.show(size, text: text)
                stage.keep(what)
                let top = stage.stops()
                #expect(!top.isEmpty, "nothing to stop at: \(what)")
                check(top, on: size, what)
                try await stage.scrollToEnd()
                stage.keep(what + "_z")
                let end = stage.stops()
                check(end, on: size, what + " at its end")
                // Its last control is whole over the bottom edge.
                if let last = end.last(where: { $0.isControl && !$0.isSystems }) {
                    #expect(last.frame.maxY <= size.points.height + 1, "under the edge: \(what): \(last.name) \(last.frame)")
                }
            }
            if UserDefaults.standard.string(forKey: "PageShots") != nil {
                try await stage.show(size, text: .large, increasedContrast: true)
                stage.keep("\(name)__\(Int(size.points.width))_hc")
            }
        }
    }

    // MARK: The help lines in a lesson

    /// On an iPad they come up on a sheet of this size.
    @Test("In a lesson the first help line is there at once and the way back can be reached, at every size", arguments: [BrandLook.white, .night])
    func crisisInLesson(look: BrandLook) async throws {
        var isClosed = false
        let stage = try Stage(PlayerCrisisPage { isClosed = true }, look: look)
        defer { stage.window.isHidden = true }
        for size in [Size.small, .standard, .tablet] {
            for text in [DynamicTypeSize.large, .accessibility2, .accessibility5] {
                let what = "crisis-\(look)-\(size)-\(text)"
                try await stage.show(size, text: text)
                stage.keep(what)
                let top = stage.stops()
                let call = try #require(top.first { $0.name.contains("9 8 8") }, "\(what)")
                #expect(call.frame.minY >= 0 && call.frame.maxY <= size.points.height, "\(what): \(call.frame)")
                #expect(call.frame.minX >= 23 && call.frame.maxX <= size.points.width - 23, "\(what): \(call.frame)")
                let names: [String] = top.filter { $0.isControl }.map { String($0.name.prefix(6)) }
                let expected: [String] = ["Call 9", "Text 9", "Text H", "Call 9", "Back t"]
                #expect(names == expected, "\(what)")
                try await stage.scrollToEnd()
                let back = try #require(stage.stops().last { $0.isControl }, "\(what)")
                #expect(back.name == "Back to the lesson" && back.frame.maxY <= size.points.height, "\(what): \(back.frame)")
            }
        }
        #expect(!isClosed)
    }

    // MARK: What VoiceOver stops at

    @Test("The message box is one stop, in Ask and in a lesson", arguments: [false, true])
    func composer(isLesson: Bool) async throws {
        let bar = ChatInputBar(text: .constant(""), isSending: false, attachment: nil, isPreparingAttachment: false, attachmentError: nil,
                               characterLimit: 4000, onSend: {}, onCancel: {}, onAttachImage: { _ in }, onRemoveAttachment: {},
                               useBrandSend: isLesson, backgroundFade: isLesson)
        let stage = try Stage(VStack { Spacer(); bar })
        defer { stage.window.isHidden = true }
        try await stage.show(.standard, text: .large)
        #expect(stage.stops().filter { $0.name == "Message" }.count == 1, "\(stage.stops().map(\.name))")
    }

    // MARK: One column on an iPad

    @Test("On an iPad what is read and tapped stands in the 720 points in the middle")
    func column() async throws {
        let pages: [(String, AnyView)] = [
            ("the agreement", AnyView(DisclosureStep(onAgree: {}, onNotNow: {}))),
            ("the limits", AnyView(LimitsStep(onAcknowledge: {}))),
            ("the empty chat", AnyView(EmptyChatView(suggestions: ["How does an LLM actually work?"], onSuggestion: { _ in }))),
        ]
        for (name, page) in pages {
            let stage = try Stage(page)
            defer { stage.window.isHidden = true }
            for size in [Size.tablet, .wideTablet] {
                try await stage.show(size, text: .large)
                let side = (size.points.width - 720) / 2
                for stop in stage.stops() where !Self.figures.contains(stop.name) {
                    #expect(stop.frame.minX >= side - 1 && stop.frame.maxX <= size.points.width - side + 1, "\(name): \(stop.name) \(stop.frame)")
                }
            }
        }
    }

    @Test("On an iPad Study and Progress say their name, over the column", arguments: [("Study", StudyPageSamples.Page.study), ("Progress", .progress), ("Progress", .progressOld)])
    func heading(name: String, page: StudyPageSamples.Page) async throws {
        let stage = try Stage(await StudyPageSamples.view(page))
        defer { stage.window.isHidden = true }
        for size in [Size.tablet, .wideTablet] {
            try await stage.show(size, text: .large)
            let side = (size.points.width - 720) / 2
            let headings = stage.stops().filter { $0.name == name && !$0.isSystems }
            #expect(headings.count == 1 && headings.allSatisfy { $0.frame.minX >= side && $0.frame.minY < 200 }, "\(headings)")
            stage.keep("heading-\(page)-\(Int(size.points.width))")
        }
        // The large title is the bar's on an iPhone.
        try await stage.show(.standard, text: .large)
        #expect(stage.stops().filter { $0.name == name && !$0.isSystems }.isEmpty)
    }

    // MARK: A mascot under a full page

    @Test("A mascot under a page that fills the screen isn't drawn again", arguments: [false, true])
    func covered(isCovered: Bool) async throws {
        let drawn = Count()
        let stage = try Stage(MercFrames(runs: true) { drawn.next() }.underFullScreen(isCovered))
        defer { stage.window.isHidden = true }
        try await stage.show(.standard, text: .large)
        let before = drawn.count
        try await Task.sleep(for: .seconds(0.5))
        #expect(isCovered ? drawn.count == before : drawn.count > before + 10, "\(before) \(drawn.count)")
    }

    // MARK: The pages

    @Test("The agreement and the limits: every control is 44 points")
    func gate() async throws {
        try await walk(DisclosureStep(onAgree: {}, onNotNow: {}), named: "s-gate-agreement")
        try await walk(LimitsStep(onAcknowledge: {}), named: "s-gate-limits")
    }

    @Test("Study, practice and progress", arguments: StudyPageSamples.Page.allCases)
    func study(_ page: StudyPageSamples.Page) async throws {
        try await walk(page == .hub ? AnyView(EngagementSamples.hub) : await StudyPageSamples.view(page), named: "s-\(page)")
    }

    @Test("History, with chats and without", arguments: [false, true])
    func history(isEmpty: Bool) async throws {
        try await walk(ChatHistorySamples.page(isEmpty: isEmpty), named: isEmpty ? "s-history-empty" : "s-history")
    }

    @Test("The ways a chat can go, and what each is for")
    func modes() async throws {
        let rows = ModeSheetRow.rows(coach: true, selection: .answerFirst, newChatStartsModes: true)
        try await walk(ModeSheet(rows: rows, isOff: false, choose: { _ in }, explain: { _ in }), named: "s-modes")
        for description in [ModeDescription.guideMeFirst, .description(for: .debate), .description(for: .discussion)] {
            try await walk(ModeDescriptionSheet(description: description, onContinue: {}), named: "s-mode-\(description.title)")
        }
    }

    @Test("Home, with a notice")
    func home() async throws {
        let progress = CurriculumProgressStore(preferences: Blank())
        let state = HomeState.build(streak: 3, progress: progress, track: .deepDive)
        for (name, notice) in [("plain", HomeNotice?.none), ("offer", .weeklyReminders), ("streak", .streakReminder), ("ended", .streakEnded(days: 5))] {
            try await walk(HomeView(state: state, onStartNext: {}, onStartChat: {}, notice: notice, onDone: nil, dailyDebateCard: nil),
                           named: "s-home-\(name)")
        }
    }
}

@MainActor
private final class Count {
    private(set) var count = 0

    func next() -> some View {
        count += 1
        return Color.red.frame(width: 80, height: 80)
    }
}

/// Remembers nothing.
private final class Blank: PreferenceStore, @unchecked Sendable {
    func string(for key: String) -> String? { nil }
    func set(_ value: String?, for key: String) {}
}
