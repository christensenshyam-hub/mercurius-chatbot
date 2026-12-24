import XCTest

/// Merc's motion, in the DEBUG gallery (`-MercGallery YES`), read through the
/// hidden element `-MercMotionProbe YES` adds. No network: the gallery stands
/// in for the whole app.
final class MercGalleryUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-UITests", "YES",
            "-UseLocalServer", "YES",
            "-MercGallery", "YES",
            "-MercMotionProbe", "YES",
        ] + extra
        app.launch()
        return app
    }

    @MainActor
    private func probe(_ id: String, _ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: id).firstMatch.value as? String ?? ""
    }

    /// Slowed twenty times, so the tap certainly lands mid-delivery.
    @MainActor
    func testAnOptionTappedDuringSpecialDeliveryRegisters() {
        let app = launch(["-MercGalleryPlay", "delivery", "-MercTimeScale", "0.05"])
        let option = app.buttons["merc.gallery.option.Moles"]
        XCTAssertTrue(option.waitForExistence(timeout: 30), "the card never arrived")
        XCTAssertTrue(option.isHittable)
        option.tap()
        let registered = app.descendants(matching: .any)["merc.gallery.card.Moles"]
        XCTAssertTrue(registered.waitForExistence(timeout: 3), "the tap didn't register")
        XCTAssertTrue(probe("merc.motion.now", app).hasSuffix("/specialDelivery"),
                      "the delivery was already over: \(probe("merc.motion.now", app))")
    }

    @MainActor
    func testReduceMotionNeverPlaysAFullVariant() {
        let app = launch(["-MercReduceMotion", "YES", "-MercGalleryAutoplay", "YES", "-MercTimeScale", "6"])
        let done = app.staticTexts["all moves played"]
        XCTAssertTrue(done.waitForExistence(timeout: 60), "autoplay never finished")
        let log = probe("merc.motion.log", app).split(separator: ",").map(String.init)
        XCTAssertTrue(log.allSatisfy { $0.hasSuffix(":reduced") }, "not reduced: \(log)")
        for move in ["dash", "thinking", "writing", "specialDelivery", "peek", "wingFlare", "nod", "headTilt",
                     "tangledScroll", "knotPull", "handsBehindBack", "stepAside", "checking", "seal",
                     "perch", "hopDown", "laurelFlight", "weekWreath", "sideBySide", "flyIn", "leanIn", "loop"] {
            XCTAssertTrue(log.contains("\(move):reduced"), "\(move) never played: \(log)")
        }
    }
}
