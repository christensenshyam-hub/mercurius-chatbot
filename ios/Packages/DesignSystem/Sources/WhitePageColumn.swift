import SwiftUI

/// The white look's reading column on an iPad: 720 points, in the middle.
/// Nothing on an iPhone, which is narrower, at night, or on the Mac.
public enum WhitePage {
    public static let columnWidth: CGFloat = 720
}

public extension View {
    func whitePageColumn(_ width: CGFloat = WhitePage.columnWidth) -> some View {
        #if os(iOS)
        modifier(WhitePageColumn(width: width))
        #else
        self
        #endif
    }

    /// The same column for a Form or a List, which goes on scrolling from the
    /// room beside it.
    func whiteFormColumn() -> some View {
        #if os(iOS)
        modifier(WhiteFormColumn())
        #else
        self
        #endif
    }

    /// The bar of a page in that column, whose content says when it is under
    /// it (`underWhitePageBar`). It is the page's colour then: left to the
    /// system, a violet card passing under it turned the bar grey and the
    /// title white. On an iPad a large title stood off to the column's left:
    /// `underWhitePageBar` draws the page's heading in the column instead.
    func whitePageBar() -> some View {
        #if os(iOS)
        modifier(WhitePageBar())
        #else
        self
        #endif
    }

    /// The content of a scrolling page that has a `whitePageBar`. `heading` is
    /// the page's title where the iPad's tab bar takes the bar's place.
    func underWhitePageBar(heading: String? = nil) -> some View {
        #if os(iOS)
        modifier(UnderWhitePageBar(heading: heading))
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The page's colour under the glass tab bar, for a page's bottom safe area
/// inset: a violet banner or button behind the glass took the selected tab's
/// label to 3.5:1.
public struct WhiteTabBarGround: View {
    public init() {}

    public var body: some View {
        Color.clear
            .frame(height: 0)
            .background(BrandColor.background, ignoresSafeAreaEdges: .bottom)
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [BrandColor.background.opacity(0), BrandColor.background], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20)
            }
            .allowsHitTesting(false)
    }
}

private struct IsUnderBar: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct UnderWhitePageBar: ViewModifier {
    let heading: String?
    @Environment(\.brandLook) private var look
    @Environment(\.horizontalSizeClass) private var widthClass
    /// A large title's height, which goes under the bar first.
    @ScaledMetric(relativeTo: .largeTitle) private var title: CGFloat = 48
    @State private var isUnder = false

    func body(content: Content) -> some View {
        let limit = widthClass == .regular ? 1 : title
        VStack(spacing: 0) {
            if let heading, drawsHeading {
                Text(heading)
                    .font(.largeTitle.bold())
                    .foregroundStyle(BrandColor.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, BrandSpacing.lg)
                    .padding(.top, BrandSpacing.md)
                    .frame(maxWidth: WhitePage.columnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            content
        }
            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -limit } action: { isUnder = $0 }
            .preference(key: IsUnderBar.self, value: isUnder)
    }

    /// iPadOS 17 has its tabs at the bottom, so the bar's own title shows.
    private var drawsHeading: Bool {
        guard look == .white, widthClass == .regular else { return false }
        if #available(iOS 18, *) { return true }
        return false
    }
}

private struct WhitePageBar: ViewModifier {
    @Environment(\.brandLook) private var look
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var isOver = false

    func body(content: Content) -> some View {
        let isWhite = look == .white
        content
            .onPreferenceChange(IsUnderBar.self) { value in MainActor.assumeIsolated { isOver = value } }
            .navigationBarTitleDisplayMode(isWhite && widthClass == .regular ? .inline : .automatic)
            .toolbarColorScheme(isWhite ? .light : nil, for: .navigationBar)
            // Not before: the bar's ground covers the large title.
            .toolbarBackground(isWhite && isOver ? .visible : .automatic, for: .navigationBar)
            .modifier(BarGround(isOn: isWhite))
            .safeAreaInset(edge: .bottom, spacing: 0) { if isWhite { WhiteTabBarGround() } }
    }

    private struct BarGround: ViewModifier {
        let isOn: Bool

        @ViewBuilder func body(content: Content) -> some View {
            if isOn { content.toolbarBackground(BrandColor.background, for: .navigationBar) } else { content }
        }
    }
}

private struct WhitePageColumn: ViewModifier {
    let width: CGFloat
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: look == .white ? width : nil)
            .frame(maxWidth: look == .white ? .infinity : nil)
    }
}

private struct WhiteFormColumn: ViewModifier {
    @Environment(\.brandLook) private var look
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Nil: the system's own margin.
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var margin: CGFloat? {
        guard look == .white, width > WhitePage.columnWidth else { return nil }
        return (width - WhitePage.columnWidth) / 2 + BrandSpacing.lg
    }
}
#endif
