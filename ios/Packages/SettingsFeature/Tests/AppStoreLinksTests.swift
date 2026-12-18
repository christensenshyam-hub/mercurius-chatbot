import Foundation
import Testing
@testable import SettingsFeature

@Suite("AppStoreLinks")
struct AppStoreLinksTests {
    @Test("the listing is the one the site's /get redirect points at")
    func listing() {
        #expect(AppStoreLinks.appId == "6773192313")
        #expect(AppStoreLinks.listing.absoluteString == "https://apps.apple.com/app/id6773192313")
    }

    @Test("Rate opens the listing's write-a-review page")
    func writeReview() throws {
        let url = AppStoreLinks.writeReview
        #expect(url.host == "apps.apple.com")
        #expect(url.path == "/app/id6773192313")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items == [URLQueryItem(name: "action", value: "write-review")])
    }

    @Test("the rows' copy is short and plain")
    func copy() {
        #expect(AppStoreLinks.shareRowTitle == "Share Mercurius")
        #expect(AppStoreLinks.rateRowTitle == "Rate Mercurius")
        #expect(AppStoreLinks.shareMessage.count <= 60)
    }

    @Test("the share message reads on either side of the link (Copy puts the link first)")
    func shareMessageStandsAlone() {
        #expect(!AppStoreLinks.shareMessage.hasSuffix(":"))
        #expect(AppStoreLinks.shareMessage.hasSuffix("."))
    }
}
