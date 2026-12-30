import SwiftUI
import DesignSystem
import PersistenceKit

/// The quiet Progress card for the Progress hub — character-free: Level, a flat
/// progress bar toward the next level, total XP, and a plain streak line. No
/// mascot, emblem, or voice. The engagement engine (XP/level/streak) is
/// unchanged; this is purely how it's presented.
///
/// Renders nothing unless the store is `enabled`, so it's invisible in the
/// default build. Shows engagement Level only — never a competency rank.
public struct ProgressCard: View {
    private let store: GamificationStore
    private let showsStreak: Bool
    @Environment(\.brandLook) private var look

    public init(store: GamificationStore, showsStreak: Bool = true) {
        self.store = store
        self.showsStreak = showsStreak
    }

    public var body: some View {
        if store.enabled {
            VStack(alignment: .leading, spacing: BrandSpacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Level \(store.level)")
                        .font(BrandFont.subheading)
                        .foregroundStyle(BrandColor.text)
                    Spacer()
                    if showsStreak {
                        Text("\(store.streak)-day streak")
                            .font(BrandFont.caption)
                            .foregroundStyle(BrandColor.textSecondary)
                    }
                }
                progressBar
                HStack {
                    Text("\(store.xp) XP")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.text)
                    Spacer()
                    Text("next: level \(store.level + 1)")
                        .font(BrandFont.caption)
                        .foregroundStyle(BrandColor.textSecondary)
                }
            }
            .modifier(ProgressSurface())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Level \(store.level), \(store.xp) XP\(showsStreak ? ", \(store.streak) day streak" : "").")
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if look == .white {
                    Capsule().fill(BrandColor.accentSoft)
                        .overlay(Capsule().strokeBorder(BrandColor.border, lineWidth: 1))
                } else {
                    Capsule().fill(BrandColor.surface)
                }
                Capsule()
                    .fill(BrandColor.accent)
                    .frame(width: max(6, geo.size.width * min(1, max(0, store.levelProgress))))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// The hub's card round the XP numbers: a hairline on white.
struct ProgressSurface: ViewModifier {
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content.padding(BrandSpacing.lg).hairlineCard()
        } else {
            content
                .padding(BrandSpacing.lg)
                .background(BrandColor.surfaceElevated, in: RoundedRectangle(cornerRadius: BrandRadius.lg))
                .overlay(
                    RoundedRectangle(cornerRadius: BrandRadius.lg)
                        .strokeBorder(BrandColor.border.opacity(0.6), lineWidth: 1)
                )
        }
    }
}

#if DEBUG
#Preview("Progress card") {
    ProgressCard(store: .preview())
        .padding()
        .background(BrandColor.background)
}
#endif
