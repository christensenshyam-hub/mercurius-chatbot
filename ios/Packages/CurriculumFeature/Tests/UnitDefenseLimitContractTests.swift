import Foundation
import Testing
@testable import CurriculumFeature

/// lib/schemas.js, when the package is built inside the repo (CI and local).
private let schemasSource: String? = {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // …/CurriculumFeature/Tests
        .deletingLastPathComponent()   // …/Packages/CurriculumFeature
        .deletingLastPathComponent()   // …/ios/Packages
        .deletingLastPathComponent()   // …/ios
        .deletingLastPathComponent()   // the repo root
    return try? String(contentsOf: repoRoot.appendingPathComponent("lib/schemas.js"), encoding: .utf8)
}()

@Suite("Unit-test defense: contract with lib/schemas.js", .enabled(if: schemasSource != nil))
struct UnitDefenseLimitContractTests {

    @Test("The client's answer limit is the server's UnitTestGradeRequest.answer max")
    func answerLimitMatchesServer() throws {
        let source = try #require(schemasSource)
        let start = try #require(source.range(of: "const UnitTestGradeRequest = z.object({"))
        let end = try #require(source.range(of: "});", range: start.upperBound..<source.endIndex))
        let block = String(source[start.upperBound..<end.lowerBound])
        let regex = try NSRegularExpression(pattern: #"answer:\s*z\.string\(\)[^\n]*\.max\((\d+)\)"#)
        let match = try #require(regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)))
        let limit = try #require(Range(match.range(at: 1), in: block).flatMap { Int(block[$0]) })
        #expect(limit == UnitTestViewModel.defenseAnswerLimit)
    }
}
