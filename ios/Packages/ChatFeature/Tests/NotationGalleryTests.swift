#if DEBUG
import Testing
import Foundation
@testable import ChatFeature

@Test("The debug gallery shows the contract's own strings")
func notationGalleryStrings() throws {
    struct Fixture: Decodable {
        struct Entry: Decodable { let raw: String }
        let strings: [Entry]
    }
    var repo = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { repo.deleteLastPathComponent() }
    let data = try Data(contentsOf: repo.appendingPathComponent("tests/fixtures/notation/strings.json"))
    let fixture = try JSONDecoder().decode(Fixture.self, from: data)
    #expect(NotationGalleryStrings.raw == fixture.strings.map(\.raw))
}
#endif
