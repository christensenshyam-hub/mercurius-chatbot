import Testing
@testable import CurriculumFeature

// NOTE: deliberately no `import Foundation` — it exports a `Unit` type that
// collides with CurriculumFeature.Unit.

// The authored unit checks (`MercuriusCurriculum.unitTests`) must test the
// lesson, not test-taking tricks. Options are shuffled at runtime, which
// removed position bias, but a correct option that is always the longest
// still gives the answer away: "pick the longest" used to pass every unit.

/// Options a strategy would pick: the longest by character count, ties
/// going to the first one authored.
private func longestIndex(_ options: [String]) -> Int {
    var best = 0
    for (index, option) in options.enumerated() where option.count > options[best].count {
        best = index
    }
    return best
}

/// The correct option is strictly longer than every distractor.
private func correctIsUniqueLongest(_ question: UnitTestQuestion) -> Bool {
    let correct = question.options[question.answerIndex].count
    for (index, option) in question.options.enumerated() where index != question.answerIndex {
        if option.count >= correct { return false }
    }
    return true
}

/// Every 4-digit run in `text` (not part of a longer number).
private func fourDigitNumbers(in text: String) -> [Int] {
    var found: [Int] = []
    var run = ""
    for character in text + " " {
        if character.isASCII, character.isNumber {
            run.append(character)
        } else {
            if run.count == 4, let value = Int(run) { found.append(value) }
            run = ""
        }
    }
    return found
}

private var allQuestions: [UnitTestQuestion] {
    MercuriusCurriculum.unitTests.flatMap(\.questions)
}

@Suite("Unit test content quality")
@MainActor
struct UnitTestContentQualityTests {

    /// How many right answers the quiz screen needs to pass `test`.
    private func correctNeeded(for test: UnitTest) throws -> Int {
        let unit = try #require(MercuriusCurriculum.units.first { $0.id == test.unitId })
        let model = UnitTestViewModel(unit: unit, test: test, shuffleSeed: 1) { _ in
            .init(grade: "A", pass: true, feedback: "ok")
        }
        return model.mcqCorrectNeeded
    }

    @Test("Always picking the longest option fails every unit's quiz")
    func longestOptionStrategyFails() throws {
        #expect(MercuriusCurriculum.unitTests.count == MercuriusCurriculum.units.count)
        for test in MercuriusCurriculum.unitTests {
            let needed = try correctNeeded(for: test)
            let score = test.questions.filter { longestIndex($0.options) == $0.answerIndex }.count
            #expect(score < needed, "\(test.unitId): 'pick the longest' scores \(score) of \(test.questions.count); passing needs \(needed)")
        }
    }

    @Test("No 'pick the k-th longest' strategy passes a unit's quiz")
    func noLengthRankStrategyPasses() throws {
        // Trimming every answer could just move the tell (e.g. 'always pick
        // the second longest'), so check each length rank, not only the top.
        for test in MercuriusCurriculum.unitTests {
            let needed = try correctNeeded(for: test)
            for rank in 0..<4 {
                var score = 0
                for question in test.questions {
                    let byLength = question.options.indices.sorted { lhs, rhs in
                        let l = question.options[lhs].count
                        let r = question.options[rhs].count
                        return l != r ? l > r : lhs < rhs
                    }
                    if byLength[rank] == question.answerIndex { score += 1 }
                }
                #expect(score < needed, "\(test.unitId): picking length rank \(rank + 1) scores \(score) of \(test.questions.count)")
            }
        }
    }

    @Test("The correct option is the unique longest in at most 40% of questions")
    func correctRarelyUniqueLongest() {
        let questions = allQuestions
        let longest = questions.filter(correctIsUniqueLongest).map(\.id)
        // 40% of the bank, rounded down.
        let limit = questions.count * 2 / 5
        #expect(longest.count <= limit, "correct option is the unique longest in \(longest.count) of \(questions.count): \(longest)")
    }

    @Test("Every distractor is at least 60% as long as the correct option")
    func distractorsAreNotStubs() {
        for question in allQuestions {
            let correct = question.options[question.answerIndex].count
            for (index, option) in question.options.enumerated() where index != question.answerIndex {
                // option.count / correct >= 0.6, kept in integers.
                let longEnough = option.count * 5 >= correct * 3
                #expect(longEnough, "\(question.id): '\(option)' is \(option.count) chars vs the answer's \(correct)")
            }
        }
    }

    @Test("No question text names a current-era year that will read stale")
    func noCurrentEraYears() {
        // Years a question may state because the server's lesson guide
        // (CURRICULUM_PROMPT) gives them as a dated historical fact, e.g.
        // "OpenAI has added them [Content Credentials] since 2024". None are
        // used today; add one here only with the guide line it rests on.
        let historicalAllowList: Set<Int> = []
        for question in allQuestions {
            let texts = [question.q, question.explanation] + question.options
            for text in texts {
                for year in fourDigitNumbers(in: text) where (2024...2029).contains(year) {
                    #expect(historicalAllowList.contains(year), "\(question.id) says '\(year)': '\(text)'")
                }
            }
        }
    }

    @Test("Every question has four distinct options and a valid answer")
    func wellFormed() {
        let ids = allQuestions.map(\.id)
        #expect(Set(ids).count == ids.count)
        for question in allQuestions {
            #expect(question.options.count == 4, "\(question.id) has \(question.options.count) options")
            #expect(question.isWellFormed, "\(question.id) answer '\(question.answer)' names no option")
            #expect(Set(question.options).count == question.options.count, "\(question.id) repeats an option")
        }
    }

    @Test("No option leans on the other options")
    func noMetaOptions() {
        let banned = ["all of the above", "none of the above", "both a", "both b", "both of these", "option a", "option b"]
        for question in allQuestions {
            for option in question.options {
                let lower = option.lowercased()
                for phrase in banned {
                    #expect(!lower.contains(phrase), "\(question.id): '\(option)'")
                }
            }
        }
    }
}
