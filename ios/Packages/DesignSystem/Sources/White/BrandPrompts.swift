import SwiftUI

public extension View {
    /// For every alert and confirmation dialog: attach it inside.
    ///
    ///     .brandPrompts { $0.alert("Delete my data?", isPresented: $asks) { … } }
    ///
    /// SwiftUI writes a prompt's buttons in the tint where it is attached, on
    /// the system's grey. On white the host's accent is under 4.5:1 there, so
    /// they take the page's text colour. The page in front of them keeps the
    /// accent, and Delete keeps Apple's red. (A `UIAlertController` tint can't
    /// do this: SwiftUI sets each button's colour itself.) In the night look
    /// and on the Mac it changes nothing.
    func brandPrompts<Prompting: View>(
        @ViewBuilder _ attach: (ModifiedContent<Self, BrandPromptPage>) -> Prompting
    ) -> some View {
        #if os(iOS)
        attach(modifier(BrandPromptPage())).modifier(BrandPromptInk())
        #else
        attach(modifier(BrandPromptPage()))
        #endif
    }
}

#if os(iOS)
/// The page a prompt is attached to: on white it takes the interface tint,
/// so the prompt's ink doesn't reach it. A full-screen lesson sets no tint of
/// its own, so it gets the host's accent here.
public struct BrandPromptPage: ViewModifier {
    @Environment(\.brandLook) private var look

    public func body(content: Content) -> some View {
        if look == .white { content.tint(BrandAppearance.tint) } else { content }
    }
}

/// The prompt's buttons.
private struct BrandPromptInk: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white { content.tint(BrandColor.text) } else { content }
    }
}
#else
public typealias BrandPromptPage = EmptyModifier
#endif
