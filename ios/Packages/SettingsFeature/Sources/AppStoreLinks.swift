import Foundation

/// Mercurius on the App Store, for Settings' "Share Mercurius" and "Rate
/// Mercurius" rows. The id is the one the site's `/get` redirect points at
/// (marketing/_redirects, docs/APP_STORE_LISTING.md); the iPhone and Mac apps
/// are one universal purchase, so it's the same listing on both.
public enum AppStoreLinks {
    /// The App Store id of the Mercurius listing.
    public static let appId = "6773192313"

    /// The listing: what "Share Mercurius" sends.
    public static let listing = URL(string: "https://apps.apple.com/app/id\(appId)")!

    /// Opens the App Store's write-a-review page for Mercurius.
    public static let writeReview = URL(string: "https://apps.apple.com/app/id\(appId)?action=write-review")!

    /// The share sheet's preview title.
    public static let shareTitle = "Mercurius"

    /// The words sent alongside the link. Plain, no claims. A whole
    /// sentence, not a lead-in ending in ":": the share sheet's Copy puts
    /// the link first and this text after it, so it has to read on either
    /// side of the link.
    public static let shareMessage = "Mercurius is an AI literacy tutor. Try it on the App Store."

    // MARK: - Row copy (iPhone and Mac)

    public static let shareRowTitle = "Share Mercurius"
    public static let rateRowTitle = "Rate Mercurius"
}
