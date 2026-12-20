import Foundation
import PersistenceKit

/// Which skills a review or test asks about (spec §7 "Selecting questions").
/// Small, deterministic, plain code: the same bank, clock, seed and request
/// always give the same plan (`SelectionPolicyTests`).
///
/// 1. Filter to the chosen scope (subject, topic, or listed skills).
/// 2. Sort skills into buckets from INDEPENDENT attempts only:
///    - recent misses: a miss within `recentMissWindow`, most misses first;
///    - untested: no independent attempt yet, newest first;
///    - due for review: attempted, no recent miss, last practiced more than
///      `dueAfter` ago, oldest first;
///    - the rest (practiced recently and fine): only to fill a session.
///    Prioritized skills ("Save for review") lead every bucket. A request
///    to review never changes a bucket: no weakness is ever invented.
/// 3. Aim for the bucket targets (five questions: 3 · 1 · 1); slots a bucket
///    can't fill move to the next buckets in order.
/// 4. Every skill in scope once before any repeats (rotation), even past a
///    bucket's target. Repeats go round the
///    chosen skills in plan order; the server is asked for a new
///    representation each time (`avoid` holds the earlier stems).
/// 5. Nothing to pick from → an empty plan; the caller says so honestly.
public struct SelectionPolicy: Sendable {
    public struct Defaults: Equatable, Sendable {
        /// How far back a miss is "recent".
        public var recentMissWindow: TimeInterval = 14 * 24 * 3600
        /// A fine skill is due for spaced review after this long.
        public var dueAfter: TimeInterval = 3 * 24 * 3600
        /// Share of a session for each bucket (misses, untested, review).
        public var missShare: Double = 0.6
        public var untestedShare: Double = 0.2

        public init() {}
    }

    public enum Bucket: String, Equatable, Sendable, CaseIterable {
        case recentMiss
        case untested
        case dueReview
        case fill
    }

    public struct Slot: Equatable, Sendable {
        public let skillId: UUID
        public let bucket: Bucket
    }

    public struct Plan: Equatable, Sendable {
        public let slots: [Slot]
        public let requested: Int

        public var isShort: Bool { slots.count < requested }
        /// Distinct skills, in the order they first appear.
        public var skillIds: [UUID] {
            var seen = Set<UUID>()
            return slots.compactMap { seen.insert($0.skillId).inserted ? $0.skillId : nil }
        }
    }

    public var defaults: Defaults

    public init(defaults: Defaults = Defaults()) {
        self.defaults = defaults
    }

    /// Slots per bucket for `count` questions (5 → 3 · 1 · 1; 10 → 6 · 2 · 2).
    public func targets(count: Int) -> [Bucket: Int] {
        guard count > 0 else { return [:] }
        let misses = min(count, Int((Double(count) * defaults.missShare).rounded()))
        let untested = min(count - misses, max(count >= 3 ? 1 : 0, Int((Double(count) * defaults.untestedShare).rounded())))
        return [.recentMiss: misses, .untested: untested, .dueReview: count - misses - untested, .fill: 0]
    }

    public func plan(data: StudyBankData, scope: StudyScope, count: Int, now: Date, seed: UInt64 = 0) -> Plan {
        let candidates = Self.filter(data.skills, scope: scope)
        guard count > 0, !candidates.isEmpty else { return Plan(slots: [], requested: count) }
        let independent = Eligibility.independentAttempts(in: data)
        let buckets = bucketize(candidates, independent: independent, now: now, seed: seed)

        var chosen: [Slot] = []
        var used = Set<UUID>()
        var carry = 0
        let targets = targets(count: count)
        // Distinct skills first, bucket by bucket; a short bucket's slots
        // carry to the next.
        for bucket in Bucket.allCases {
            var want = (targets[bucket] ?? 0) + carry
            if bucket == .fill { want = count - chosen.count }
            for skill in buckets[bucket, default: []] where want > 0 && !used.contains(skill.id) {
                chosen.append(Slot(skillId: skill.id, bucket: bucket))
                used.insert(skill.id)
                want -= 1
            }
            carry = bucket == .fill ? 0 : want
        }
        // Any skill still unused, in bucket order, before a repeat (spec §7:
        // rotate skills before repeating).
        for bucket in Bucket.allCases {
            for skill in buckets[bucket, default: []] where chosen.count < count && !used.contains(skill.id) {
                chosen.append(Slot(skillId: skill.id, bucket: bucket))
                used.insert(skill.id)
            }
        }
        // Then repeats, rotating through the chosen skills in plan order.
        if !chosen.isEmpty, chosen.count < count {
            let base = chosen
            var index = 0
            while chosen.count < count {
                chosen.append(base[index % base.count])
                index += 1
            }
        }
        return Plan(slots: Array(chosen.prefix(count)), requested: count)
    }

    /// The scope filter. A skill list wins; otherwise subject and topic
    /// (normalized, so "chemistry" matches "Chemistry").
    public static func filter(_ skills: [StudySkill], scope: StudyScope) -> [StudySkill] {
        if !scope.skillIds.isEmpty {
            let wanted = Set(scope.skillIds)
            return skills.filter { wanted.contains($0.id) }
        }
        return skills.filter { skill in
            if let subject = scope.subject, !subject.isEmpty,
               StudyBankData.normalize(skill.displaySubject) != StudyBankData.normalize(subject) { return false }
            if let topic = scope.topic, !topic.isEmpty,
               StudyBankData.normalize(skill.topic) != StudyBankData.normalize(topic) { return false }
            return true
        }
    }

    func bucketize(_ skills: [StudySkill], independent: [StudyAttempt], now: Date,
                   seed: UInt64) -> [Bucket: [StudySkill]] {
        var result: [Bucket: [(StudySkill, Double)]] = [:]
        for skill in skills {
            let mine = independent.filter { $0.skillId == skill.id }
            let recentMisses = mine.filter { !$0.correct && now.timeIntervalSince($0.at) <= defaults.recentMissWindow }
            let lastPracticed = mine.map(\.at).max()
            let bucket: Bucket
            let score: Double
            if !recentMisses.isEmpty {
                bucket = .recentMiss
                // Most misses first, then the most recent miss.
                score = Double(recentMisses.count) * 1e10 + (recentMisses.map(\.at).max()?.timeIntervalSince1970 ?? 0)
            } else if mine.isEmpty {
                bucket = .untested
                score = skill.lastUsedAt.timeIntervalSince1970
            } else if let lastPracticed, now.timeIntervalSince(lastPracticed) > defaults.dueAfter {
                bucket = .dueReview
                score = -lastPracticed.timeIntervalSince1970
            } else {
                bucket = .fill
                score = -(lastPracticed?.timeIntervalSince1970 ?? 0)
            }
            result[bucket, default: []].append((skill, score + (skill.prioritized ? 1e15 : 0)))
        }
        return result.mapValues { entries in
            entries.sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return Self.tieBreak(lhs.0.id, seed: seed) < Self.tieBreak(rhs.0.id, seed: seed)
            }.map(\.0)
        }
    }

    /// Stable tie-break (FNV-1a over the id and the seed).
    static func tieBreak(_ id: UUID, seed: UInt64) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325 ^ seed
        for byte in id.uuidString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
