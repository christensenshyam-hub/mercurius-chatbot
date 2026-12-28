import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The two looks of the iPhone and iPad app. The Mac only has `night`.
public enum BrandLook: String, CaseIterable, Sendable {
    /// White pages, black text, one accent colour per character.
    case white
    /// Night Studio's dark.
    case night

    /// The system's own parts (keyboard, alerts, materials) in this look.
    public var colorScheme: ColorScheme { self == .white ? .light : .dark }
}

/// How the app looks: `iPhoneLook` is the one switch for the iPhone and iPad,
/// and the Mac is always Night Studio's dark (docs/white-ui/PLAN.md §2.1).
///
/// To see the other look:
/// - a DEBUG build: launch with `-BrandLook night` (or `white`);
/// - any build: change `iPhoneLook`, and in `ios/project.yml` the style and
///   the launch colour, or the first moment is still the other look's.
///
/// It is read once, at launch, so reopen the app after a change.
///
/// - Every scene root applies `colorScheme`, so SwiftUI follows the look
///   whatever the system or a student's old setting says.
/// - The iPhone's Info.plist also sets `UIUserInterfaceStyle`
///   (`ios/project.yml`), fixed when the app is built, for the launch screen
///   and the system's own sheets.
/// - The Mac sets `NSApp.appearance` to Dark Aqua at launch
///   (`MacAppDelegate`), so its menus and panels follow.
///
/// The System / Light / Dark choice earlier versions offered is gone from
/// Settings; a stored choice (`ThemePreferenceStore`) is no longer read.
///
/// Colours follow by themselves (`BrandColor`). A view whose layout differs
/// reads `@Environment(\.brandLook)`, not this: a night card inside a white
/// app has its own look.
public enum BrandAppearance {
    /// THE SWITCH: the look of the iPhone and iPad app.
    public static let iPhoneLook: BrandLook = .white

    /// The look this launch of the app has.
    public static let look: BrandLook = look(onMac: isMac, argument: launchArgument)

    /// The look for a platform: the Mac's never changes, and an argument that
    /// isn't a look counts as none.
    static func look(onMac: Bool, argument: String?) -> BrandLook {
        guard !onMac else { return .night }
        return argument.flatMap(BrandLook.init(rawValue:)) ?? iPhoneLook
    }

    private static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// `-BrandLook night`, from the launch arguments alone: a value stored in
    /// the app's defaults never counts.
    private static var launchArgument: String? {
        #if DEBUG
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["BrandLook"] as? String
        #else
        nil
        #endif
    }

    /// The colour scheme of every window, sheet and preview host.
    public static var colorScheme: ColorScheme { look.colorScheme }

    #if os(iOS)
    /// The same for UIKit: a window's `overrideUserInterfaceStyle`.
    public static var interfaceStyle: UIUserInterfaceStyle { look == .white ? .light : .dark }
    #endif

    /// The iPhone's interface tint, set on each root container (the tab
    /// shell, Home, the first-run gate, Settings and the sheets): the tab
    /// bar's selected item, back and toolbar buttons, text-style buttons and
    /// links. It is `accentText`, the accent made to be read as text. At
    /// night the fill indigo (`accent`, the asset `AccentColor`) as text is
    /// 4.21:1 on the canvas, and the tab bar's selected label was 3.2:1 on
    /// its highlight. Controls that want the accent as a fill, such as
    /// switches, set `BrandColor.accent` themselves. (The Mac tints with
    /// `Night.prominent`.)
    public static var tint: Color { BrandColor.accentText }
}
