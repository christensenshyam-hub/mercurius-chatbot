#if os(iOS)
import SwiftUI
import UIKit
import DesignSystem

/// The Arcade, full screen, over whatever opened it: at its menu, or at one
/// game. White like the app (`WhiteArcade`), or dark in the night look
/// (`NightArcade`).
public struct ArcadeScreen: View {
    /// The page's own edge colour, so nothing shows between the two.
    static let margin = UIColor(red: 0x08 / 255, green: 0x0D / 255, blue: 0x24 / 255, alpha: 1)
    static let mutedKey = "arcade.muted"
    static let musicOffKey = "arcade.musicOff"

    private let game: ArcadeGame?
    private let sections: ArcadeSections?
    private let doneLabel: String
    private let onFinish: (ArcadeResult) -> Void
    private let onDone: () -> Void
    @Environment(\.brandLook) private var look

    /// `sections` is what the question games ask about, read once for the
    /// visit. `doneLabel` is what VoiceOver says for Done: where it leads.
    public init(startingAt game: ArcadeGame? = nil, sections: ArcadeSections? = nil, doneLabel: String,
                onFinish: @escaping (ArcadeResult) -> Void = { _ in }, onDone: @escaping () -> Void) {
        self.game = game
        self.sections = sections
        self.doneLabel = doneLabel
        self.onFinish = onFinish
        self.onDone = onDone
    }

    public var body: some View {
        if look == .white {
            WhiteArcade(startingAt: game, sections: sections, doneLabel: doneLabel, onFinish: onFinish, onDone: onDone)
        } else {
            NightArcade(startingAt: game, sections: sections, doneLabel: doneLabel, onFinish: onFinish, onDone: onDone)
        }
    }
}

/// The night look's Arcade: the page fills the screen and has the menu.
private struct NightArcade: View {
    private static let barHeight: CGFloat = 44
    /// `BrandFont.roundedHeadline` as it is at night: in the white app it has
    /// the plain design, and this screen stays dark.
    private static let headline = Font.system(.headline, design: .rounded, weight: .semibold)

    private let doneLabel: String
    private let onFinish: (ArcadeResult) -> Void
    private let onDone: () -> Void
    @State private var session: ArcadeSession
    /// The student's sound choices, kept for the next visit.
    @AppStorage(ArcadeScreen.mutedKey) private var isMuted = false
    @AppStorage(ArcadeScreen.musicOffKey) private var isMusicOff = false
    /// Changes to load the page again after it failed.
    @State private var attempt = 0

    init(startingAt game: ArcadeGame?, sections: ArcadeSections?, doneLabel: String,
         onFinish: @escaping (ArcadeResult) -> Void, onDone: @escaping () -> Void) {
        self.doneLabel = doneLabel
        self.onFinish = onFinish
        self.onDone = onDone
        let defaults = UserDefaults.standard
        _session = State(initialValue: ArcadeSession(start: game, sections: sections,
                                                     isMuted: defaults.bool(forKey: ArcadeScreen.mutedKey),
                                                     playsMusic: !defaults.bool(forKey: ArcadeScreen.musicOffKey)))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: ArcadeScreen.margin).ignoresSafeArea()
            if session.load == .failed {
                failure.frame(maxHeight: .infinity)
            } else {
                ArcadeWebView(session: session, barHeight: Self.barHeight, onFinish: onFinish)
                    .id(attempt)
                    .ignoresSafeArea()
            }
            bar
        }
        .onChange(of: session.isMuted) { _, muted in isMuted = muted }
        .onChange(of: session.playsMusic) { _, music in isMusicOff = !music }
        .accessibilityAction(.escape, onDone)
        // The page is navy in either look.
        .brandLook(.night)
        .preferredColorScheme(.dark)
        // Merc's place, whichever chat it was opened over.
        .brandScreen(.merc)
    }

    /// Above the page's stage, so it covers no control of the page's.
    private var bar: some View {
        HStack {
            Spacer()
            Button(action: onDone) {
                Text("Done")
                    .font(Self.headline)
                    .foregroundStyle(BrandColor.accentText)
                    .padding(.horizontal, BrandSpacing.lg)
                    .frame(minWidth: 44, minHeight: Self.barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityShowsLargeContentViewer()
            .accessibilityLabel(doneLabel)
            .accessibilityIdentifier("arcade.done")
        }
        .frame(height: Self.barHeight)
    }

    private var failure: some View {
        VStack(spacing: BrandSpacing.md) {
            Text("The Arcade didn’t load.")
                .font(Self.headline)
                .foregroundStyle(BrandColor.text)
            DuoButton("Try again", style: .primary) {
                session.restart()
                attempt += 1
            }
            .fixedSize()
        }
        .padding(BrandSpacing.lg)
    }
}
#endif
