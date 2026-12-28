import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The iPad's reading column: in a regular-width iPad window the chat and a
/// lesson sit in a centred column instead of running edge to edge — a
/// student's message bubble, a lesson's cards and the composer then line up
/// under one another rather than at the two far edges of a 1,000 pt screen.
///
/// The iPhone (any orientation, even the regular-width landscape of the
/// largest phones) and an iPad in a compact window (Split View, Slide Over)
/// are unchanged. The Mac has its own column (`macReadableColumn()`).
public enum ReadingColumn {
    /// The widest the column gets on an iPad: room for a reply's 340 pt
    /// measure, Merc's avatar and a student bubble beside it, without the
    /// student's lines running to the screen's far edge.
    public static let padWidth: CGFloat = 700

    /// The column's cap for this device and window: `padWidth` on an iPad in
    /// a regular-width window, nil (no cap) everywhere else.
    public static func maxWidth(isPad: Bool, isRegularWidth: Bool,
                                width: CGFloat = padWidth) -> CGFloat? {
        isPad && isRegularWidth ? width : nil
    }
}

public extension View {
    /// iPad, regular width: at most `width` wide, centred in whatever is
    /// offered. iPhone, the Mac: the view unchanged.
    @ViewBuilder
    func padReadingColumn(_ width: CGFloat = ReadingColumn.padWidth) -> some View {
        #if os(iOS)
        modifier(PadReadingColumn(width: width))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct PadReadingColumn: ViewModifier {
    let width: CGFloat
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        // The idiom never changes while the app runs, so the iPhone's branch
        // is the view exactly as it was. On an iPad the frames stay put as
        // the window resizes (only their width changes), so a resize keeps
        // the thread's state — a graded check, the scroll position.
        if UIDevice.current.userInterfaceIdiom == .pad {
            content
                .frame(maxWidth: ReadingColumn.maxWidth(isPad: true,
                                                        isRegularWidth: horizontalSizeClass == .regular,
                                                        width: width) ?? .infinity)
                .frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}
#endif
