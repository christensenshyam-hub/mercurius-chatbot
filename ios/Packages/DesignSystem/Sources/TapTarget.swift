import SwiftUI

public extension View {
    /// Inside a button's label: at least 44 x 44 pt, all of it tappable,
    /// however small the drawing. (A frame around the button only makes room;
    /// the hit area stays the label's.)
    func tapTarget() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}
