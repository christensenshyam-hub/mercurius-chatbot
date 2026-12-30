import SwiftUI
import ChatFeature
import DesignSystem

/// The two-screen flow's second screen: Merc, what he's for, the three things
/// a student agrees to, the policy, and one button that is the agreement.
/// "Agree and continue" is always on screen; the rows scroll above it only
/// where they can't fit (large text).
struct WelcomeStep: View {
    /// `IdentityCopy.welcome`. Nil: `R2Flag.identityCopy` is off.
    var lead: IdentityCopy.Lead?
    var mentionsUsage = false
    /// Agreed, and waiting (at most 1.5 s) to land on Ask.
    var isWaiting = false
    let onAgree: () -> Void
    let onNotNow: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(macOS)
    @NightSettings private var night
    #else
    @State private var merc = MercMotion(isOffstage: true)
    #endif

    /// How much room the top takes. The roomiest one that leaves all three
    /// rows and the link on screen is used; if none does, they scroll.
    private enum Hero {
        case full, short, beside

        /// How tall Merc is. A small phone keeps the agreement on the screen
        /// instead of him, so there he is smaller than on Meet Merc.
        var visible: CGFloat {
            switch self {
            case .full: return MercSpec.size(.onboarding).target
            case .short: return 96
            case .beside: return 72
            }
        }
    }

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }
    @ScaledMetric(relativeTo: .body) private var edgeFadeHeight: CGFloat = 40

    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .vertical) {
            VStack(spacing: BrandSpacing.lg) {
                page(.full)
                GatePinnedCTA { buttons }
            }
            pinned
        }
        #else
        pinned
        #endif
    }

    private var pinned: some View {
        VStack(spacing: BrandSpacing.sm) {
            ViewThatFits(in: .vertical) {
                #if !os(macOS)
                // Larger words win over a larger Merc, wherever the whole
                // agreement still fits. An iPhone SE keeps its size.
                page(.full).largerText(steps: 1)
                page(.short).largerText(steps: 1)
                if !isLarge { page(.beside).largerText(steps: 1) }
                #endif
                page(.full)
                page(.short)
                if !isLarge { page(.beside) }
                ScrollView { page(isLarge ? .short : .beside) }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom, spacing: 0) { GateEdgeFade(height: edgeFadeHeight) }
                    .scrollIndicatorsFlash(onAppear: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            GatePinnedCTA { buttons }
        }
    }

    // MARK: - Pieces

    private func page(_ hero: Hero) -> some View {
        VStack(spacing: hero == .beside ? BrandSpacing.sm : BrandSpacing.lg) {
            top(hero)
                // Beside Merc, the words start where the rows do.
                .frame(maxWidth: hero == .beside ? 480 : .infinity)
                .padding(.horizontal, BrandSpacing.xl)
            agreement
        }
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func top(_ hero: Hero) -> some View {
        switch hero {
        case .full, .short:
            VStack(spacing: BrandSpacing.sm) {
                mercHero(hero)
                words(centered: true, detail: hero == .full)
            }
        case .beside:
            HStack(spacing: BrandSpacing.md) {
                mercHero(hero)
                words(centered: false, detail: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func mercHero(_ hero: Hero) -> some View {
        #if os(macOS)
        NightMercLamp(.idle, size: 88, antics: !night.reduceMotion)
            .accessibilityHidden(true)
        #else
        MercHero(merc, .greeting, visible: hero.visible, hasGlow: true)
        #endif
    }

    private func words(centered: Bool, detail: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: BrandSpacing.xs) {
            Text(GateDraftCopy.welcomeTitle)
                #if os(macOS)
                .nightFont(.display)
                #else
                .font(BrandFont.title)
                #endif
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboarding.welcome")
            Text(lead?.title ?? GateDraftCopy.welcomeLine)
                #if os(macOS)
                .nightFont(.headline)
                #else
                .font(BrandFont.bodyEmphasized)
                #endif
                .foregroundStyle(BrandColor.text)
            if let lead, detail {
                Text(lead.detail)
                    #if os(macOS)
                    .nightFont(.body)
                    #else
                    .font(.subheadline)
                    #endif
                    .foregroundStyle(BrandColor.textSecondary)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var agreement: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.sm) {
            Text(GateDraftCopy.welcomeLead)
                #if os(macOS)
                .nightFont(.headline)
                #else
                .font(.subheadline.weight(.semibold))
                #endif
                .foregroundStyle(BrandColor.text)
                .accessibilityAddTraits(.isHeader)
            ForEach(GateDraftCopy.welcomeRows(mentionsUsage: mentionsUsage), id: \.symbol) { row in
                HStack(alignment: .top, spacing: BrandSpacing.sm) {
                    // At accessibility sizes the words need the width.
                    if !isLarge {
                        Image(systemName: row.symbol)
                            .foregroundStyle(BrandColor.accentText)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                    }
                    Text(row.text)
                        .foregroundStyle(BrandColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                #if os(macOS)
                .nightFont(.body)
                #else
                .font(.subheadline)
                #endif
            }
            if let url = URL(string: "https://trymercurius.com/privacy") {
                Link("Read the privacy policy", destination: url)
                    #if os(macOS)
                    .nightFont(.headline)
                    .macPointingHand()
                    #else
                    .font(.subheadline.weight(.semibold))
                    #endif
                    .foregroundStyle(BrandColor.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("onboarding.policy")
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
        .padding(.horizontal, BrandSpacing.xl)
    }

    @ViewBuilder
    private var buttons: some View {
        DuoButton("Agree and continue", style: .primary, action: onAgree)
            .macDefaultAction()
            .disabled(isWaiting)
            .accessibilityValue(isWaiting ? Text("Opening") : Text(""))
            .accessibilityIdentifier("onboarding.agree")
        #if os(macOS)
        NightTextButton("Not now", color: Night.ink2, action: onNotNow)
            .disabled(isWaiting)
            .accessibilityIdentifier("onboarding.notNow")
        #else
        Button(action: onNotNow) {
            Text("Not now")
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(BrandColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWaiting)
        .accessibilityIdentifier("onboarding.notNow")
        #endif
    }
}
