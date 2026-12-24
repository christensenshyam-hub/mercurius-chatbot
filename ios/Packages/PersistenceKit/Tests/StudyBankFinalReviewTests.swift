import Testing
import Foundation
import SwiftData
@testable import PersistenceKit
import NetworkingKit

// Spec R2 final whole-branch review (PROGRESS.md "Final review (whole
// branch)"): the study bank's data-safety findings. Synthetic data only.

private let chem = CoachSkill(subject: "Chemistry", topic: "Stoichiometry", skill: "Limiting reactants",
                              objective: "Find product yield from the starting amounts of two reactants.")
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func tempStoreURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("StudyBankFinalReview-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("StudyBank.store")
}

@Suite("Spec R2 final review: study bank data safety")
@MainActor
struct StudyBankFinalReviewTests {

    @Test("data-safety F5: a session this build can't decode survives a save")
    func undecodableSessionSurvivesSave() throws {
        let url = tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var bank = StudyBankData()
        let skillId = bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)!
        let session = StudySession(kind: .quickReview, title: "Chemistry", scope: StudyScope(subject: "Chemistry",
                                   skillIds: [skillId]), feedback: true, requestedCount: 1, itemOrder: [],
                                   responses: [:], submissionIds: [:], outcomes: [:], createdAt: t0)
        bank.upsertSession(session)
        do {
            let store = try SwiftDataStudyBankStore(url: url)
            try store.save(bank)
        }
        // A later build's session (here: a payload this build can't read).
        do {
            let config = ModelConfiguration("StudyBank", schema: SwiftDataStudyBankStore.schema, url: url)
            let container = try ModelContainer(for: SwiftDataStudyBankStore.schema, configurations: [config])
            let record = try #require(try container.mainContext.fetch(FetchDescriptor<StudySessionRecord>()).first)
            record.payload = Data(#"{"futureField":true}"#.utf8)
            try container.mainContext.save()
        }
        do {
            let store = try SwiftDataStudyBankStore(url: url)
            var loaded = store.load()
            #expect(loaded.sessions.isEmpty, "this build can't read it")
            loaded.setPrioritized(true, skillId: skillId)
            try store.save(loaded)    // any write to the bank
        }
        let config = ModelConfiguration("StudyBank", schema: SwiftDataStudyBankStore.schema, url: url)
        let container = try ModelContainer(for: SwiftDataStudyBankStore.schema, configurations: [config])
        #expect(try container.mainContext.fetch(FetchDescriptor<StudySessionRecord>()).count == 1,
                "never deleted by the save")
        // "Delete my data" still removes it.
        do {
            let store = try SwiftDataStudyBankStore(url: url)
            try store.deleteAll()
        }
        let after = try ModelContainer(for: SwiftDataStudyBankStore.schema, configurations: [config])
        #expect(try after.mainContext.fetch(FetchDescriptor<StudySessionRecord>()).isEmpty)
    }

    @Test("data-safety F3: an erase while the disk store couldn't open removes the store file")
    func fallbackEraseRemovesFile() throws {
        let url = tempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var bank = StudyBankData()
        bank.recordEncounter(chem, conversationId: nil, messageId: UUID(), now: t0)
        do {
            let store = try SwiftDataStudyBankStore(url: url)
            try store.save(bank)
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
        // This launch the file didn't open: memory only, but an erase still reaches the file.
        let fallback = DiskFallbackStudyBankStore(url: url)
        #expect(!fallback.isPersistent)
        #expect(fallback.load().isEmpty)
        fallback.save(bank)
        try fallback.deleteAll()
        #expect(fallback.load().isEmpty)
        for suffix in ["", "-wal", "-shm"] {
            #expect(!FileManager.default.fileExists(atPath: url.path + suffix), "\(suffix) removed")
        }
        // A later launch where the file opens finds nothing of the erased learner.
        #expect(try SwiftDataStudyBankStore(url: url).load().isEmpty)
    }
}
