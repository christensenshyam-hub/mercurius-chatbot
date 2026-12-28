import SwiftUI

/// DRAFT wording for the help shown in and around a chat, in one place for
/// the adult and lawyer review.
public enum CrisisCardCopy {
    public static let heading = "People who can help right now"
    public static let trustedAdult = "Please tell a trusted adult too, like a parent or school counselor."
    /// Said once by VoiceOver when the card arrives.
    public static let announcement =
        "Merc replied. Help is under the reply: call or text 9 8 8, or text HOME to 7 4 1 7 4 1."
    /// One quiet line where the whole card would be too much.
    public static let line =
        "If you're thinking about hurting yourself, or someone is hurting you, call or text 988, or text HOME to 741741. "
        + "In immediate danger, call 911."
}

/// The resources under a chat reply the server read as a crisis, and at the
/// top of the stop screen when a student in crisis also said they are under
/// 13. The same links as `CrisisSupportView`; no close button, no retry, no
/// question, nothing that moves.
public struct CrisisResourcesCard: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.md) {
            Text(CrisisCardCopy.heading)
                .font(BrandFont.bodyEmphasized)
                .foregroundStyle(HelpColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("crisis.card")
            #if os(macOS)
            MacCrisisNumbers()
            #else
            CrisisResourceLinks()
            #endif
            Text(CrisisCardCopy.trustedAdult)
                .font(BrandFont.body)
                .foregroundStyle(HelpColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        // Help looks the same in every mode (`HelpColor`), and beside any
        // helper.
        .brandTheme(.merc)
        .brandHelper(nil)
    }
}

/// `CrisisCardCopy.line` with its numbers as links, for a screen that has
/// nothing else to tap.
public struct CrisisHelpLine: View {
    public init() {}

    static let linked: AttributedString = {
        var text = AttributedString(CrisisCardCopy.line)
        for (words, url) in [("call or text 988", CrisisResources.call988),
                             ("text HOME to 741741", CrisisResources.textHomeTo741741),
                             ("call 911", CrisisResources.call911)] {
            if let range = text.range(of: words) { text[range].link = url }
        }
        return text
    }()

    public var body: some View {
        Text(Self.linked)
            .font(BrandFont.body)
            .foregroundStyle(BrandColor.textSecondary)
            .tint(BrandColor.accentText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420, alignment: .leading)
            .accessibilityIdentifier("crisis.line")
    }
}
