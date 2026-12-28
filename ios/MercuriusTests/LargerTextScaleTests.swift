import XCTest
import DesignSystem
import SwiftUI
import UIKit

/// `largerText()` on iOS, where Dynamic Type applies (the SPM tests run on
/// macOS): small text reaches 17 pt at the default setting, and a screen that
/// takes its opener's size isn't raised twice.
@MainActor
final class LargerTextScaleTests: XCTestCase {

    private func height(_ view: some View, at size: DynamicTypeSize = .large) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 1000)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
    }

    private let caption = Text("Hi").font(BrandFont.caption)
    private let body = Text("Hi").font(BrandFont.body)

    func testACaptionReachesOrdinaryBodySize() {
        XCTAssertGreaterThan(height(body), height(caption), "Captions are smaller without it")
        XCTAssertEqual(height(caption.largerText()), height(body), accuracy: 0.5)
        XCTAssertEqual(height(body.largerText()), height(body, at: .xxLarge), accuracy: 0.1)
        XCTAssertEqual(height(body.largerText(steps: 1)), height(body, at: .xLarge), accuracy: 0.1)
    }

    func testASheetInsideARaisedScreenIsRaisedOnce() {
        XCTAssertEqual(height(caption.largerText().largerText()), height(caption.largerText()), accuracy: 0.1)
    }

    func testAPartOfAScreenThatKeepsItsSizeCanStillBeRaised() {
        XCTAssertEqual(height(caption.largerText(steps: 1).largerText(steps: 0)),
                       height(caption.largerText(steps: 1)), accuracy: 0.1)
        XCTAssertGreaterThan(height(body.largerText(steps: 1).largerText(steps: 0)), height(body))
    }

    func testAccessibilitySizesAreLeftAlone() {
        XCTAssertEqual(height(body.largerText(), at: .accessibility3), height(body, at: .accessibility3), accuracy: 0.1)
    }
}
