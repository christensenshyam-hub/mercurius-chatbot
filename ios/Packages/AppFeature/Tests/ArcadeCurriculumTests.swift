import Arcade
import CurriculumFeature
import Testing

@Suite("The Arcade in the curriculum")
struct ArcadeCurriculumTests {
    @Test("Each game belongs to a lesson of its own that exists, and practises its objective")
    func lessons() throws {
        let lessons = MercuriusCurriculum.units.flatMap(\.lessons)
        #expect(Set(ArcadeGame.allCases.map(\.lessonID)).count == ArcadeGame.allCases.count)
        // The words that make each pairing right, from the lesson itself.
        let because: [ArcadeGame: String] = [
            .tokenRush: "next-token prediction", .catchMerc: "hallucination", .battleMerc: "Unit 1",
            .biasBuster: "bias", .promptBuilder: "framing", .ethicsAdventure: "consent",
            .factDetective: "fact", .privacyPatrol: "privacy",
        ]
        for game in ArcadeGame.allCases {
            let lesson = try #require(lessons.first { $0.id == game.lessonID }, "\(game): \(game.lessonID)")
            let word = try #require(because[game])
            #expect("\(lesson.title) \(lesson.objective)".localizedCaseInsensitiveContains(word), "\(game): \(lesson.title)")
        }
    }
}
