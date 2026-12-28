import SwiftUI

/// Screens outside chat and lessons read larger: `steps` up from the
/// student's own text size, never past the largest ordinary size.
/// Accessibility sizes stay as the student set them.
enum LargerTextSize {
    static func size(for size: DynamicTypeSize, steps: Int) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard size < .xxxLarge, let i = all.firstIndex(of: size) else { return size }
        return min(all[min(i + steps, all.count - 1)], .xxxLarge)
    }
}

public extension View {
    /// Two steps up make captions 17 pt and body text 21 pt at the default
    /// setting. Once per screen, and again on each sheet it opens (a sheet may
    /// or may not take its opener's size; it is never raised twice). The Mac
    /// has no Dynamic Type: nothing there.
    @ViewBuilder func largerText(steps: Int = 2) -> some View {
        #if os(iOS)
        modifier(LargerText(steps: steps))
        #else
        self
        #endif
    }
}

#if os(iOS)
/// The size this modifier already set, so a sheet that takes its opener's
/// size isn't raised again.
private struct RaisedSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize? = nil
}

private extension EnvironmentValues {
    var raisedSize: DynamicTypeSize? {
        get { self[RaisedSizeKey.self] }
        set { self[RaisedSizeKey.self] = newValue }
    }
}

private struct LargerText: ViewModifier {
    let steps: Int
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.raisedSize) private var raised

    func body(content: Content) -> some View {
        let new = size == raised ? size : LargerTextSize.size(for: size, steps: steps)
        // Only a real raise is marked: `steps: 0` leaves the raise to a part.
        content.environment(\.raisedSize, new == size ? raised : new).dynamicTypeSize(new)
    }
}
#endif
