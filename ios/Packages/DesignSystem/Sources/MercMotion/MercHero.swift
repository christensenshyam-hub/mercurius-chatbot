import SwiftUI

/// Merc on a page of his own: he comes in once, inside the room the page
/// keeps for him, and then he is simply there. The page owns the motion, so
/// neither a redraw nor another layout brings him in again:
///
///     @State private var merc = MercMotion(isOffstage: true)
///     MercHero(merc, .greeting)
public struct MercHero: View {
    public enum Entrance: Sendable {
        /// Hello: he lands, meets the student's eyes and waves once.
        case greeting
        /// A lesson, unit or path is finished: he lands and opens his wings.
        case milestone
    }

    private let motion: MercMotion
    private let entrance: Entrance
    private let size: CGFloat
    private let hasGlow: Bool
    private let delay: TimeInterval
    #if os(iOS)
    @Environment(\.brandLook) private var look
    #endif

    /// `visible`: how tall he is, wing tips to soles. Without one he is as
    /// big as his part asks for. `after`: seconds until he comes, where the
    /// page itself is still coming in.
    public init(_ motion: MercMotion, _ entrance: Entrance, visible: CGFloat? = nil, hasGlow: Bool = false,
                after delay: TimeInterval = 0) {
        self.motion = motion
        self.entrance = entrance
        size = MercSpec.artHeight(visible: visible ?? MercSpec.size(entrance == .greeting ? .onboarding : .milestone).target)
        self.hasGlow = hasGlow
        self.delay = delay
    }

    public var body: some View {
        MercView(motion, size: size)
            .environment(\.mercHasFloor, hasGlow)
            .background { if hasGlow { glow } }
            .contentShape(Rectangle())
            .onTapGesture { if !motion.state.isOffstage { motion.send(.longPressed) } }
            .mercSkipsOnTouch(motion)
            .accessibilityHidden(true)
            .task {
                guard motion.state.isOffstage else { return }
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                // Gone meanwhile, or another layout of the page was first.
                guard !Task.isCancelled, motion.state.isOffstage else { return }
                motion.send(entrance == .greeting ? .onboardingShown : .milestoneReached)
            }
    }

    /// The light is there before he is. On white it is his shadow, which
    /// comes as he lands.
    @ViewBuilder private var glow: some View {
        #if os(iOS)
        MercGlow(height: size)
            .opacity(look == .white && motion.state.isOffstage ? 0 : 1)
            .animation(.easeOut(duration: 0.2).delay(motion.reduceMotion ? 0 : 0.3), value: motion.state.isOffstage)
        #else
        MercGlow(height: size)
        #endif
    }
}
