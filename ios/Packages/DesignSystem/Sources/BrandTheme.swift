import SwiftUI

/// Whose colours a screen wears. A chat takes its mode's (Luna for
/// Discussion, Mars for Debate), Daily Debate takes Mars's, and everything
/// else is Merc's: the usual purple.
///
/// A screen says so once, with `brandScreen(_:)`; the tokens (`BrandColor`,
/// `BrandGradient`, `Night`) do the rest. Colours with a meaning (right,
/// wrong, XP, streak, Daily Debate's tiles) are the same in every theme.
public enum BrandTheme: Int, CaseIterable, Sendable {
    case merc, luna, mars

    /// The theme of a chat this character hosts.
    public init(_ member: CastMember) {
        switch member {
        case .luna: self = .luna
        case .mars: self = .mars
        case .merc, .mina, .sol: self = .merc
        }
    }

    /// Whose theme it is.
    public var host: CastMember {
        switch self {
        case .merc: return .merc
        case .luna: return .luna
        case .mars: return .mars
        }
    }
}

/// A value for each theme.
struct Themed<Value> {
    let merc: Value
    let luna: Value
    let mars: Value

    subscript(theme: BrandTheme) -> Value {
        switch theme {
        case .merc: return merc
        case .luna: return luna
        case .mars: return mars
        }
    }

    func map<New>(_ change: (Value) -> New) -> Themed<New> {
        Themed<New>(merc: change(merc), luna: change(luna), mars: change(mars))
    }
}

extension Themed: Sendable where Value: Sendable {}

/// The screens that have said whose colours they wear, oldest first: the one
/// that came last is in front. (A full screen's own theme arrives before the
/// screen under it has left.)
struct BrandScreens {
    private var shown: [(id: ObjectIdentifier, theme: BrandTheme)] = []

    var front: BrandTheme { shown.last?.theme ?? .merc }

    mutating func show(_ theme: BrandTheme, by id: ObjectIdentifier) {
        if let index = shown.firstIndex(where: { $0.id == id }) {
            shown[index].theme = theme
        } else {
            shown.append((id, theme))
        }
    }

    mutating func hide(_ id: ObjectIdentifier) {
        shown.removeAll { $0.id == id }
    }
}

public extension View {
    /// This screen wears `theme`, and while it is in front so does all that
    /// belongs to it: its sheets, the tab bar, the system's tint.
    func brandScreen(_ theme: BrandTheme) -> some View {
        #if os(macOS)
        modifier(FrontBrandScreen(theme: theme))
        #else
        background { FrontBrandScreen(theme: theme).accessibilityHidden(true) }
            .brandTheme(theme)
        #endif
    }

    /// iPhone: only this view and what is inside it, whatever is in front.
    /// The Mac's colours are the window's, so there it changes nothing.
    func brandTheme(_ theme: BrandTheme) -> some View {
        environment(\.brandTheme, theme)
    }

    /// iPhone: this view and what is inside it has `look`, whatever the app's
    /// is. A night scene in the white app asks for `.night`, and its text,
    /// fields and materials are the dark ones again.
    ///
    /// A sheet takes its look from the window, not from the view that opened
    /// it, so a night screen says this on its own sheets too; and the status
    /// bar needs `.preferredColorScheme(.dark)` on the screen. The Mac has one
    /// look: there it changes nothing.
    @ViewBuilder func brandLook(_ look: BrandLook) -> some View {
        #if os(iOS)
        // The other look goes in first (modifiers further out run first). A
        // sheet holds the look of the screen that opened it but shows the
        // window's, and SwiftUI skips a value it already holds: without this
        // a night screen's sheets stay white.
        environment(\.brandLook, look)
            .environment(\.brandLook, look == .night ? .white : .night)
            .environment(\.colorScheme, look.colorScheme)
        #else
        self
        #endif
    }

    /// iPhone, white look: this view wears `helper`'s colours and not the
    /// screen's host's. For Mina and Sol, who step into a lesson without a
    /// `BrandTheme` of their own: `.brandHelper(.sol)` on the hint card.
    /// `nil` gives the screen's host back. In the night look and on the Mac it
    /// changes nothing. Sheets don't take it from the view that opened them.
    @ViewBuilder func brandHelper(_ helper: CastMember?) -> some View {
        #if os(iOS)
        environment(\.brandHelper, helper)
        #else
        self
        #endif
    }

    /// iPhone: `.classic` keeps today's rounded-rectangle `BrandButton` in the
    /// white look too. For the screens that change colour only: the age gate,
    /// consent, privacy, crisis help, under-13 and report. (The Mac's crisis
    /// view has its own flag, and this changes nothing there.)
    @ViewBuilder func brandButtonShape(_ shape: BrandButtonShape) -> some View {
        #if os(iOS)
        environment(\.brandButtonShape, shape)
        #else
        self
        #endif
    }
}

/// Which shape `BrandButton` takes.
public enum BrandButtonShape: Sendable {
    /// The look's own: a pill on white, a rounded rectangle at night.
    case standard
    /// The rounded rectangle in both.
    case classic
}

#if canImport(UIKit)
import UIKit

// The iPhone's tokens are dynamic `UIColor`s, and the theme is a trait they
// read, as they read Increase Contrast. So a colour kept in a constant
// follows too, and a change redraws colours without re-running any view.

struct BrandThemeTrait: UITraitDefinition {
    static let defaultValue = BrandTheme.merc
    static let affectsColorAppearance = true
    static let name = "BrandTheme"
}

/// The look (`BrandLook`): the app's own, unless a view asked for another.
struct BrandLookTrait: UITraitDefinition {
    static let defaultValue = BrandAppearance.look
    static let affectsColorAppearance = true
    static let name = "BrandLook"
}

/// The character who stepped in, on white only (`brandHelper(_:)`).
struct BrandHelperTrait: UITraitDefinition {
    static let defaultValue: CastMember? = nil
    static let affectsColorAppearance = true
    static let name = "BrandHelper"
}

extension UITraitCollection {
    var brandTheme: BrandTheme { self[BrandThemeTrait.self] }
    var brandLook: BrandLook { self[BrandLookTrait.self] }
    var brandHelper: CastMember? { self[BrandHelperTrait.self] }
}

private struct BrandThemeKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = BrandTheme.merc

    static func read(from traits: UITraitCollection) -> BrandTheme { traits.brandTheme }

    static func write(to traits: inout UIMutableTraits, value: BrandTheme) {
        traits[BrandThemeTrait.self] = value
    }
}

private struct BrandLookKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = BrandAppearance.look

    static func read(from traits: UITraitCollection) -> BrandLook { traits.brandLook }

    static func write(to traits: inout UIMutableTraits, value: BrandLook) {
        traits[BrandLookTrait.self] = value
    }
}

private struct BrandHelperKey: UITraitBridgedEnvironmentKey {
    static let defaultValue: CastMember? = nil

    static func read(from traits: UITraitCollection) -> CastMember? { traits.brandHelper }

    static func write(to traits: inout UIMutableTraits, value: CastMember?) {
        traits[BrandHelperTrait.self] = value
    }
}

/// Puts the front screen's theme on its window: a sheet's traits come from
/// the window, not from the view that opened it.
private struct FrontBrandScreen: UIViewRepresentable {
    let theme: BrandTheme

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.theme = theme
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.theme = theme }

    final class Probe: UIView {
        private static var screens: [ObjectIdentifier: BrandScreens] = [:]

        var theme = BrandTheme.merc {
            didSet { if theme != oldValue, let window { show(on: window) } }
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard let window, window !== newWindow else { return }
            Self.screens[ObjectIdentifier(window)]?.hide(ObjectIdentifier(self))
            Self.apply(to: window)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { show(on: window) }
        }

        private func show(on window: UIWindow) {
            Self.screens[ObjectIdentifier(window), default: BrandScreens()].show(theme, by: ObjectIdentifier(self))
            Self.apply(to: window)
        }

        private static func apply(to window: UIWindow) {
            let front = screens[ObjectIdentifier(window)]?.front ?? .merc
            guard window.traitCollection.brandTheme != front else { return }
            window.traitOverrides[BrandThemeTrait.self] = front
        }
    }
}
#else
import Observation

// The Mac has no custom traits. Its tokens read the front screen's theme
// from here, and a view that read one redraws when it changes.

private struct BrandThemeKey: EnvironmentKey {
    static let defaultValue = BrandTheme.merc
}

final class FrontBrandTheme: Observable, @unchecked Sendable {
    static let shared = FrontBrandTheme()

    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    private var screens = BrandScreens()

    var theme: BrandTheme {
        registrar.access(self, keyPath: \.theme)
        return lock.withLock { screens.front }
    }

    func change(_ edit: (inout BrandScreens) -> Void) {
        var next = lock.withLock { screens }
        let old = next.front
        edit(&next)
        guard next.front != old else { return lock.withLock { screens = next } }
        registrar.withMutation(of: self, keyPath: \.theme) { lock.withLock { screens = next } }
    }
}

private struct FrontBrandScreen: ViewModifier {
    let theme: BrandTheme
    @State private var id = Token()

    private final class Token: Sendable {}

    func body(content: Content) -> some View {
        content
            .onChange(of: theme) { _, theme in show(theme) }
            .onAppear { show(theme) }
            .onDisappear { FrontBrandTheme.shared.change { $0.hide(ObjectIdentifier(id)) } }
    }

    private func show(_ theme: BrandTheme) {
        FrontBrandTheme.shared.change { $0.show(theme, by: ObjectIdentifier(id)) }
    }
}
#endif

extension EnvironmentValues {
    var brandTheme: BrandTheme {
        get { self[BrandThemeKey.self] }
        set { self[BrandThemeKey.self] = newValue }
    }
}

private struct BrandButtonShapeKey: EnvironmentKey {
    static let defaultValue = BrandButtonShape.standard
}

public extension EnvironmentValues {
    /// The look here: what a view branches its layout on. Set it with
    /// `brandLook(_:)`. Always `.night` on the Mac.
    internal(set) var brandLook: BrandLook {
        get {
            #if os(iOS)
            self[BrandLookKey.self]
            #else
            .night
            #endif
        }
        set {
            #if os(iOS)
            self[BrandLookKey.self] = newValue
            #endif
        }
    }

    /// Set with `brandHelper(_:)`; read `brandHost`.
    internal var brandHelper: CastMember? {
        get {
            #if os(iOS)
            self[BrandHelperKey.self]
            #else
            nil
            #endif
        }
        set {
            #if os(iOS)
            self[BrandHelperKey.self] = newValue
            #endif
        }
    }

    /// Whose colours are worn here: the helper's if one stepped in, else the
    /// screen's host's. For picking a face or a name, not a colour: the
    /// colours follow by themselves.
    var brandHost: CastMember { brandHelper ?? brandTheme.host }

    /// Set with `brandButtonShape(_:)`. Only the iPhone's buttons read it.
    internal(set) var brandButtonShape: BrandButtonShape {
        get { self[BrandButtonShapeKey.self] }
        set { self[BrandButtonShapeKey.self] = newValue }
    }
}
