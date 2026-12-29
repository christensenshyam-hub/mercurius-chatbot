#if DEBUG
import SwiftUI

/// Every move, by group, with a replay button (`-MercGallery YES`). With
/// `-MercGalleryAutoplay YES` it plays them all once at normal speed, with
/// the name on screen, for a recording. DEBUG only.
public struct MercGalleryView: View {
    @State private var model = MercGalleryModel()
    /// First Light over the gallery: nothing about the first run is read or
    /// remembered.
    @State private var firstLight: FirstLightRun?
    /// The white section, over this one: `HandoffGallery` has its launch
    /// arguments.
    @State private var showsHandoffs = HandoffGallery.Request.launch != nil

    public init() {}

    public var body: some View {
        if showsHandoffs {
            HandoffGallery(HandoffGallery.Request.launch) { showsHandoffs = false }
        } else {
            moves
        }
    }

    private var moves: some View {
        VStack(spacing: 0) {
            header
            MercGalleryStage(model: model)
                .redacted(reason: model.isBare ? .placeholder : [])
                .mercStage(model.motion)
                .frame(maxHeight: model.isAutoplaying ? .infinity : 380)
                .clipped()
            if !model.isAutoplaying { controls }
        }
        .background(BrandColor.background.ignoresSafeArea())
        .foregroundStyle(BrandColor.text)
        .preferredColorScheme(BrandAppearance.colorScheme)
        .mercSkipsOnTouch(model.motion)
        .overlay {
            if let firstLight {
                FirstLightView(firstLight, tagline: "Get the answer. Check it. Prove you know it.", header: nil)
            }
        }
        .task {
            if MercDebug.galleryAutoplay { await model.playAll() }
            if let demo = MercDebug.galleryPlay.flatMap(MercDemo.init(rawValue:)) { model.play(demo) }
            if let clip = MercDebug.galleryPlay.flatMap(MercClip.init(rawValue:)) { model.play(clip) }
        }
    }

    private var header: some View {
        VStack(spacing: 2) {
            Text(model.isBare ? "?" : model.demo.title).font(.system(.title3, design: .rounded).weight(.bold))
                .accessibilityIdentifier("merc.gallery.title")
            Text(model.caption).font(.system(.caption, design: .monospaced)).foregroundStyle(BrandColor.textSecondary)
                .accessibilityIdentifier("merc.gallery.caption")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var controls: some View {
        List {
            Section {
                Toggle("Short version", isOn: $model.isShort).accessibilityIdentifier("merc.gallery.short")
                Toggle("Reduce Motion", isOn: $model.reduceMotion).accessibilityIdentifier("merc.gallery.reduce")
                Toggle("Low Power Mode", isOn: $model.lowPower).accessibilityIdentifier("merc.gallery.lowPower")
                Toggle("Hide labels and effects", isOn: $model.isBare).accessibilityIdentifier("merc.gallery.bare")
                Button("Auto-play all") { Task { await model.playAll() } }
                    .accessibilityIdentifier("merc.gallery.playAll")
            }
            Section("White") {
                Button("Handoffs") { showsHandoffs = true }.accessibilityIdentifier("merc.gallery.handoffs")
            }
            Section("The six reference clips") {
                Button("First Light") { firstLight = FirstLightRun { _ in firstLight = nil } }
                    .accessibilityIdentifier("merc.gallery.firstLight")
                ForEach(MercClip.allCases, id: \.self) { clip in
                    Button(clip.title) { model.play(clip) }.accessibilityIdentifier("merc.gallery.clip.\(clip.rawValue)")
                }
            }
            ForEach([1, 2, 3], id: \.self) { group in
                Section("Group \(group)") {
                    ForEach(MercDemo.allCases.filter { $0.group == group }) { demo in
                        Button { model.play(demo) } label: {
                            HStack {
                                Text(demo.title)
                                Spacer()
                                Image(systemName: "arrow.counterclockwise")
                            }
                        }
                        .accessibilityIdentifier("merc.gallery.play.\(demo.rawValue)")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .font(.system(.subheadline, design: .rounded))
        .frame(maxHeight: .infinity)
    }
}

/// The reference's clips after First Light, on the app's own stage and events
/// (`-MercGalleryPlay clipMina`). Nothing about the student is read or kept.
enum MercClip: String, CaseIterable {
    case clipReturn, clipMerc, clipMina, clipMars, clipSol

    var title: String {
        switch self {
        case .clipReturn: return "Hello again"
        case .clipMerc: return "Merc: a question and its answer"
        case .clipMina: return "Mina checks a source"
        case .clipMars: return "Mars puts his point and listens"
        case .clipSol: return "Sol shows a hint"
        }
    }

    var member: CastMember {
        switch self {
        case .clipReturn, .clipMerc: return .merc
        case .clipMina: return .mina
        case .clipMars: return .mars
        case .clipSol: return .sol
        }
    }
}

/// One replay button: a row of the spec's table, or half of one.
enum MercDemo: String, CaseIterable, Identifiable {
    case hover, dash, thinking, writing, delivery, crowded, belowFold, wingFlare, nod, headTilt, tangled
    case hands, checking, perch, laurel, wreath, sideBySide
    case flyIn, leanIn, loop

    var id: String { rawValue }

    /// The moves it plays, in order.
    var moves: [MercMove] {
        switch self {
        case .hover: return [.hover]
        case .dash: return [.dash]
        case .thinking: return [.thinking]
        case .writing: return [.writing]
        case .delivery, .crowded: return [.specialDelivery]
        case .belowFold: return [.peek]
        case .wingFlare: return [.wingFlare]
        case .nod: return [.nod]
        case .headTilt: return [.headTilt]
        case .tangled: return [.tangledScroll, .knotPull]
        case .hands: return [.handsBehindBack, .stepAside]
        case .checking: return [.checking, .seal]
        case .perch: return [.perch, .hopDown]
        case .laurel: return [.laurelFlight]
        case .wreath: return [.weekWreath]
        case .sideBySide: return [.sideBySide]
        case .flyIn: return [.flyIn]
        case .leanIn: return [.leanIn]
        case .loop: return [.loop]
        }
    }

    var group: Int { moves[0].group }

    var title: String {
        switch self {
        case .crowded: return "Special delivery, no clear way"
        case .belowFold: return "Special delivery, below the fold"
        case .checking: return "Checking, then The Seal"
        default: return moves[0].title
        }
    }
}

@MainActor
@Observable
final class MercGalleryModel {
    /// Read by the motion, set by the toggles.
    final class Switches {
        var reduceMotion = MercDebug.reduceMotion
        var lowPower = false
    }

    let motion: MercMotion
    private let switches: Switches
    private let session = MercSession()
    private let laurels = MercLaurelMemory()

    private(set) var demo: MercDemo = .hover
    private(set) var caption = "tap a move to replay it"
    private(set) var isAutoplaying = MercDebug.galleryAutoplay

    var isShort = false
    var reduceMotion = MercDebug.reduceMotion {
        didSet { switches.reduceMotion = reduceMotion; motion.reset() }
    }
    var lowPower = false {
        didSet { switches.lowPower = lowPower; motion.readConditions() }
    }

    /// Merc and nothing else: no name, no words, no effects.
    var isBare = false {
        didSet { motion.hidesEffects = isBare }
    }

    // What the pretend conversation shows.
    private(set) var words = 0
    private(set) var hasMessage = false
    private(set) var hasCard = false
    private(set) var hasError = false
    private(set) var isCovered = false
    private(set) var isChecked = false
    private(set) var studyDays = 2
    private(set) var isKept = false
    private(set) var skill = "gallery-0"
    /// The student's last bubble, above the card.
    var said: String? {
        switch demo {
        case .sideBySide: return "I'm not sure"
        case .perch: return "Give me one to try"
        default: return nil
        }
    }
    var tapped = "none"

    @ObservationIgnored private var script: Task<Void, Never>?
    @ObservationIgnored private var runs = 0

    init() {
        let switches = Switches()
        self.switches = switches
        let scale = MercDebug.timeScale
        motion = MercMotion(
            clock: scale == 1 ? .live : .scaled(scale),
            conditions: MercConditions(reduceMotion: { switches.reduceMotion }, lowPower: { switches.lowPower }),
            session: session, laurels: laurels
        )
    }

    func play(_ demo: MercDemo) {
        script?.cancel()
        script = Task { await run(demo) }
    }

    func play(_ clip: MercClip) {
        script?.cancel()
        script = Task {
            stage(.hover, place: "")
            caption = clip.title
            guard await wait(0.9) else { return }
            switch clip {
            case .clipReturn:
                motion.send(.returned)
            case .clipMerc:
                motion.send(.messageSent)
                motion.send(.firstTokenWait)
                guard await wait(1.6) else { return }
                for i in 1...24 {
                    words = i / 2
                    motion.send(.streaming(tick: i))
                    guard await wait(0.09) else { return }
                }
                motion.send(.streamEnded)
            case .clipMina, .clipMars, .clipSol:
                motion.perform(clip.member)
            }
        }
    }

    func playAll() async {
        script?.cancel()
        isAutoplaying = true
        let demos = MercDemo.allCases
        for (i, demo) in demos.enumerated() {
            await run(demo, place: "\(i + 1)/\(demos.count)  ")
            guard await wait(0.5) else { break }
        }
        caption = "all moves played"
        isAutoplaying = MercDebug.galleryAutoplay
    }

    func sendCommitted() {
        guard isCovered else { return }
        isCovered = false
        motion.send(.committed)
    }

    private func wait(_ seconds: TimeInterval) async -> Bool {
        do { try await motion.clock.sleep(seconds) } catch { return false }
        return !Task.isCancelled
    }

    private func stage(_ demo: MercDemo, place: String) {
        runs += 1
        self.demo = demo
        let variant: MercVariant = reduceMotion ? .reduced : (isShort ? .short : .full)
        caption = "\(place)group \(demo.group)  \(variant.rawValue)\(lowPower ? "  low power" : "")"
        for move in MercMove.allCases { session.set(move, played: isShort) }
        words = [.dash, .thinking, .writing, .hover, .flyIn, .leanIn, .loop].contains(demo) ? 0 : 20
        hasMessage = ![.dash, .flyIn, .leanIn, .loop, .hover].contains(demo)
        hasCard = [.wingFlare, .nod, .headTilt].contains(demo)
        hasError = false
        isCovered = false
        isChecked = false
        isKept = false
        studyDays = 2
        skill = "gallery-\(runs)"
        tapped = "none"
        // His entrance starts off the page: nobody may see him there first.
        motion.reset(isOffstage: demo == .flyIn && !reduceMotion)
        motion.perform(.merc, isNew: true)
        // Feedback is given on a card he is already at.
        if hasCard { motion.send(.cardReady(onScreen: true)) }
    }

    private func run(_ demo: MercDemo, place: String = "") async {
        stage(demo, place: place)
        guard await wait(demo == .flyIn ? 0.2 : 0.9) else { return }
        switch demo {
        case .hover:
            _ = await wait(7)
        case .dash:
            hasMessage = true
            motion.send(.messageSent)
            _ = await wait(1.4)
        case .thinking:
            motion.send(.firstTokenWait)
            guard await wait(9) else { return }
            motion.send(.streamEnded)
        case .writing:
            motion.send(.firstTokenWait)
            guard await wait(0.5) else { return }
            for i in 1...40 {
                words = i / 2
                motion.send(.streaming(tick: i))
                // One stall, where he should stop too.
                guard await wait(i == 20 ? 0.9 : 0.09) else { return }
            }
            motion.send(.streamEnded)
            _ = await wait(0.9)
        case .delivery, .crowded:
            hasCard = true
            motion.send(.cardReady(onScreen: true))
            _ = await wait(1.6)
        case .belowFold:
            motion.send(.cardReady(onScreen: false))
            _ = await wait(2.2)
        case .wingFlare:
            motion.send(.firstTryCorrect)
            _ = await wait(1.5)
        case .nod:
            motion.send(.cardClosed)
            motion.send(.laterCorrect)
            _ = await wait(1.5)
        case .headTilt:
            motion.send(.wrongAnswer)
            _ = await wait(1.5)
        case .tangled:
            hasError = true
            motion.send(.errorShown)
            guard await wait(1.6) else { return }
            hasError = false
            motion.send(.errorCleared)
            _ = await wait(1.2)
        case .hands:
            isCovered = true
            motion.send(.commitPromptShown)
            guard await wait(2.2) else { return }
            sendCommitted()
            _ = await wait(1.2)
        case .checking:
            motion.send(.auditStarted)
            guard await wait(2.8) else { return }
            isChecked = true
            motion.send(.auditPassed)
            _ = await wait(1.2)
        case .perch:
            hasCard = true
            motion.send(.yourTurnOpened)
            guard await wait(2.4) else { return }
            motion.send(.yourTurnSubmitted)
            _ = await wait(1.2)
        case .laurel:
            isKept = true
            motion.send(.keptIt(skill: skill))
            _ = await wait(2.2)
        case .wreath:
            for _ in 0..<2 {
                studyDays += 1
                motion.send(.studyDayEarned(count: studyDays))
                guard await wait(0.9) else { return }
            }
        case .sideBySide:
            hasCard = true
            motion.send(.notSure)
            _ = await wait(1.6)
        case .flyIn:
            motion.send(.onboardingShown)
            _ = await wait(2)
        case .leanIn:
            motion.send(.composerFocused(true))
            guard await wait(1.4) else { return }
            motion.send(.composerFocused(false))
            _ = await wait(0.8)
        case .loop:
            motion.send(.longPressed)
            _ = await wait(1.4)
        }
    }
}

/// A pretend conversation with every place marked. Invented text only.
private struct MercGalleryStage: View {
    @Bindable var model: MercGalleryModel

    private var motion: MercMotion { model.motion }
    private static let answer = "Compare how many moles of each reactant you have with how many the balanced equation needs. One runs out first."
        .split(separator: " ").map(String.init)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.demo == .laurel {
                LaurelBadge(motion, skill: model.skill, isKept: model.isKept) {
                    VStack(spacing: 0) {
                        Text("Limiting reactants").font(.system(.headline, design: .rounded))
                        Text(model.isKept ? "Kept it" : "Got it").font(.system(.caption, design: .rounded))
                            .foregroundStyle(BrandColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 96)
            }
            if model.demo == .wreath {
                WeekWreath(motion, days: model.studyDays, size: 150, label: "\(model.studyDays) study days this week")
                    .frame(maxWidth: .infinity)
            }
            if isHero {
                let height = MercSpec.artHeight(.onboarding)
                Color.clear.frame(width: height * 160 / 180, height: height).mercSpot(.home, fit: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if model.hasMessage { exchange }
                // Normal chat spacing: he must not cover what is above a card.
                if let said = model.said { bubble(said) }
                if model.hasCard { card }
                Spacer(minLength: 0)
            }
            if model.demo == .belowFold { pill }
            composer
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var isHero: Bool { [.hover, .flyIn, .leanIn, .loop].contains(model.demo) }

    private var exchange: some View {
        VStack(alignment: .leading, spacing: 8) {
            bubble("Which reactant runs out first?")
            HStack(alignment: .top, spacing: 8) {
                Color.clear.frame(width: 44, height: MercSpec.size(.asking).target).mercSpot(.home)
                VStack(alignment: .leading, spacing: 6) {
                    if model.hasError {
                        HStack {
                            Text("No connection.").font(.system(.footnote, design: .rounded))
                            Button("Try again") {}.font(.system(.footnote, design: .rounded).weight(.semibold))
                        }
                        .padding(.top, 18)
                    } else {
                        // Crowded: the answer reaches across his way down.
                        Text(Self.answer.prefix(model.words).joined(separator: " "))
                            .padding(.leading, model.demo == .crowded ? -52 : 0)
                            .padding(.top, model.demo == .crowded ? 64 : 0)
                            .font(.system(.footnote))
                            .frame(maxWidth: .infinity, minHeight: model.hasCard ? nil : 64, alignment: .topLeading)
                            .mercKeepsClear(when: model.words > 0)
                            .mercFrostedCommit(motion, isCovered: model.isCovered, label: "Show the answer") {
                                model.sendCommitted()
                            }
                    }
                    if motion.isLongWait {
                        Text("The first words are taking longer than usual.")
                            .font(.system(.caption)).foregroundStyle(BrandColor.textSecondary)
                    }
                    if model.demo == .checking {
                        Text("4 mol N2 \u{00D7} 3 = 12 mol H2").font(.system(.footnote, design: .monospaced))
                            .padding(6)
                            .mercSpot(.numbers)
                        if model.isChecked { CheckedSeal(motion, label: "Checked").font(.system(.caption)) }
                    }
                }
            }
        }
    }

    private func bubble(_ text: String) -> some View {
        Text(text)
            .font(.system(.footnote, design: .rounded))
            .padding(10)
            .background(BrandColor.userBubble, in: RoundedRectangle(cornerRadius: 14))
            .mercKeepsClear()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What do you compare first?").font(.system(.footnote, design: .rounded).weight(.semibold))
            ForEach(Array(["Grams", "Moles", "Volumes"].enumerated()), id: \.offset) { i, option in
                Button { model.tapped = option } label: {
                    Text(option).font(.system(.footnote))
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.horizontal, 10)
                        .background(model.tapped == option ? BrandColor.accentWash(0.5) : BrandColor.surfaceElevated,
                                    in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("merc.gallery.option.\(option)")
                .mercOption(i)
            }
        }
        .padding(10)
        .background(BrandColor.surface, in: RoundedRectangle(cornerRadius: 14))
        .mercCardDelivery(motion, spaceAbove: 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("merc.gallery.card.\(model.tapped)")
    }

    private var pill: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Spacer()
            Text("Merc has a question").font(.system(.footnote, design: .rounded).weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(BrandColor.surfaceElevated, in: Capsule())
            MercPeek(motion, label: "Go to Merc's question") {
                motion.send(.cardSeen)
                model.tapped = "peek"
            }
            Spacer()
        }
        .padding(.bottom, -10)
    }

    private var composer: some View {
        Text("Ask anything").font(.system(.footnote)).foregroundStyle(BrandColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 14)
            .background(BrandColor.surfaceElevated, in: Capsule())
            .mercSpot(.composer)
    }
}
#endif
