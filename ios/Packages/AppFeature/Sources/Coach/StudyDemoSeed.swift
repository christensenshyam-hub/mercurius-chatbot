#if DEBUG && os(iOS)
import Foundation
import PersistenceKit

/// `-UITests YES -SeedStudyDemo` (UI tests and screenshots): a saved bank
/// with a few weeks of invented practice, so Progress has something to show.
/// One topic is there twice, once typed and once filed from a card.
enum StudyDemoSeed {
    static let argument = "-SeedStudyDemo"

    static func bank(now: Date = Date(), calendar: Calendar = .current) -> StudyBankData {
        var data = StudyBankData()
        func add(_ subject: String, _ topic: String, _ name: String, _ answers: [(daysAgo: Int, right: Bool)]) {
            let start = calendar.date(byAdding: .day, value: -(answers.map(\.daysAgo).max() ?? 0), to: now) ?? now
            let skill = StudySkill(subject: subject, topic: topic, skill: name, objective: "", createdAt: start)
            data.skills.append(skill)
            for (index, answer) in answers.enumerated() {
                let at = calendar.date(byAdding: .day, value: -answer.daysAgo, to: now)?
                    .addingTimeInterval(TimeInterval(index - 10)) ?? now
                let id = "demo-\(data.items.count)"
                data.items.append(StudyItem(id: id, skillId: skill.id, question: "Demo", responseType: "numeric",
                                            choices: [], unit: nil, itemToken: "demo", origin: "practice", createdAt: at))
                data.recordAttempt(StudyAttempt(itemId: id, skillId: skill.id, submissionId: id, at: at,
                                                correct: answer.right, isFirst: true, serverEligible: true,
                                                origin: "practice"))
            }
        }
        add("Math", "Derivatives", "Chain rule", [(12, true), (10, true), (1, true)])
        add("chain rule", "", "", [(0, false)])
        add("Math", "Derivatives", "Product rule", [(1, true), (0, true)])
        add("Chemistry", "Stoichiometry", "Limiting reactants", [(9, true), (7, true), (6, false)])
        add("Biology", "Genetics", "Punnett squares", [])
        return data
    }
}
#endif
