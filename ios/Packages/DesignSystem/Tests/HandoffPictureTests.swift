#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import DesignSystem

/// What is really drawn, and what the view round it does: the frames alone
/// can't say in which colour a letter came out.
@Suite("Handoff, on the screen")
@MainActor
struct HandoffPictureTests {
    private struct Dots {
        let width: Int, height: Int, bytes: [UInt8]

        @MainActor init(_ view: some View, scale: CGFloat = 1) throws {
            let renderer = ImageRenderer(content: view)
            renderer.scale = scale
            let image = try #require(renderer.cgImage)
            (width, height) = (image.width, image.height)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            bytes = [UInt8](UnsafeRawBufferPointer(start: try #require(context.data), count: width * height * 4))
        }

        /// How many in `box` are within `off` of a colour.
        func count(_ hex: UInt32, in box: CGRect, off: Int = 24) -> Int {
            let want = [Int(hex >> 16 & 255), Int(hex >> 8 & 255), Int(hex & 255)]
            var n = 0
            for y in max(Int(box.minY), 0)..<min(Int(box.maxY), height) {
                for x in max(Int(box.minX), 0)..<min(Int(box.maxX), width) {
                    let at = (y * width + x) * 4
                    if bytes[at + 3] > 250, (0..<3).allSatisfy({ abs(Int(bytes[at + $0]) - want[$0]) <= off }) { n += 1 }
                }
            }
            return n
        }
    }

    private func words(_ script: HandoffScript, colouredUpTo edge: CGFloat) -> (HandoffStage, HandoffFrame) {
        let stage = HandoffScreen.kit.stage(script)
        var frame = HandoffFrame()
        frame.page = 1
        frame.title = stage.title.lettering.pieces.map { _ in .there }
        frame.line = stage.line.lettering.pieces.map { _ in .there }
        frame.flood = .init(host: script.to, area: .path(Path(CGRect(x: -80, y: -80, width: edge + 80, height: 1100))), middle: stage.floodMiddle, radius: stage.floodRadius)
        return (stage, frame)
    }

    @Test("A word is white where the colour is and black where it isn't, and cut in two by its edge", arguments: [HandoffScript.toMars(.full), .toLuna(.full), .toMina(.full)])
    func ink(_ script: HandoffScript) throws {
        let (stage, frame) = words(script, colouredUpTo: 195), dots = try Dots(HandoffPicture(stage: stage, frame: frame))
        for block in [stage.title, stage.line] {
            let coloured = block.frame.intersection(CGRect(x: 0, y: 0, width: 193, height: 844)), white = block.frame.intersection(CGRect(x: 197, y: 0, width: 193, height: 844))
            #expect(dots.count(WhitePalette.flood[script.to].text, in: coloured) > 60 && dots.count(0x000000, in: coloured) == 0, "on \(script.to)'s colour")
            #expect(dots.count(0x000000, in: white) > 60, "on the page beside it")
        }
    }

    @Test("Stars round Luna and Sol are the deeper gold there, as on a white page", arguments: [CastMember.luna, .sol])
    func gold(_ member: CastMember) throws {
        let stage = HandoffScreen.kit.stage(member == .luna ? .toLuna(.full) : .toSol(.full))
        var frame = HandoffFrame(), figure = HandoffFrame.Figure(member, x: 195, feet: 500, height: 300)
        frame.page = 1
        figure.pose = CastPose(time: 0.7)
        frame.arriver = figure
        func pen(isOnWhite: Bool) -> some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 1, green: 1, blue: 1)))
                var pen = CastPen(context)
                pen.move(figure.x, figure.feet)
                pen.cast(member, height: figure.height, pose: figure.pose, isOnWhite: isOnWhite)
            }
            .frame(width: stage.size.width, height: stage.size.height)
        }
        let drawn = try Dots(HandoffPicture(stage: stage, frame: frame)), deep = try Dots(pen(isOnWhite: true)), pale = try Dots(pen(isOnWhite: false))
        func apart(_ a: Dots, _ b: Dots) -> Int { zip(a.bytes, b.bytes).filter { abs(Int($0) - Int($1)) > 6 }.count }
        #expect(apart(deep, pale) > 40)
        #expect(apart(drawn, deep) < 20)
    }

    @Test("Skip is a black word in a white pill with its dark edge, at least 44 points tall")
    func skip() throws {
        let size = NSHostingView(rootView: HandoffSkip {}.fixedSize()).fittingSize
        #expect(size.height >= 44 && size.width >= 60)
        // On Sol's gold, the palest there is.
        let gold = WhitePalette.flood[.sol].middle
        let dots = try Dots(HandoffSkip {}.fixedSize().frame(width: 120, height: 60).background(Color(hex: UInt(gold))), scale: 2)
        let word = CGRect(x: 80, y: 42, width: 80, height: 36)
        #expect(dots.count(HandoffSkip.ink, in: word) > 40 && dots.count(HandoffSkip.fill, in: word) > 300)
        #expect(dots.count(HandoffSkip.edge, in: CGRect(x: 0, y: 0, width: 240, height: 120), off: 12) > 150)
    }

    // MARK: The view

    /// In a window that is nowhere on the screen.
    private func window(_ view: AnyView) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 390, height: 844), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    @Test("Leaving the app ends it; looking at another window doesn't", arguments: [HandoffKind.full, .short, .still])
    func background(_ kind: HandoffKind) async throws {
        let run = HandoffRun(.toMars(kind))
        func view(_ phase: ScenePhase) -> AnyView { AnyView(HandoffView(run).environment(\.scenePhase, phase)) }
        let (window, host) = window(view(.active))
        defer { window.close() }
        host.rootView = view(.inactive)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(run.isPlaying)
        host.rootView = view(.background)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<100 where run.isPlaying { try await Task.sleep(for: .milliseconds(5)) }
        #expect(run.end == .interrupted)
    }

    @Test("A short one lets every click through to the page; a full one lets none", arguments: [HandoffKind?.none, .short, .full])
    func touches(_ kind: HandoffKind?) async throws {
        var hits = 0
        let run = kind.map { HandoffRun(.toMars($0), waitsForPage: true) }
        let (window, host) = window(AnyView(
            Color.white.contentShape(Rectangle()).onTapGesture { hits += 1 }
                .overlay { if let run { HandoffView(run) } }
                .frame(width: 390, height: 844)))
        defer { window.close() }
        window.orderFrontRegardless()
        for _ in 0..<200 where run?.hasBegun == false { try await Task.sleep(for: .milliseconds(5)) }
        host.layoutSubtreeIfNeeded()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 195, y: 420), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(60))
        #expect(hits == (kind == .full ? 0 : 1) && run?.isPlaying != false)
        run?.finish(.interrupted)
    }

    @Test("It asks for frames only while it plays")
    func clock() {
        let run = HandoffRun(.toMars(.full)), show = HandoffShow(run: run, seats: .init())
        #expect(show.needsFrames)
        #expect(!HandoffShow(run: run, seats: .init(), fixed: HandoffMoment(1)).needsFrames)
        run.finish(.skipped)
        #expect(!show.needsFrames)
    }
}
#endif
