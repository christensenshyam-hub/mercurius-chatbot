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

extension UITraitCollection {
    var brandTheme: BrandTheme { self[BrandThemeTrait.self] }
}

private struct BrandThemeKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = BrandTheme.merc

    static func read(from traits: UITraitCollection) -> BrandTheme { traits.brandTheme }

    static func write(to traits: inout UIMutableTraits, value: BrandTheme) {
        traits[BrandThemeTrait.self] = value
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
