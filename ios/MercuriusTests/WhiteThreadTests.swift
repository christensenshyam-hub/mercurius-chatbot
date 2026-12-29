import DesignSystem
import SwiftUI
import Testing
import UIKit
@testable import ChatFeature

/// The thread as the iPhone draws it: the student's words, the host's line,
/// a reply's Markdown and the small buttons. Every message here is invented.
@Suite("The thread in each look")
@MainActor
struct WhiteThreadTests {
    private typealias Picture = WhiteComponentTests.Picture

    private static let width = 393

    private func row(_ message: ChatMessage, _ look: BrandLook, theme: BrandTheme = .merc, isLesson: Bool = false,
                     textSize: DynamicTypeSize = .large, scale: CGFloat = 1) throws -> Picture {
        try Picture(MessageBubbleView(message: message, lessonStyle: isLesson, showAvatar: !isLesson).brandTheme(theme),
                    look: look, width: CGFloat(Self.width), textSize: textSize, scale: scale)
    }

    private func reply(_ text: String, _ look: BrandLook = .white, by speaker: CastMember = .merc,
                       theme: BrandTheme = .merc, scale: CGFloat = 1) throws -> Picture {
        var message = ChatMessage(role: .assistant, content: text)
        message.helper = speaker == .merc ? nil : speaker
        return try row(message, look, theme: theme, scale: scale)
    }

    // MARK: The student's words

    @Test("On white the student's bubble is flat, in the host's soft fill, with black words and four round corners")
    func whiteBubble() throws {
        for (theme, fill) in [(BrandTheme.merc, UInt32(0xF1ECFE)), (.mars, 0xFDECEE), (.luna, 0xEDF1FF)] {
            for isLesson in [false, true] {
                let message = ChatMessage(role: .user, content: "Why does ice float on water?")
                let drawn = try row(message, .white, theme: theme, isLesson: isLesson)
                // In the free chat 8 more over it.
                let top = isLesson ? 0 : 8, right = Self.width - 16
                #expect((44...45).contains(drawn.height - top), "\(drawn.height)")
                #expect(drawn.count(fill) > 4000 && drawn.count(0x000000) > 20, "\(theme)")
                #expect(top == 0 || drawn.isNear(0xFFFFFF, right - 60, top - 1))
                let left = try #require((0..<Self.width).first { drawn.isNear(fill, $0, drawn.height - 22) })
                #expect(left >= 16 + 48)
                for (x, y) in [(left + 4, top + 4), (right - 5, top + 4), (left + 4, drawn.height - 5), (right - 5, drawn.height - 5)] {
                    #expect(drawn.isNear(0xFFFFFF, x, y), "a corner at \(x), \(y)")
                }
                // Flat: the same at both ends, clear of the words.
                #expect(drawn.isNear(fill, left + 8, drawn.height - 22) && drawn.isNear(fill, right - 8, drawn.height - 22))
            }
        }
    }

    @Test("At night the bubble is what it was: a gradient, white words, one small corner, nothing over it")
    func nightBubble() throws {
        let drawn = try row(ChatMessage(role: .user, content: "Why does ice float on water?"), .night)
        // A smooth edge of a letter can be any shade: a fill is thousands.
        #expect(drawn.count(0xF1ECFE) < 100 && drawn.count(0xFFFFFF) > 20, "\(drawn.count(0xF1ECFE)), \(drawn.count(0xFFFFFF))")
        let page = 0x0B0E2E as UInt32, right = Self.width - 16
        #expect(drawn.isNear(page, right - 5, 4) && !drawn.isNear(page, right - 5, drawn.height - 5))
        #expect(drawn.luminance(right - 40, 4) != drawn.luminance(right - 8, drawn.height - 14))
    }

    @Test("A photo keeps its frame, and one alone draws no empty bubble")
    func photoAlone() throws {
        let drawn = try row(ChatMessage(role: .user, content: ""), .white)
        #expect(drawn.count(0xF1ECFE) == 0)
    }

    // MARK: The host's line

    @Test("On white the taller ones have a wider place beside a reply; at night everybody's is Merc's")
    func places() {
        func start(_ speaker: CastMember, _ look: BrandLook) -> CGFloat {
            func width(_ view: some View) -> CGFloat {
                UIHostingController(rootView: view.fixedSize().brandLook(look)).sizeThatFits(in: CGSize(width: 400, height: 400)).width
            }
            let name = look == .white ? AnyView(CastLabel(speaker)) : AnyView(Text(speaker.name).font(BrandFont.caption.weight(.semibold)))
            return width(MercLine(speaker: speaker)) - width(name)
        }
        for member in [CastMember.merc, .mina, .mars, .luna] {
            #expect(abs(start(member, .night) - 36 - BrandSpacing.sm) < 1.1, "\(member) at night")
            #expect(abs(start(member, .white) - (member == .merc ? 36 : 52) - BrandSpacing.sm - BrandSpacing.xs) < 1.1, "\(member) on white")
        }
    }

    @Test("The name over a reply is in its speaker's colour on white, whoever hosts the page, and grey at night")
    func hostLine() throws {
        for (speaker, ink) in [(CastMember.merc, UInt32(0x6D3BE8)), (.mars, 0xCF1F43), (.luna, 0x4F63CC)] {
            // The page can turn Merc's while an earlier reply stays Mars's.
            for theme in [BrandTheme.merc, .mars] {
                let line = MercLine(speaker: speaker).padding(.leading, 40).offset(x: -40 - MercStageSize.home.width)
                    .clipped().brandTheme(theme)
                let white = try Picture(line, look: .white, scale: 3), night = try Picture(line, look: .night, scale: 3)
                #expect(white.count(ink) > 20, "\(speaker) in \(theme)")
                #expect(night.count(ink) == 0, "\(speaker) in \(theme)")
            }
        }
    }

    // MARK: Markdown

    @Test("A reply has no bubble on white")
    func noBubble() throws {
        let drawn = try reply("Ice is less dense than water.")
        #expect(drawn.count(0x000000) > 20)
        #expect(drawn.isNear(0xFFFFFF, 17, drawn.height - 2) && drawn.isNear(0xFFFFFF, Self.width - 20, drawn.height - 2))
    }

    @Test("A link is in the host's accent and underlined")
    func link() throws {
        for (theme, ink) in [(BrandTheme.merc, UInt32(0x6D3BE8)), (.mars, 0xCF1F43)] {
            let drawn = try reply("[mmmmmmmmmmmm](https://www.nasa.gov)", by: theme.host, theme: theme, scale: 3)
            // The line under it: a run of the accent longer than any letter's.
            let longest = (drawn.height / 2..<drawn.height).map { y in
                (0..<drawn.width).reduce(into: (run: 0, best: 0)) { sum, x in
                    sum.run = drawn.isNear(ink, x, y) ? sum.run + 1 : 0
                    sum.best = max(sum.best, sum.run)
                }.best
            }.max() ?? 0
            #expect(longest > 300, "\(theme): \(longest)")
        }
    }

    @Test("Code has the quiet fill: in a line, and a block the whole width with round corners whose lines wrap")
    func code() throws {
        #expect(try reply("Type `print(x)` first.").count(0xF1F1F4) > 200)
        let long = String(repeating: "word ", count: 20)
        let block = try reply("```\n\(long)\n```"), short = try reply("```\nword\n```")
        for drawn in [block, short] {
            let y = drawn.height - 20
            #expect(drawn.isNear(0xF1F1F4, 17, y) && drawn.isNear(0xF1F1F4, Self.width - 18, y))
            #expect(drawn.isNear(0xFFFFFF, 17, drawn.height - 2), "a round corner")
        }
        #expect(block.height > short.height + 30, "\(block.height), \(short.height)")
    }

    /// A reply in a window: `ImageRenderer` leaves a table's inner lines out.
    private func inWindow(_ text: String, textSize: DynamicTypeSize = .large) async throws -> Picture {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView:
            MessageBubbleView(message: ChatMessage(role: .assistant, content: text))
                .frame(maxHeight: .infinity).background(BrandColor.background).dynamicTypeSize(textSize).brandLook(.white))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try Picture(try #require(image.cgImage))
    }

    @Test("A table has a line round it and between its cells, and a quiet header")
    func table() async throws {
        let drawn = try await inWindow("| Fruit | Colour |\n|---|---|\n| Lime | Green |\n| Plum | Purple |")
        let line = 0xE0E0E0 as UInt32, x = 20 * 3
        func starts(_ length: Int, _ isLine: (Int) -> Bool) -> [Int] { (1..<length).filter { isLine($0) && !isLine($0 - 1) } }
        // Down the first column: over the header, under it, between the rows
        // and under the last. Across the last row: left, middle and right.
        let across = starts(drawn.height) { drawn.isNear(line, x, $0) }
        try #require(across.count == 4, "\(across)")
        #expect(starts(drawn.width) { drawn.isNear(line, $0, across[3] - 9) }.count == 3)
        #expect(drawn.isNear(0xF1F1F4, x, across[0] + 9) && drawn.isNear(0xF1F1F4, x, across[1] - 3))
        #expect(drawn.isNear(0xFFFFFF, x, across[1] + 9) && drawn.isNear(0xFFFFFF, x, across[2] + 9))
    }

    @Test("A table too wide for the page keeps its words whole", arguments: [
        (DynamicTypeSize.large, "| Model | Parameters | Released | Company | Languages |\n|---|---|---|---|---|\n| A | B | C | D | E |"),
        (.accessibility5, "| Fruit | Colour | Flavour |\n|---|---|---|\n| A | B | C |"),
    ])
    func wideTable(_ size: DynamicTypeSize, _ text: String) async throws {
        /// The header's height in pixels.
        func header(_ text: String) async throws -> Int {
            let drawn = try await inWindow(text, textSize: size)
            return (0..<drawn.height).count { drawn.isNear(0xF1F1F4, 20 * 3, $0) }
        }
        let wide = try await header(text), one = try await header("| Me |\n|---|\n| A |")
        #expect(one > 60 && abs(wide - one) <= 3, "\(wide), \(one)")
    }

    @Test("A quote stands on the host's soft fill beside a bar in the accent, and a rule is a hairline")
    func quoteAndRule() throws {
        let quote = try reply("> Homework is practice.", by: .mars, theme: .mars)
        #expect(quote.count(0xFDECEE) > 1000 && quote.count(0xCF1F43) >= 3 * 20)
        let rule = try reply("Before\n\n---\n\nAfter")
        #expect(rule.count(0xE0E0E0) >= Self.width - 32)
    }

    @Test("Headings go down in size and none is smaller than the words")
    func headings() throws {
        let heights = try ["#", "##", "###", "####", "######"].map { try reply("\($0) Heading").height }
        #expect(heights[0] > heights[1] && heights[1] > heights[2])
        #expect(heights[2] == heights[3] && heights[3] == heights[4])
        #expect(try heights[4] >= reply("Heading").height)
    }

    @Test("At night a reply's Markdown takes nothing of white's")
    func nightMarkdown() throws {
        let drawn = try reply("""
        # One

        [nasa](https://www.nasa.gov) and `code`

        ```
        code
        ```

        > Quote

        | A | B |
        |---|---|
        | C | D |

        ---

        End
        """, .night)
        for hex in [0xF1F1F4, 0xE0E0E0, 0x6D3BE8, 0xF1ECFE] as [UInt32] {
            // A smooth edge of a letter can be any shade.
            #expect(drawn.count(hex) < 100, "\(String(hex, radix: 16)): \(drawn.count(hex))")
        }
    }

    // MARK: A reply that failed

    @Test("What went wrong lines up with the reply's words on white, and stays where it was at night")
    func failedLine() throws {
        var message = ChatMessage(role: .assistant, content: "")
        message.status = .failed(reason: "You're offline.")
        func left(_ look: BrandLook) throws -> Int {
            let drawn = try row(message, look)
            let page = drawn.luminance(0, 0)
            return try #require((0..<drawn.width).first { x in
                (0..<drawn.height).contains { abs(drawn.luminance(x, $0) - page) > 60 }
            })
        }
        let white = try left(.white), night = try left(.night)
        #expect((16...18).contains(white) && (24...26).contains(night), "\(white), \(night)")
    }

    // MARK: Small buttons

    @Test("A thread's button is white with a 3:1 edge and the accent's words; waiting, quiet and with no edge")
    func pill() throws {
        for (theme, ink) in [(BrandTheme.merc, UInt32(0x6D3BE8)), (.mars, 0xCF1F43)] {
            func drawn(_ isWaiting: Bool) throws -> Picture {
                try Picture(ThreadPillLabel("Explain more", systemImage: "text.alignleft", isWaiting: isWaiting)
                    .brandTheme(theme), look: .white, scale: 2)
            }
            let ready = try drawn(false), waiting = try drawn(true)
            // 36 of the 44 that can be tapped.
            #expect(ready.height == 88 && waiting.height == 88)
            #expect(ready.isNear(0x8F8F8F, 200, 8) && ready.isNear(0x8F8F8F, 200, 79) && ready.isNear(0xFFFFFF, 200, 7))
            #expect(ready.count(ink) > 40 && ready.isNear(0xFFFFFF, 200, 12))
            #expect(waiting.isNear(0xF1F1F4, 200, 8) && waiting.isNear(0xF1F1F4, 200, 79) && waiting.isNear(0xFFFFFF, 200, 7))
            #expect(waiting.count(0x555555) > 40 && waiting.count(ink) == 0)
        }
    }

    @Test("At the largest text its words wrap inside it")
    func largePill() throws {
        let drawn = try Picture(ThreadPillLabel("Explain more of this", systemImage: "text.alignleft"), look: .white,
                                width: 280, textSize: .accessibility5)
        #expect(drawn.height > 100)
        #expect((20..<drawn.height - 20).allSatisfy { y in (0..<280).contains { drawn.isNear(0x8F8F8F, $0, y) } })
    }

    // MARK: What he can't do

    @Test("The limits are a hairline card on white, and the old card at night")
    func limits() throws {
        let white = try Picture(MercLimitsCard(host: .mars) {}.brandTheme(.mars), look: .white, width: 360)
        #expect(white.isNear(0xE0E0E0, 180, 0) && white.isNear(0xFFFFFF, 180, 2) && white.isNear(0xFFFFFF, 5, 5))
        #expect(white.count(0xCF1F43) > 20)
        let night = try Picture(MercLimitsCard(host: .merc) {}, look: .night, width: 360)
        #expect(night.count(0xE0E0E0) == 0 && night.count(0x6D3BE8) == 0)
        #expect(abs(night.height - white.height) <= 1)
    }
}
