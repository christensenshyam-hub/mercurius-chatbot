import Foundation
import SwiftData

/// Where the study bank is kept. Loads and saves whole `StudyBankData`
/// values; every rule is in `StudyBankData` (pure). Small by design (a few
/// hundred rows at most), so a save rewrites only what changed.
@MainActor
public protocol StudyBankStore: AnyObject {
    /// Survives relaunch (false: memory only — tests, previews, a disk store
    /// that couldn't open).
    var isPersistent: Bool { get }
    func load() -> StudyBankData
    func save(_ data: StudyBankData)
    /// Erase every record ("Clear saved topics", "Delete my data").
    func deleteAll()
}

/// Memory only.
@MainActor
public final class InMemoryStudyBankStore: StudyBankStore {
    private var data: StudyBankData

    public init(_ data: StudyBankData = StudyBankData()) {
        self.data = data
    }

    public var isPersistent: Bool { false }
    public func load() -> StudyBankData { data }
    public func save(_ data: StudyBankData) { self.data = data }
    public func deleteAll() { data = StudyBankData() }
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

    public func deleteAll() {
        memory.deleteAll()
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}

/// SwiftData in its own store file (`StudyBank.store` in Application
/// Support), separate from the chat store.
@MainActor
public final class SwiftDataStudyBankStore: StudyBankStore {
    private let container: ModelContainer
    private var context: ModelContext { container.mainContext }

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
        let config = ModelConfiguration("StudyBank", schema: Self.schema, url: try url ?? Self.defaultURL())
        container = try ModelContainer(for: Self.schema, configurations: [config])
    }

    public var isPersistent: Bool { true }

    public func load() -> StudyBankData {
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
    }

    public func save(_ data: StudyBankData) {
        sync(data.skills, id: \.id, recordId: \StudySkillRecord.id, make: StudySkillRecord.init) { $0.update(from: $1) }
        sync(data.sources, id: \.id, recordId: \StudySourceRecord.id, make: StudySourceRecord.init) { $0.update(from: $1) }
        sync(data.items, id: \.id, recordId: \PracticeItemRecord.id, make: PracticeItemRecord.init) { $0.update(from: $1) }
        sync(data.attempts, id: \.id, recordId: \AttemptRecord.id, make: AttemptRecord.init) { $0.update(from: $1) }
        // A session this build can't decode was left out of `load()`: it is
        // kept as it is, never deleted by a save (final review data-safety F5).
        sync(data.sessions, id: \.id, recordId: \StudySessionRecord.id, make: StudySessionRecord.init,
             keep: { $0.value == nil }) { $0.update(from: $1) }
        try? context.save()
    }

    public func deleteAll() {
        try? context.delete(model: StudySkillRecord.self)
        try? context.delete(model: StudySourceRecord.self)
        try? context.delete(model: PracticeItemRecord.self)
        try? context.delete(model: AttemptRecord.self)
        try? context.delete(model: StudySessionRecord.self)
        try? context.save()
    }

    /// Make the records of one type match `values`: delete the ones that
    /// are gone, update the ones that changed, insert the new ones.
    /// `keep`: records never deleted here (one `load()` couldn't read).
    private func sync<Value, Record: PersistentModel, ID: Hashable>(
        _ values: [Value], id: KeyPath<Value, ID>, recordId: KeyPath<Record, ID>,
        make: (Value) -> Record, keep: (Record) -> Bool = { _ in false }, update: (Record, Value) -> Void
    ) {
        let existing = (try? context.fetch(FetchDescriptor<Record>())) ?? []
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

    /// "Delete my data": back to never asked.
    public func reset() {
        defaults.removeObject(forKey: Self.saveTopicsKey)
        defaults.removeObject(forKey: Self.invitationHandledKey)
    }
}
