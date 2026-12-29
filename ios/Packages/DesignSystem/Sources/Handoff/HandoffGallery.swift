#if DEBUG
import SwiftUI

/// Every handoff on a pretend chat, at any moment and any speed: the white
/// section of the gallery (`-MercGallery YES`). To open it on one frame, for a
/// photo:
///
///     -MercGallery YES -HandoffScene mars -HandoffTime 4.5
///
/// with, where they matter, `-HandoffFrom luna`, `-HandoffKind short`,
/// `-HandoffLeft 0.3` (seconds since the button), `-HandoffSeats NO`, and
/// `-HandoffPlay YES` in place of a time to play it. DEBUG only.
struct HandoffGallery: View {
    /// What the launch arguments ask for.
    struct Request: Equatable {
        var to = CastMember.mars
        var from: CastMember?
        var kind = HandoffKind.full
        var time: Double?
        var left: Double?
        var hasSeats = true
        var plays = false

        static let launch: Request? = {
            let arguments = ProcessInfo.processInfo.arguments
            func value(_ flag: String) -> String? {
                guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
                return arguments[i + 1]
            }
            guard let to = value("-HandoffScene").flatMap(CastMember.init(rawValue:)) else { return nil }
            return Request(to: to, from: value("-HandoffFrom").flatMap(CastMember.init(rawValue:)),
                           kind: value("-HandoffKind").flatMap(HandoffKind.init(rawValue:)) ?? .full,
                           time: value("-HandoffTime").flatMap(Double.init), left: value("-HandoffLeft").flatMap(Double.init),
                           hasSeats: value("-HandoffSeats") != "NO", plays: value("-HandoffPlay") == "YES")
        }()
    }

    let close: () -> Void

    @State private var request: Request
    @State private var time = 0.0
    @State private var speed = 1.0
    @State private var reduceMotion = false
    @State private var showsControls: Bool
    @State private var run: HandoffRun?
    @State private var ending = "not played"
    @State private var fromSeat: CGRect?
    @State private var toSeat: CGRect?
    /// The arriving host's page is the one underneath.
    @State private var hasSwitched = false
    @Environment(\.verticalSizeClass) private var height

    init(_ request: Request? = nil, close: @escaping () -> Void = {}) {
        self.close = close
        let request = request ?? Request()
        _request = State(initialValue: request)
        _time = State(initialValue: request.time ?? 0)
        _showsControls = State(initialValue: request.time == nil && !request.plays)
    }

    private var from: CastMember { request.from ?? (request.to == .merc ? .mars : .merc) }

    private var script: HandoffScript {
        let kind: HandoffKind = reduceMotion ? .still : request.kind
        switch request.to {
        case .mars: return .toMars(from: from, kind)
        case .luna: return .toLuna(from: from, kind)
        case .merc: return .toMerc(from: from, mode: "Guide me first", isGuided: true, kind)
        case .mina: return .toMina(from: from, kind)
        case .sol: return .toSol(beside: from, kind)
        }
    }

    private var seats: HandoffSeats { request.hasSeats ? HandoffSeats(from: fromSeat, to: toSeat) : HandoffSeats() }

    /// Past `hold` the slider is the button's time.
    private var moment: HandoffMoment {
        if request.time != nil, !showsControls { return HandoffMoment(time, left: request.left) }
        let hold = script.timing.hold
        return time > hold ? HandoffMoment(time, left: time - hold) : HandoffMoment(time)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            chat
            if let run {
                overlay(run) { HandoffView(run, seats: seats) }
            } else if showsControls || request.time != nil {
                let still = HandoffRun(script)
                overlay(still) { HandoffShow(run: still, seats: seats, fixed: moment).allowsHitTesting(false) }
            }
            if showsControls { controls }
        }
        .background(Color.white.ignoresSafeArea())
        .brandLook(.white)
        .preferredColorScheme(.light)
        .task {
            guard request.plays else { return }
            try? await Task.sleep(for: .seconds(0.6))
            play()
        }
    }

    /// A short one covers the messages alone.
    @ViewBuilder private func overlay(_ run: HandoffRun, @ViewBuilder _ scene: () -> some View) -> some View {
        if run.script.kind == .short {
            scene().padding(.top, 56).padding(.bottom, 68).clipped()
        } else {
            scene()
        }
    }

    private func play() {
        hasSwitched = false
        ending = "playing"
        let run = HandoffRun(script, clock: .scaled(speed)) { end in
            ending = end.rawValue
            self.run = nil
            hasSwitched = end != .failed
        }
        self.run = run
        // As in the app: the new page is there under the scene.
        Task {
            try? await Task.sleep(for: .seconds(0.5 / speed))
            if self.run === run { hasSwitched = true }
        }
    }

    // MARK: The pretend chat

    private var isShowing: Bool { run != nil || showsControls || request.time != nil }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(hasSwitched ? script.words.title : "The old mode").font(.headline)
                Text(ending).font(.caption.monospaced()).foregroundStyle(Color(hex: 0x555555)).accessibilityIdentifier("handoff.gallery.end")
                Spacer()
            }
            .frame(height: 40)
            Text("An invented message, for the size.")
                .padding(12).background(Color(hex: 0xF1F1F4), in: RoundedRectangle(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
            ZStack(alignment: .bottomLeading) {
                seat(from, 60) { fromSeat = $0 }.opacity(!hasSwitched && !isShowing ? 1 : 0)
                seat(script.to, 70) { toSeat = $0 }.opacity(hasSwitched && !isShowing ? 1 : 0)
            }
            Text("An invented reply on two lines, so there is something under the scene to fade.").font(.body)
            Spacer()
            Button("Show the controls") { showsControls = true }.foregroundStyle(Color(hex: 0x6B6B6B))
                .accessibilityIdentifier("handoff.gallery.show")
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, 18)
                .overlay(Capsule().strokeBorder(Color(hex: 0x8F8F8F)))
        }
        .foregroundStyle(Color.black)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private func seat(_ member: CastMember, _ visible: CGFloat, _ found: @escaping (CGRect) -> Void) -> some View {
        Group {
            if member == .merc {
                let art = MercSpec.artHeight(visible: visible)
                Merc(state: .idle, size: art, rig: MercActing.stand(0))
                    .offset(y: (0.5 - MercSpec.solesShare) * art + visible / 2)
                    .frame(width: visible * 0.74, height: visible)
            } else {
                CastView(member, .ready, visible: visible)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { found($0) }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 8) {
            Picker("Scene", selection: $request.to) {
                ForEach([CastMember.mars, .luna, .merc, .mina, .sol], id: \.self) { Text($0.name).tag($0) }
            }
            .accessibilityIdentifier("handoff.gallery.scene")
            HStack {
                Picker("From", selection: Binding(get: { from }, set: { request.from = $0 })) {
                    ForEach([CastMember.merc, .mars, .luna], id: \.self) { Text("from \($0.name)").tag($0) }
                }
                .pickerStyle(.menu)
                Picker("Kind", selection: $request.kind) {
                    ForEach(HandoffKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            HStack {
                Text(String(format: "%.2f", time)).font(.body.monospacedDigit()).frame(width: 52)
                Slider(value: $time, in: 0...(script.timing.hold + script.timing.exit)).accessibilityIdentifier("handoff.gallery.time")
                Button("Play") { play() }.buttonStyle(.borderedProminent).foregroundStyle(Color.white).accessibilityIdentifier("handoff.gallery.play")
            }
            HStack {
                Picker("Speed", selection: $speed) {
                    ForEach([0.1, 0.25, 0.5, 1], id: \.self) { Text("\($0.formatted())x").tag($0) }
                }
                Button("Hide") { showsControls = false; request.time = nil }.accessibilityIdentifier("handoff.gallery.hide")
                Button("Close", action: close).accessibilityIdentifier("handoff.gallery.close")
            }
            HStack {
                Toggle("Reduce Motion", isOn: $reduceMotion)
                Toggle("Seats", isOn: $request.hasSeats)
            }
        }
        .pickerStyle(.segmented)
        .font(.footnote)
        .tint(Color(hex: 0x6D3BE8))
        .padding(12)
        .background(Color(hex: 0xF1F1F4), in: RoundedRectangle(cornerRadius: 20))
        .foregroundStyle(Color.black)
        .padding(.horizontal, 8)
        .opacity(run == nil ? 1 : 0)
        .onTapGesture {}
    }
}
#endif
