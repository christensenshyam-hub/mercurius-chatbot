import ChatFeature
import DesignSystem
import NetworkingKit
import OSLog
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Whether a launch opens with First Light (docs/merc-motion/FIRST_LIGHT.md):
/// only the first time the first run is ever shown on this device.
struct FirstLightLaunch: Equatable {
    /// Set the first time the first run is shown, whether or not First Light
    /// played and whatever the student does next. It says nothing about age
    /// or consent.
    static let presentedKey = "hasPresentedFirstRun"

    /// The first run was shown before: finished, interrupted, or skipped.
    var wasPresented = false
    /// Signs of someone who was here before that flag existed.
    var hasFinishedFirstRun = false
    var hasAnsweredConsent = false
    var hasAgeRange = false
    var hasID = false
    var hasProgress = false
    /// The under-13 stop is an access check, and it comes first.
    var isStopped = false

    /// A link, a reminder or a shortcut opened the app: it goes where they
    /// asked.
    var isRouted = false
    /// The two-screen first run (`R2Flag.shortOnboarding`) opens on the age
    /// screen, where Merc has a place. The longer one opens on Meet Merc, who
    /// says hello himself; both would be one hello too many.
    var opensOnAge = true
    var reducesMotion = false
    var usesVoiceOver = false

    /// Nobody has seen this first run before.
    var isFirstRun: Bool {
        !wasPresented && !hasFinishedFirstRun && !hasAnsweredConsent && !hasAgeRange && !hasID && !hasProgress && !isStopped
    }

    var plays: Bool { isFirstRun && !isRouted && opensOnAge && !reducesMotion && !usesVoiceOver }

    /// What the defaults and the system can say at once. The rest is known
    /// once `AppGate.start()` has read the Keychain.
    @MainActor
    init(defaults: UserDefaults, flags: R2Flags) {
        wasPresented = defaults.bool(forKey: Self.presentedKey)
        hasFinishedFirstRun = defaults.bool(forKey: OnboardingFlow.storageKey)
        hasAnsweredConsent = defaults.integer(forKey: ConsentGate.storageKey) != 0
        opensOnAge = flags.isOn(.shortOnboarding)
        isRouted = LaunchRoute.isRouted
        #if canImport(UIKit)
        reducesMotion = UIAccessibility.isReduceMotionEnabled
        usesVoiceOver = UIAccessibility.isVoiceOverRunning
        #endif
        #if DEBUG
        reducesMotion = reducesMotion || MercDebug.reduceMotion
        #endif
    }

    init() {}

    #if DEBUG
    static let logger = Logger(subsystem: "com.mayoailiteracy.mercurius", category: "firstLight")

    enum Asked { case replay, automatic, never }

    /// `-FirstLight YES` plays it over whatever this launch opens on, and
    /// remembers nothing; `-FirstLight auto` decides as a release does. A
    /// launch that sets up its own state (the UI tests, `-GateStep`) goes
    /// without.
    static func asked(_ arguments: [String]) -> Asked {
        if let i = arguments.firstIndex(of: "-FirstLight"), arguments.indices.contains(i + 1) {
            switch arguments[i + 1].lowercased() {
            case "yes": return .replay
            case "auto": return .automatic
            default: return .never
            }
        }
        return setsItselfUp(arguments) ? .never : .automatic
    }

    private static func setsItselfUp(_ arguments: [String]) -> Bool {
        ["-UITests", "-GateStep", "-consentVersion", "-hasSeenOnboarding", "-StubRelay", "-ResetConsent"].contains(where: arguments.contains)
    }

    /// Such a launch has no hello again either (`MercReturn`), unless it asks:
    /// `-MercReturn YES`.
    static func returnIsOff(_ arguments: [String]) -> Bool {
        if let i = arguments.firstIndex(of: "-MercReturn"), arguments.indices.contains(i + 1) { return arguments[i + 1] != "YES" }
        return setsItselfUp(arguments)
    }
    #endif
}

/// How the app was opened. The app's delegate fills it in before the first
/// view exists; `onOpenURL` comes too late to decide on an opening.
@MainActor
public enum LaunchRoute {
    public static var isRouted = false
}

// MARK: - The first screen under it

extension EnvironmentValues {
    /// First Light covers this screen: Merc is on his way here, and nothing
    /// takes the keyboard yet.
    @Entry var isUnderFirstLight = false
}

/// Where Merc stands on the first screen: his art box.
struct FirstLightHeaderKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

#if os(iOS)
/// Merc at the top of the age screen. He comes with the screen, or, on a first
/// launch, out of First Light.
struct AgeHeaderMerc: View {
    /// Wing tips to soles.
    let visible: CGFloat
    @Environment(\.isUnderFirstLight) private var isUnderFirstLight

    var body: some View {
        let art = MercSpec.artHeight(visible: visible)
        Group {
            if isUnderFirstLight { Color.clear } else { Standing(art: art) }
        }
        .frame(width: art * 160 / 180, height: art)
        .anchorPreference(key: FirstLightHeaderKey.self, value: .bounds) { $0 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Made the moment First Light puts him here, so he starts out in the
    /// very pose he landed in.
    private struct Standing: View {
        let art: CGFloat
        @State private var motion = MercMotion()
        var body: some View { MercView(motion, size: art) }
    }

    /// How tall he can be with the keyboard up, so that he keeps one size and
    /// the field, its message and the button keep their places. Nil: the
    /// words need all of it.
    /// - Parameters:
    ///   - height: the screen's, inside the safe area, without a keyboard.
    ///   - needs: the heading, the field and the button, with their spacing.
    static func size(height: CGFloat, needs: CGFloat, keyboard: CGFloat) -> CGFloat? {
        let room = height - keyboard - needs
        return [114, 96, 80, 64].first { MercSpec.artHeight(visible: $0) + BrandSpacing.sm <= room }
    }

    /// The number pad above the safe area. It isn't known before it is up.
    @MainActor
    static func keyboard(bottomInset: CGFloat) -> CGFloat {
        if UIDevice.current.userInterfaceIdiom == .pad { return 420 }
        return bottomInset > 0 ? 268 : 226
    }
}
#endif
