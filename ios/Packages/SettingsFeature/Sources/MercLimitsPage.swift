import SwiftUI
import DesignSystem

/// Settings → About → "What Merc can't do": the same rows as the card under
/// the first answer.
struct MercLimitsPage: View {
    var body: some View {
        ScrollView {
            MercLimitsCard()
                .padding(BrandSpacing.lg)
                .frame(maxWidth: .infinity)
        }
        .background(BrandColor.background)
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle(MercLimits.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
