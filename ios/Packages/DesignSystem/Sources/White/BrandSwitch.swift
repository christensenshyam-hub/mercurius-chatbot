import SwiftUI
#if os(iOS)
import UIKit
#endif

public extension View {
    /// For every `Toggle` of the iPhone app. On white a system switch that is
    /// off is 1.7:1 on the page with no edge, so it gets a line round it. It
    /// is still the system's switch: its look, drag, label and VoiceOver are
    /// Apple's, and the row is laid out as before. In the night look and on
    /// the Mac it changes nothing.
    @ViewBuilder func brandSwitch() -> some View {
        #if os(iOS)
        toggleStyle(BrandSwitchStyle())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct BrandSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .background(alignment: .trailing) { BrandSwitchEdge(isOn: configuration.isOn) }
    }
}

/// A line a point round the track, behind the switch, so that the knob passes
/// over it. It goes half a point under the track too, or the page shows
/// between them at the rounded ends. The shape is UIKit's own (a longer switch since iOS 26), and so is
/// the bit the track reaches past its place in the row.
private struct BrandSwitchEdge: View {
    let isOn: Bool
    @Environment(\.brandLook) private var look
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let track: (size: CGSize, insets: UIEdgeInsets) = {
        let model = UISwitch()
        return (model.bounds.size, model.alignmentRectInsets)
    }()

    var body: some View {
        if look == .white {
            let overhang = direction == .leftToRight ? Self.track.insets.right : Self.track.insets.left
            Capsule()
                .strokeBorder(BrandColor.controlEdge, lineWidth: 1.5)
                .frame(width: Self.track.size.width + 2, height: Self.track.size.height + 2)
                .offset(x: overhang + 1)
                // On, the accent's fill is its edge.
                .opacity(isOn ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: Motion.Duration.fast), value: isOn)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
#endif
