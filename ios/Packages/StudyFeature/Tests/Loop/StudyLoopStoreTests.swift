import Foundation
import Testing
@testable import StudyFeature
import ChatFeature
import NetworkingKit
import PersistenceKit

@MainActor
private func loopStore(_ defaults: UserDefaults, on day: Int, isOn: Bool = true) -> StudyLoopStore {
    let store = StudyLoopStore(defaults: defaults, isOn: isOn)
    store.now = { at(day) }
    store.calendar = { chicago }
    return store
}

private func suite() -> UserDefaults { UserDefaults(suiteName: "studyloop.\(UUID().uuidString)")! }

/// The learning loop's store and the bank that feeds it (section 8 items 3,
/// 4 and 6).
@Suite("Study loop store")
@MainActor
struct StudyLoopStoreTests {
    @Test("Days, achievements and the goal survive a relaunch; only a clear takes a day away")
    func persists() {
        let defaults = suite()
        let first = loopStore(defaults, on: 2)
        #expect(first.goal == 3)
        first.record(LoopBank.history(parse("1+ 2-")).bank.data)
        first.setGoal(5)
        #expect(first.week.count == 2)
        #expect(first.earned.map(\.kind) == [.reviewDone, .ownAnswer], "newest first")

        let relaunched = loopStore(defaults, on: 2)
        #expect(relaunched.week == first.week)
        #expect(relaunched.earned == first.earned)
        #expect(relaunched.goal == 5)
        // The topics were removed: the days stay.
        relaunched.record(StudyBankData())
        #expect(relaunched.week.count == 2)
    }

    @Test("\"Review done\" goes by the test's days: an early problem is extra practice")
    func reviewDoneWithATest() {
        let early = LoopBank.history(parse("0+ 3+")).bank.data
        let store = loopStore(suite(), on: 3)
        store.tests = [SubjectTest(subject: "Math", testDay: dayZero.adding(30), setOn: dayZero)]
        store.record(early)
        #expect(store.earned.map(\.kind) == [.ownAnswer])
        store.now = { at(5) }
        store.record(LoopBank.history(parse("0+ 3+ 5+")).bank.data)
        #expect(store.earned.map(\.kind) == [.reviewDone, .ownAnswer])
        let undated = loopStore(suite(), on: 3)
        undated.record(early)
        #expect(undated.earned.count == 2, "with no date the review was due on day 2")
    }

    @Test("A new week starts at the goal alone, with no word about the last one")
    func newWeek() {
        let store = loopStore(suite(), on: 2)
        store.record(LoopBank.history(parse("1+ 2-")).bank.data)
        store.now = { at(7) }
        #expect(store.week.count == 0)
        #expect(store.week.line == "Your goal this week is 3 study days.")
    }

    @Test("Clear keeps the goal and can be put back; Delete my data takes the goal too")
    func clearing() {
        let defaults = suite()
        let store = loopStore(defaults, on: 2)
        store.setGoal(4)
        store.record(LoopBank.history(parse("1+ 2-")).bank.data)
        let before = store.week
        let kept = store.clear()
        #expect(store.isEmpty)
        #expect(store.goal == 4)
        store.restore(kept)
        #expect(store.week == before)
        store.eraseAll()
        #expect(store.isEmpty)
        #expect(store.goal == 3)
        #expect(StudyLoopStore.allKeys.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test("Both flags off: nothing is counted, and a clear still empties what an earlier run kept")
    func off() {
        let defaults = suite()
        loopStore(defaults, on: 2).record(LoopBank.history(parse("1+")).bank.data)
        let store = loopStore(defaults, on: 2, isOn: false)
        #expect(store.week.count == 1)
        store.record(LoopBank.history(parse("1+ 2+")).bank.data)
        #expect(store.week.count == 1)
        store.clear()
        #expect(loopStore(defaults, on: 2).isEmpty)
    }

    // MARK: With the bank

    private func bank(_ loop: StudyLoopStore, store: StudyBankStore? = nil) -> StudyBankModel {
        StudyBankModel(store: store ?? InMemoryStudyBankStore(), preferences: StudyPreferences(defaults: suite()), loop: loop)
    }

    private func answer(_ model: StudyBankModel, eligible: Bool = true, item: String = "i1") throws {
        let new = PendingStudySkill(skill: chemSkill, origin: .topic)
        let attempt = StudyAttempt(itemId: item, skillId: new.id, submissionId: "s-\(item)", at: Date(), correct: true,
                                   isFirst: true, serverEligible: eligible, origin: "practice")
        let question = StudyItem(id: item, skillId: new.id, question: "Q", responseType: "numeric", choices: [],
                                 unit: nil, itemToken: "tok", origin: "practice", createdAt: Date())
        try model.commit(StudyGradedAnswer(attempt: attempt, items: [question], skill: new), on: model.shelf(for: chemSkill),
                         epoch: model.epoch)
    }

    @Test("A graded answer counts at once, with topics saved or not", arguments: [true, false])
    func gradedAnswer(saving: Bool) throws {
        let loop = StudyLoopStore(defaults: suite())
        let model = bank(loop)
        model.setSaving(saving)
        try answer(model)
        #expect(loop.week.count == 1)
        #expect(loop.earned.map(\.kind) == [.ownAnswer])
        #expect(model.hasSomethingToClear)
        #expect(model.hasSavedData == saving)
    }

    @Test("What was just earned has a row that says what happened, once")
    func rows() throws {
        let loop = StudyLoopStore(defaults: suite())
        let model = bank(loop)
        #expect(loop.justEarned.isEmpty)
        try answer(model)
        let row = try #require(loop.justEarned.first?.row)
        #expect(loop.justEarned.count == 1)
        #expect(row.effortDetail == "You answered a fresh problem on your own.")
        try answer(model, item: "i2")
        #expect(loop.justEarned.map(\.kind) == [.ownAnswer], "a second answer earns nothing new")
        model.clearSavedTopics()
        #expect(loop.justEarned.isEmpty)
    }

    @Test("A skill's name follows the app's notation rule on Progress")
    func notation() {
        var bank = StudyBankData()
        _ = bank.recordEncounter(CoachSkill(subject: "Chemistry", topic: "Gases", skill: "Reading N2 and H2O", objective: ""),
                                 conversationId: nil, messageId: UUID(), now: at(1))
        let skill = bank.skills[0]
        #expect(skill.shownName == "Reading N₂ and H₂O")
        let earned = EffortAchievement(kind: .ownAnswer, skill: skill, at: at(1))
        #expect(EffortAchievementsView.detail(earned, skills: [skill], calendar: chicago).contains("N₂"))
    }

    @Test("Chats, saved topics and helped answers count for nothing")
    func noMessageCounts() throws {
        let loop = StudyLoopStore(defaults: suite())
        let model = bank(loop)
        model.acceptSaving()
        for _ in 0..<25 { model.recordEncounter(skill: chemSkill, conversationId: UUID(), messageId: UUID()) }
        model.saveForReview(skill: calcSkill, conversationId: nil, messageId: UUID())
        try answer(model, eligible: false)
        #expect(loop.isEmpty)
    }

    @Test("Clear saved topics and Delete my data empty it")
    func erase() throws {
        let loop = StudyLoopStore(defaults: suite())
        let model = bank(loop)
        try answer(model)
        loop.setGoal(5)
        model.clearSavedTopics()
        #expect(loop.isEmpty)
        #expect(loop.goal == 5)
        #expect(!model.hasSomethingToClear)
        try answer(model, item: "i2")
        #expect(!loop.isEmpty)
        model.eraseAll()
        #expect(loop.isEmpty)
        #expect(loop.goal == 3)
    }

    // MARK: One skill under two names

    /// A filed "Chain rule" and a typed "chain rule", with the answers given:
    /// ("filed", 0, true) is a right answer to the filed one on day 0.
    private func twins(_ answers: [(name: String, day: Int, correct: Bool)]) throws
        -> (loop: StudyLoopStore, progress: LoopProgress) {
        let last = answers.map(\.day).max() ?? 0
        var saved = LoopBank()
        let filed = saved.skill("Chain rule")
        let typed = StudySkill(subject: "chain rule", topic: "", skill: "", objective: "", createdAt: at(0))
        saved.data.skills.append(typed)
        for answer in answers { saved.answer(answer.name == "filed" ? filed : typed, answer.correct, at: at(answer.day)) }
        let store = InMemoryStudyBankStore()
        try store.save(saved.data)
        let loop = loopStore(suite(), on: last)
        let model = StudyBankModel(store: store, preferences: StudyPreferences(defaults: suite()), loop: loop)
        return (loop, LoopProgress(saved: model.data, transient: model.transient, tests: [], now: at(last, 20), calendar: chicago))
    }

    private func kept(_ loop: StudyLoopStore) -> [EffortAchievement] { loop.earned.filter { $0.kind == .keptSkill } }

    @Test("Both kept: one \"Still there\", with its name")
    func twinsKeptOnce() throws {
        let (loop, state) = try twins([("filed", 0, true), ("typed", 0, true), ("filed", 8, true), ("typed", 8, true)])
        #expect(kept(loop).count == 1)
        for achievement in loop.earned {
            #expect(EffortAchievementsView.detail(achievement, skills: state.data.skills, calendar: chicago,
                                                  locale: Locale(identifier: "en_US")).hasPrefix("Chain rule, Jan "))
        }
    }

    @Test("A miss under the other name is a miss")
    func twinsMissed() throws {
        let (loop, state) = try twins([("filed", 0, true), ("typed", 7, false), ("filed", 8, true)])
        #expect(kept(loop).isEmpty)
        #expect(state.groups.flatMap(\.rows).map(\.standing.label) == [.gettingThere])
    }

    @Test("Kept under the other name is kept, as the row says")
    func twinsKeptAcross() throws {
        let (loop, state) = try twins([("filed", 0, true), ("filed", 1, true), ("typed", 9, true)])
        #expect(kept(loop).map(\.days) == [8])
        #expect(state.groups.flatMap(\.rows).map(\.standing.label) == [.keptIt])
    }

    @Test("Removed and added again, or merged into another later: still once, and still named")
    func keptOnceAcrossIds() throws {
        let loop = loopStore(suite(), on: 9)
        func bank(_ name: String, topic: String = "Topic", shift: Int = 0) -> StudyBankData {
            var bank = LoopBank()
            let skill = StudySkill(subject: "Mathematics", topic: topic, skill: name, objective: "", createdAt: at(0))
            bank.data.skills.append(skill)
            for day in [0, 8] { bank.answer(skill, true, at: at(day, 9 + shift)) }
            return bank.data
        }
        loop.record(bank("Chain rule"))
        #expect(kept(loop).count == 1)
        let again = bank("chain  Rule", shift: 2)
        loop.record(again)
        #expect(kept(loop).count == 1, "removed and added again")
        let line = kept(loop).first.map {
            EffortAchievementsView.detail($0, skills: again.skills, calendar: chicago, locale: Locale(identifier: "en_US"))
        }
        #expect(line?.hasPrefix("chain  Rule, Jan 13.") == true)
        // Renamed and merged at once: the same two answers.
        loop.record(bank("Composite functions"))
        #expect(kept(loop).count == 1)
        loop.record(bank("Limits", shift: 1))
        #expect(kept(loop).count == 2, "another skill is its own")
    }

    @Test("What is kept says nothing readable about the topic")
    func nothingReadable() throws {
        let defaults = suite()
        let loop = loopStore(defaults, on: 9)
        var bank = LoopBank()
        let skill = bank.skill("Chain rule")
        for day in [0, 8] { bank.answer(skill, true, at: at(day)) }
        loop.record(bank.data)
        let stored = try #require(defaults.data(forKey: StudyLoopStore.contentsKey))
        let text = String(decoding: stored, as: UTF8.self).lowercased()
        #expect(!text.contains("chain") && !text.contains("math"))
        let gone = EffortAchievementsView.detail(kept(loop)[0], skills: [], calendar: chicago,
                                                 locale: Locale(identifier: "en_US"))
        #expect(gone == "Jan 13. You still had this after 8 days.", "a removed topic isn't named")
    }

    @Test("A bank from before study days is counted at launch")
    func launch() throws {
        let store = InMemoryStudyBankStore()
        var saved = LoopBank()
        saved.answer(saved.skill(), true, at: Date())
        try store.save(saved.data)
        let loop = StudyLoopStore(defaults: suite())
        _ = bank(loop, store: store)
        #expect(loop.week.count == 1)
    }
}

/// The one Progress screen's list (section 8 item 5).
@Suite("Loop progress")
struct LoopProgressTests {
    private func progress(_ saved: LoopBank, _ transient: LoopBank = LoopBank(), on day: Int = 1,
                          tests: [SubjectTest] = []) -> LoopProgress {
        LoopProgress(saved: saved.data, transient: transient.data, tests: tests, now: at(day), calendar: chicago)
    }

    @Test("A saved test date moves the label, the counts line and what is ready next, for its subject only")
    func testDates() {
        var bank = LoopBank()
        for name in ["Chain rule", "Limits"] { bank.answer(bank.skill(name), true, at: at(0)) }
        bank.answer(bank.skill("Moles", subject: "Chemistry"), true, at: at(0))
        // 30 days out: days 5, 14 and 27. With no date: day 2.
        let test = SubjectTest(subject: "math", testDay: dayZero.adding(30), setOn: dayZero)
        func labels(_ state: LoopProgress) -> [String: ProgressLabel] {
            Dictionary(uniqueKeysWithValues: state.groups.flatMap(\.rows).map { ($0.standing.name, $0.standing.label) })
        }
        let without = progress(bank, on: 3)
        #expect(labels(without) == ["Chain rule": .checkDue, "Limits": .checkDue, "Moles": .checkDue])
        let with = progress(bank, on: 3, tests: [test])
        #expect(labels(with) == ["Chain rule": .limitedEvidence, "Limits": .limitedEvidence, "Moles": .checkDue])
        #expect(with.queue.ready.map(\.name) == ["Moles"])
        let row = with.groups.flatMap(\.rows).first { $0.standing.name == "Limits" }
        #expect(row?.standing.review == dayZero.adding(5))
        let due = progress(bank, on: 5, tests: [test])
        #expect(due.queue.ready.count == 3)
        #expect(labels(due)["Limits"] == .checkDue)
    }

    @Test("What the empty Ask chat offers is Progress's first ready topic, and nothing without practice")
    @MainActor
    func readyReview() throws {
        let bank = StudyBankModel(store: InMemoryStudyBankStore(),
                                  preferences: StudyPreferences(defaults: suite()))
        var isAvailable = true
        let study = StudyLauncher(bank: bank, service: FakePlanService(), reporting: nil,
                                  sessionIdProvider: { "s" }, isAvailable: { isAvailable })
        #expect(study.readyReview == nil)
        bank.saveForReview(skill: chemSkill, conversationId: nil, messageId: UUID())
        study.now = { Date().addingTimeInterval(3 * 86_400) }
        let ready = try #require(study.readyReview)
        #expect(ready.line.hasPrefix("Ready now: a first problem on "))
        #expect(ready.title.hasPrefix("Practice "))
        #expect(study.singleSkill == nil)
        ready.start()
        #expect(study.singleSkill != nil)
        isAvailable = false
        #expect(study.readyReview == nil)
    }

    @Test("A topic typed in Study and the card's skill of that name are one row with both answers")
    func twins() {
        var bank = LoopBank()
        bank.answer(bank.skill("Chain rule"), true, at: at(0))
        let typed = StudySkill(subject: "chain rule", topic: "", skill: "", objective: "", createdAt: at(1))
        bank.data.skills.append(typed)
        bank.answer(typed, false, at: at(1))
        let named = StudySkill(subject: "Calculus", topic: "", skill: "Chain Rule", objective: "", createdAt: at(1))
        bank.data.skills.append(named)
        let state = progress(bank)
        #expect(state.groups.map(\.subject) == ["Math"])
        let rows = state.groups.flatMap(\.rows)
        #expect(rows.map(\.standing.name) == ["Chain rule"])
        #expect(rows.first?.standing.answered == 2)
        #expect(state.queue.days.flatMap(\.entries).count == 1)
    }

    @Test("This run's answers on another subject's topic of the same name stay on the screen")
    func sameNameOtherSubject() {
        var saved = LoopBank()
        saved.skill("Vectors", subject: "Physics")
        var run = LoopBank()
        let math = run.skill("Vectors")
        run.answer(math, true, at: at(0))
        run.answer(math, true, at: at(1))
        let state = progress(saved, run)
        #expect(state.groups.flatMap(\.rows).map(\.standing.answered) == [0])
        #expect(state.unsaved.map(\.subject) == ["Math"])
        #expect(state.unsaved.flatMap(\.rows).map(\.standing.answered) == [2])
    }

    @Test("A saved topic's row counts this run's answers on it: never \"Not tried yet\" after one")
    func runCountsOnTheSavedRow() {
        var saved = LoopBank()
        saved.answer(saved.skill("Limits"), true, at: at(0))
        saved.skill("Chain rule")
        var run = LoopBank()
        run.answer(run.skill("Chain rule"), false, at: at(1))
        // Typed, with no subject: the one saved skill of that name.
        let typed = StudySkill(subject: "limits", topic: "", skill: "", objective: "", createdAt: at(1))
        run.data.skills.append(typed)
        run.answer(typed, true, at: at(1))
        // Both fixtures count their answers from "s-0": these are other ones.
        for index in run.data.attempts.indices { run.data.attempts[index].submissionId += "-run" }
        for index in run.data.items.indices { run.data.items[index].id += "-run" }
        for index in run.data.attempts.indices { run.data.attempts[index].itemId += "-run" }
        let state = progress(saved, run)
        #expect(state.unsaved.isEmpty)
        let rows = state.groups.flatMap(\.rows)
        #expect(Dictionary(uniqueKeysWithValues: rows.map { ($0.standing.name, $0.standing.answered) })
            == ["Chain rule": 1, "Limits": 2])
        #expect(!rows.contains { $0.standing.label == .notTried })
    }

    @Test("Two filed skills of one name stay two, and so does the typed one")
    func ambiguous() {
        var bank = LoopBank()
        bank.skill("Rates")
        bank.skill("Rates", subject: "Chemistry")
        bank.data.skills.append(StudySkill(subject: "rates", topic: "", skill: "", objective: "", createdAt: at(1)))
        #expect(progress(bank).groups.flatMap(\.rows).count == 3)
    }

    @Test("A skill answered before and after saving was on is listed once, as saved")
    func savedWins() {
        var saved = LoopBank()
        saved.answer(saved.skill(), true, at: at(0))
        var run = LoopBank()
        run.answer(run.skill(), true, at: at(0))
        run.answer(run.skill("Limits"), true, at: at(0))
        run.skill("Never answered")
        let state = progress(saved, run)
        #expect(state.groups.flatMap(\.rows).map(\.standing.name) == ["Chain rule"])
        #expect(state.unsaved.flatMap(\.rows).map(\.standing.name) == ["Limits"])
    }

    @Test("Rows carry the label, counts and dates; an achievement says what, which skill and when")
    func words() {
        let (bank, skill) = LoopBank.history(parse("0+ 1+ 9+"))
        let row = progress(bank, on: 9).groups.first?.rows.first
        #expect(row?.standing.label == .keptIt)
        #expect(row?.standing.summary(calendar: chicago, locale: Locale(identifier: "en_US")).hasPrefix("3 of 3 first answers right, on 3 days.") == true)
        let kept = EffortAchievement.newlyEarned(in: bank.data, tests: [], earned: [], now: at(9), calendar: chicago)
            .first { $0.kind == .keptSkill }
        let line = kept.map {
            EffortAchievementsView.detail($0, skills: [skill], calendar: chicago, locale: Locale(identifier: "en_US"))
        }
        #expect(line == "Chain rule, Jan 14. You still had this after 8 days.")
    }

    @Test("With saving on, the unsaved list no longer says it isn't being saved")
    func savingOnWords() {
        #expect(!StudyCopy.keptForNowTitle.contains("not saved"))
        #expect(!StudyCopy.keptForNowNote.contains("aren't being saved"))
        #expect(StudyCopy.clearMessage(studyDays: true).contains("study day"))
        #expect(!StudyCopy.clearMessage(studyDays: false).contains("study day"))
    }
}
