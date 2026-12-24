import Foundation
import SwiftData

/// Where the study bank is kept. Loads and saves whole `StudyBankData`
/// values; every rule is in `StudyBankData` (pure). Small by design (a few
/// hundred rows at most), so a save rewrites only what changed.
///
/// A write is all or nothing: when `save` throws, the store holds what it
/// held before.
@MainActor
public protocol StudyBankStore: AnyObject {
    /// Survives relaunch (false: memory only — tests, previews, a disk store
    /// that couldn't open).
    var isPersistent: Bool { get }
    /// The bank, read through the fixed subject list (`canonicalized`).
    func load() -> StudyBankData
    func save(_ data: StudyBankData) throws
    /// Practice opened and not answered yet: beside the bank, never in it.
    func loadPending() -> [PendingPracticeSet]
    func savePending(_ sets: [PendingPracticeSet]) throws
    /// Erase every record ("Clear saved topics", "Delete my data"), pending
    /// practice included.
    func deleteAll() throws
}

/// Memory only.
@MainActor
public final class InMemoryStudyBankStore: StudyBankStore {
    private var data: StudyBankData
    private var pending: [PendingPracticeSet] = []

    public init(_ data: StudyBankData = StudyBankData()) {
        self.data = data
    }

    public var isPersistent: Bool { false }
    public func load() -> StudyBankData { data.canonicalized() }
    public func save(_ data: StudyBankData) { self.data = data }
    public func loadPending() -> [PendingPracticeSet] { pending }
    public func savePending(_ sets: [PendingPracticeSet]) { pending = sets }
    public func deleteAll() {
        data = StudyBankData()
        pending = []
    }
}

/// The disk store couldn't open on this launch: memory only for now. An
/// erase ("Clear saved topics", "Delete my data", consent withdrawal) still
/// removes the file it couldn't open, so an earlier learner's topics and
/// results can never come back on a later launch where it opens (final
/// review data-safety F3).
@MainActor
public final class DiskFallbackStudyBankStore: StudyBankStore {
    private let memory = InMemoryStudyBankStore()
    /// The store file that failed to open (`StudyBank.store`).
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var isPersistent: Bool { false }
    public func load() -> StudyBankData { memory.load() }
    public func save(_ data: StudyBankData) { memory.save(data) }
    public func loadPending() -> [PendingPracticeSet] { memory.loadPending() }
    public func savePending(_ sets: [PendingPracticeSet]) { memory.savePending(sets) }

    public func deleteAll() throws {
        memory.deleteAll()
        var failure: Error?
        for file in ["", "-wal", "-shm"].map({ URL(fileURLWithPath: url.path + $0) })
            + [PendingPracticeFile(besides: url).url] {
            do { try removeIfPresent(file) } catch { failure = error }
        }
        if let failure { throw StudyBankError.saveFailed(String(describing: failure)) }
    }
}

private func removeIfPresent(_ url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    try FileManager.default.removeItem(at: url)
}

/// Pending practice on disk: one small JSON file next to `StudyBank.store`.
struct PendingPracticeFile {
    let url: URL

    init(besides store: URL) {
        url = store.deletingLastPathComponent().appendingPathComponent("StudyPendingPractice.json")
    }

    /// Unreadable (a later build's file, a damaged one): nothing to resume.
    func load() -> [PendingPracticeSet] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PendingPracticeSet].self, from: data)) ?? []
    }

    func save(_ sets: [PendingPracticeSet]) throws {
        guard !sets.isEmpty else { return try removeIfPresent(url) }
        try JSONEncoder().encode(sets).write(to: url, options: .atomic)
    }
}

/// The student's test dates and review reminders: one small JSON file beside
/// the study store, so the store itself doesn't change. (`StudyFeature` knows
/// what is in it.) `url` nil keeps it in memory, for tests and previews.
@MainActor
public final class ReviewPlanFile {
    private let url: URL?
    private var memory: Data?

    public init(url: URL?) { self.url = url }

    /// `Application Support/StudyReviewPlan.json`.
    public static func defaultURL() throws -> URL {
        try SwiftDataStudyBankStore.defaultURL().deletingLastPathComponent()
            .appendingPathComponent("StudyReviewPlan.json")
    }

    public func load() -> Data? {
        guard let url else { return memory }
        return try? Data(contentsOf: url)
    }

    /// Nil removes it. A file that can't be removed is emptied instead.
    public func save(_ data: Data?) throws {
        guard let url else {
            memory = data
            return
        }
        if let data { return try data.write(to: url, options: .atomic) }
        do { try removeIfPresent(url) } catch { try Data().write(to: url) }
    }
}

/// SwiftData in its own store file (`StudyBank.store` in Application
/// Support), separate from the chat store.
@MainActor
public final class SwiftDataStudyBankStore: StudyBankStore {
    private let container: ModelContainer
    private let pendingFile: PendingPracticeFile
    /// Runs just before a write is committed (tests make it fail there).
    var beforeCommit: (() throws -> Void)?

    /// A context for one read or one write, thrown away after it: a write
    /// that fails leaves no half-made change behind to be saved later (the
    /// container's main context keeps them, and saves on its own).
    private func makeContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    public static var schema: Schema {
        Schema([StudySkillRecord.self, StudySourceRecord.self, PracticeItemRecord.self,
                AttemptRecord.self, StudySessionRecord.self])
    }

    /// `Application Support/StudyBank.store`.
    public static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return support.appendingPathComponent("StudyBank.store")
    }

    /// The store at `url` (default: `defaultURL()`).
    public init(url: URL? = nil) throws {
        let url = try url ?? Self.defaultURL()
        let config = ModelConfiguration("StudyBank", schema: Self.schema, url: url)
        pendingFile = PendingPracticeFile(besides: url)
        container = try ModelContainer(for: Self.schema, configurations: [config])
    }

    public var isPersistent: Bool { true }

    public func load() -> StudyBankData {
        let context = makeContext()
        let skills = ((try? context.fetch(FetchDescriptor<StudySkillRecord>())) ?? [])
            .map(\.value).sorted { $0.createdAt < $1.createdAt }
        let sources = ((try? context.fetch(FetchDescriptor<StudySourceRecord>())) ?? [])
            .map(\.value).sorted { $0.createdAt < $1.createdAt }
        let items = ((try? context.fetch(FetchDescriptor<PracticeItemRecord>())) ?? [])
            .map(\.value).sorted { $0.createdAt < $1.createdAt }
        let attempts = ((try? context.fetch(FetchDescriptor<AttemptRecord>())) ?? [])
            .map(\.value).sorted { $0.at < $1.at }
        let sessions = ((try? context.fetch(FetchDescriptor<StudySessionRecord>())) ?? [])
            .compactMap(\.value).sorted { $0.createdAt < $1.createdAt }
        return StudyBankData(skills: skills, sources: sources, items: items, attempts: attempts, sessions: sessions)
            .canonicalized()
    }

    public func loadPending() -> [PendingPracticeSet] { pendingFile.load() }

    public func save(_ data: StudyBankData) throws {
        try write { context in
            try sync(data.skills, in: context, id: \.id, recordId: \StudySkillRecord.id,
                     make: StudySkillRecord.init) { $0.update(from: $1) }
            try sync(data.sources, in: context, id: \.id, recordId: \StudySourceRecord.id,
                     make: StudySourceRecord.init) { $0.update(from: $1) }
            try sync(data.items, in: context, id: \.id, recordId: \PracticeItemRecord.id,
                     make: PracticeItemRecord.init) { $0.update(from: $1) }
            try sync(data.attempts, in: context, id: \.id, recordId: \AttemptRecord.id,
                     make: AttemptRecord.init) { $0.update(from: $1) }
            // A session this build can't decode was left out of `load()`: it is
            // kept as it is, never deleted by a save (final review data-safety F5).
            try sync(data.sessions, in: context, id: \.id, recordId: \StudySessionRecord.id,
                     make: StudySessionRecord.init, keep: { $0.value == nil }) { $0.update(from: $1) }
        }
    }

    public func savePending(_ sets: [PendingPracticeSet]) throws {
        do { try pendingFile.save(sets) } catch { throw StudyBankError.saveFailed(String(describing: error)) }
    }

    public func deleteAll() throws {
        try write { context in
            // One by one: `delete(model:)` goes to the file at once, before
            // the save, so a refused erase would be half done.
            for record in try context.fetch(FetchDescriptor<StudySkillRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<StudySourceRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<PracticeItemRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<AttemptRecord>()) { context.delete(record) }
            for record in try context.fetch(FetchDescriptor<StudySessionRecord>()) { context.delete(record) }
        }
        try savePending([])
    }

    /// One transaction: everything `change` did is saved, or none of it.
    private func write(_ change: (ModelContext) throws -> Void) throws {
        let context = makeContext()
        do {
            try change(context)
            try beforeCommit?()
            try context.save()
        } catch {
            throw StudyBankError.saveFailed(String(describing: error))
        }
    }

    /// Make the records of one type match `values`: delete the ones that
    /// are gone, update the ones that changed, insert the new ones.
    /// `keep`: records never deleted here (one `load()` couldn't read).
    private func sync<Value, Record: PersistentModel, ID: Hashable>(
        _ values: [Value], in context: ModelContext, id: KeyPath<Value, ID>, recordId: KeyPath<Record, ID>,
        make: (Value) -> Record, keep: (Record) -> Bool = { _ in false }, update: (Record, Value) -> Void
    ) throws {
        let existing = try context.fetch(FetchDescriptor<Record>())
        var byId: [ID: Record] = [:]
        for record in existing { byId[record[keyPath: recordId]] = record }
        let wanted = Set(values.map { $0[keyPath: id] })
        for record in existing where !wanted.contains(record[keyPath: recordId]) && !keep(record) {
            context.delete(record)
        }
        for value in values {
            if let record = byId[value[keyPath: id]] {
                update(record, value)
            } else {
                context.insert(make(value))
            }
        }
    }
}

/// The study-saving choice and the one-time invitation (spec §6), kept
/// with the other on-device preferences.
@MainActor
public final class StudyPreferences {
    /// `study.saveTopics`.
    public enum SaveChoice: String, Sendable, Equatable {
        /// Never answered: the invitation may be shown once.
        case unset
        /// "Save topics": eligible new questions' skills are saved.
        case on
        /// "Not now", or saving turned off later. Never re-prompted.
        case off
    }

    public static let saveTopicsKey = "study.saveTopics"
    public static let invitationHandledKey = "study.invitationHandled"
    static let eraseOwedKey = "study.eraseOwed"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var saveChoice: SaveChoice {
        get { defaults.string(forKey: Self.saveTopicsKey).flatMap(SaveChoice.init(rawValue:)) ?? .unset }
        set {
            if newValue == .unset {
                defaults.removeObject(forKey: Self.saveTopicsKey)
            } else {
                defaults.set(newValue.rawValue, forKey: Self.saveTopicsKey)
            }
        }
    }

    /// The invitation was answered (either way) or dismissed.
    public var invitationHandled: Bool {
        get { defaults.bool(forKey: Self.invitationHandledKey) }
        set { defaults.set(newValue, forKey: Self.invitationHandledKey) }
    }

    /// An erase the store refused: it is done again before anything else is
    /// read or saved, so what the student deleted never comes back.
    public var eraseOwed: Bool {
        get { defaults.bool(forKey: Self.eraseOwedKey) }
        set {
            if newValue {
                defaults.set(true, forKey: Self.eraseOwedKey)
            } else {
                defaults.removeObject(forKey: Self.eraseOwedKey)
            }
        }
    }

    /// "Delete my data": back to never asked.
    public func reset() {
        defaults.removeObject(forKey: Self.saveTopicsKey)
        defaults.removeObject(forKey: Self.invitationHandledKey)
    }
}
