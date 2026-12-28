import SwiftUI

/// Rounded companion tokens for the "Duolingo-blueprint" surfaces.
///
/// ADDITIVE + OPT-IN. The base `BrandFont` ramp stays `.default` design and is
/// untouched — chat, lessons, settings, and every pinned snapshot keep their
/// typeface. Only the learning path, the gamified top bar, and the reshaped
/// profile opt into these `rounded*` tokens for the playful, gamified feel.
///
/// On white they are the system's own design: the white look has no rounded
/// type (docs/white-ui/PLAN.md §2.4). That is the app's look, settled at launch,
/// so a night card inside the white app that keeps its rounded title asks for
/// `design: .rounded` itself.
///
/// Like the base ramp, each token is built from a `Font.TextStyle`, so it scales
/// with Dynamic Type — including the accessibility sizes.
public extension BrandFont {
    #if os(macOS)
    // The Mac's sizes (`MacTypeRamp`), as in `BrandFont`.
    static let roundedLargeTitle = Font.system(size: MacTypeRamp.largeTitle, weight: .bold, design: .rounded)
    static let roundedTitle = Font.system(size: MacTypeRamp.title, weight: .bold, design: .rounded)
    static let roundedTitle3 = Font.system(size: MacTypeRamp.title3, weight: .bold, design: .rounded)
    static let roundedHeadline = Font.system(size: MacTypeRamp.subheading, weight: .semibold, design: .rounded)
    static let roundedBody = Font.system(size: MacTypeRamp.body, weight: .regular, design: .rounded)
    static let roundedBodyEmphasized = Font.system(size: MacTypeRamp.body, weight: .semibold, design: .rounded)
    static let roundedCaption = Font.system(size: MacTypeRamp.caption, weight: .semibold, design: .rounded)
    #else
    private static let playful: Font.Design = BrandAppearance.look == .white ? .default : .rounded

    /// Big playful display — the path hero, profile header. Scales from `.largeTitle`.
    static let roundedLargeTitle = Font.system(.largeTitle, design: playful, weight: .bold)

    /// Section / screen titles. Scales from `.title2`.
    static let roundedTitle = Font.system(.title2, design: playful, weight: .bold)

    /// Prominent numbers — XP, level, streak counts. Scales from `.title3`.
    static let roundedTitle3 = Font.system(.title3, design: playful, weight: .bold)

    /// Subheadings, unit banners, chip labels. Scales from `.headline`.
    static let roundedHeadline = Font.system(.headline, design: playful, weight: .semibold)

    /// Reading text on a rounded surface. Scales from `.body`.
    static let roundedBody = Font.system(.body, design: playful, weight: .regular)

    /// Emphasis on a rounded surface — button labels, node titles. Scales from `.body`.
    static let roundedBodyEmphasized = Font.system(.body, design: playful, weight: .semibold)

    /// Supporting text on a rounded surface. Scales from `.footnote`.
    static let roundedCaption = Font.system(.footnote, design: playful, weight: .semibold)
    #endif
}
