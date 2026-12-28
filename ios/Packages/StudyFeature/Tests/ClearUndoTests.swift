import Testing
import Foundation
@testable import StudyFeature
import ChatFeature
import NetworkingKit
@testable import PersistenceKit

/// "Clear saved topics" can be undone until the app is left (R2 fixes §6).
@Suite("Clear saved topics: undo")
@MainActor
struct ClearUndoTests {

    /// A topic with a graded answer and its session, and practice still
    /// waiting for its first answer.
    private func fill(_ bank: StudyBankModel) async throws {
        bank.recordEncounter(skill: calcSkill, conversationId: UUID(), messageId: UUID())
        let study = StudyLauncher(bank: bank, service: FakePlanService(), reporting: nil,
                                  sessionIdProvider: { "s" }, isAvailable: { true })
        study.startTopic(chemSkill, origin: .topic)
        let answered = try #require(study.activeSession?.model)
        await answered.start()
        answered.select(choiceId: "a")
        await answered.submit()
        study.startTopic(calcSkill, origin: .topic)
        let waiting = try #require(study.activeSession?.model)
        await waiting.start()
    }

    private func diskURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ClearUndoTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("StudyBank.store")
    }

    @Test("Undo brings the whole bank back, here and on disk; the choice to save stays")
    func wholeBank() async throws {
        let url = diskURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = try SwiftDataStudyBankStore(url: url)
        let (bank, prefs) = makeBank(store: store)
        try await fill(bank)
        let before = bank.data
        let waiting = store.loadPending()
        #expect(before.skills.count == 2 && before.attempts.count == 1 && !before.sessions.isEmpty)
        #expect(!waiting.isEmpty)

        bank.clearSavedTopics()
        #expect(!bank.hasSavedData && bank.canUndoClear)
        #expect(store.load().isEmpty && store.loadPending().isEmpty, "gone from the device at once")

        #expect(bank.undoClear())
        #expect(bank.data == before)
        #expect(bank.unfinishedSessions.contains { $0.0.id == waiting[0].id })
        #expect(!bank.canUndoClear && prefs.saveChoice == .on)

        let relaunched = StudyBankModel(store: try SwiftDataStudyBankStore(url: url), preferences: prefs)
        #expect(relaunched.data == before)
        #expect(relaunched.pendingSet(id: waiting[0].id, on: .saved) != nil)
    }

    @Test("The study days and what was earned come back with the topics, and stay after a relaunch")
    func studyDays() async throws {
        let name = "ClearUndoTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = InMemoryStudyBankStore()
        let prefs = makeBank().1
        let loop = StudyLoopStore(defaults: defaults)
        let bank = StudyBankModel(store: store, preferences: prefs, loop: loop)
        try await fill(bank)
        let earned = loop.earned
        #expect(loop.week.count == 1 && earned.map(\.kind) == [.ownAnswer])

        bank.clearSavedTopics()
        #expect(loop.isEmpty && loop.justEarned.isEmpty && StudyLoopStore(defaults: defaults).isEmpty)

        #expect(bank.undoClear())
        #expect(loop.week.count == 1 && loop.earned == earned)
        #expect(loop.justEarned.isEmpty, "nothing new was earned")
        #expect(StudyLoopStore(defaults: defaults).earned == earned)

        bank.eraseAll()
        #expect(!bank.undoClear() && loop.isEmpty)
    }

    @Test("Closing the app ends it: nothing cleared is on the device to come back")
    func appCloses() async throws {
        let store = InMemoryStudyBankStore()
        let (bank, prefs) = makeBank(store: store)
        try await fill(bank)
        bank.clearSavedTopics()
        let relaunched = StudyBankModel(store: store, preferences: prefs)
        #expect(!relaunched.hasSavedData && !relaunched.canUndoClear)

        bank.endUndo()   // sent to the background
        #expect(!bank.canUndoClear && !bank.undoClear())
        #expect(!bank.hasSavedData && store.load().isEmpty)
    }

    @Test("Delete my data, a deleted chat and new saved work each end it")
    func ends() async throws {
        let (erased, _) = makeBank()
        try await fill(erased)
        erased.clearSavedTopics()
        erased.beginErase()
        #expect(!erased.canUndoClear)
        erased.eraseAll()
        #expect(!erased.undoClear() && !erased.hasSavedData)

        let (chat, _) = makeBank()
        try await fill(chat)
        chat.clearSavedTopics()
        chat.forgetSources(conversationId: UUID(), messageIds: [])
        #expect(!chat.canUndoClear)

        let (working, _) = makeBank()
        try await fill(working)
        working.clearSavedTopics()
        working.recordEncounter(skill: chemSkill, conversationId: nil, messageId: UUID())
        #expect(!working.canUndoClear)
        #expect(working.data.skills.count == 1)
    }

    @Test("A device that refuses the undo keeps it cleared, and it can be tried again")
    func refused() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        try await fill(bank)
        let before = bank.data
        bank.clearSavedTopics()
        store.refuses = true
        #expect(!bank.undoClear())
        #expect(!bank.hasSavedData && bank.canUndoClear)
        store.refuses = false
        #expect(bank.undoClear())
        #expect(bank.data == before && store.load() == before && !prefs.eraseOwed)
    }

    @Test("An erase the device refused is called off by the undo, not done at the next launch")
    func refusedErase() async throws {
        let store = RefusingStore()
        let (bank, prefs) = makeBank(store: store)
        try await fill(bank)
        let before = bank.data
        store.refuses = true
        bank.clearSavedTopics()
        #expect(prefs.eraseOwed)
        store.refuses = false
        #expect(bank.undoClear())
        #expect(!prefs.eraseOwed)
        #expect(StudyBankModel(store: store, preferences: prefs).data == before)
    }

    @Test("A write the device refused leaves the undo as it was")
    func refusedWriteKeepsUndo() async throws {
        let store = RefusingStore()
        let (bank, _) = makeBank(store: store)
        try await fill(bank)
        let before = bank.data
        bank.clearSavedTopics()
        store.refuses = true
        bank.recordEncounter(skill: chemSkill, conversationId: nil, messageId: UUID())
        #expect(!bank.hasSavedData && bank.canUndoClear)
        store.refuses = false
        #expect(bank.undoClear())
        #expect(bank.data == before)
    }

    @Test("Both confirmations say what ends the undo, in the same words")
    func confirmationWords() throws {
        let ends = "You can undo this right after, but not once you practice, save a topic, answer or correct Merc, delete a chat or leave the app."
        for studyDays in [true, false] { #expect(StudyCopy.clearMessage(studyDays: studyDays).hasSuffix(ends)) }
        // Settings can't see StudyFeature, so its copy is read as source.
        let settings = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SettingsFeature/Sources/SettingsView.swift")
        let source = try String(contentsOf: settings, encoding: .utf8)
            .replacing(#/"\s*\+\s*"/#, with: "")
        #expect(source.contains(ends))
    }
}
