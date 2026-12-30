import SwiftUI
import Testing
@testable import DesignSystem

/// A row draws its own share of the hairline round its group.
@Suite("A form row's edge on white")
struct WhiteFormRowTests {
    private static let row = CGRect(x: 0, y: 0, width: 340, height: 52)

    /// Whether the line, as it is drawn, passes over a point of the row.
    private func draws(_ place: FormRowPlace, at x: CGFloat, _ y: CGFloat, in row: CGRect = row) -> Bool {
        FormRowEdge(place: place).path(in: row)
            .strokedPath(StrokeStyle(lineWidth: 1))
            .contains(CGPoint(x: x, y: y))
    }

    @Test("Every row has both sides", arguments: [FormRowPlace.only, .first, .middle, .last])
    func sides(place: FormRowPlace) {
        #expect(draws(place, at: 0.5, 26))
        #expect(draws(place, at: 339.5, 26))
    }

    @Test("Only the row that opens the group has a top, and only the one that closes it a bottom")
    func ends() {
        #expect(draws(.only, at: 170, 0.5) && draws(.only, at: 170, 51.5))
        #expect(draws(.first, at: 170, 0.5) && !draws(.first, at: 170, 51.5))
        #expect(!draws(.middle, at: 170, 0.5) && !draws(.middle, at: 170, 51.5))
        #expect(!draws(.last, at: 170, 0.5) && draws(.last, at: 170, 51.5))
    }

    @Test("Where two rows meet, the sides are straight to the end of each",
          arguments: [CGFloat(44), 52, 160])
    func joins(height: CGFloat) {
        let row = CGRect(x: 0, y: 0, width: 340, height: height)
        #expect(draws(.first, at: 0.5, height - 0.25, in: row))
        #expect(draws(.middle, at: 0.5, 0.25, in: row) && draws(.middle, at: 0.5, height - 0.25, in: row))
        #expect(draws(.last, at: 0.5, 0.25, in: row))
    }

    @Test("The corner is round, and nothing is drawn in it")
    func corners() {
        for place in [FormRowPlace.only, .first] { #expect(!draws(place, at: 1, 1)) }
        for place in [FormRowPlace.only, .last] { #expect(!draws(place, at: 1, 51)) }
    }

    @Test("The place follows from the number of rows")
    func places() {
        #expect(FormRowPlace(0, of: 1) == .only)
        #expect([0, 1].map { FormRowPlace($0, of: 2) } == [.first, .last])
        #expect([0, 1, 2, 3].map { FormRowPlace($0, of: 4) } == [.first, .middle, .middle, .last])
    }
}
