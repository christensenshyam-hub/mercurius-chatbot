import Foundation
import Observation
import ChatFeature
import NetworkingKit
import PersistenceKit

/// The study bank as the app uses it (Spec R2 Pass 3, spec §6): opt-in,
/// on this device only.
///
/// Two shelves:
/// - `data`, the SAVED bank (the `StudyBankStore`): what the student chose
///   to keep — when they answer (after "Save topics"), or one topic at a
///   time with "Save for review". It survives relaunch.
/// - `transient`, results from this app run that aren't saved (the student
///   declined, or practiced a topic they didn't save). Shown with a note
///   and gone at relaunch (spec §6: "use transient results and explain why
///   no persistent progress appears").
///
/// Nothing is saved because a question was asked, a card came or practice
/// questions arrived (R2 fixes, section 3 item 5). Practice that is open but
/// not answered waits in `pendingSets`, outside the bank. A graded answer is
/// one write (`commit`), all or nothing, and `data` changes only once the
/// store has it.
///
/// `epoch` guards every write that started before an erase: "Clear saved
/// topics" and "Delete my data" bump it, and a practice screen or session
/// that captured an older value records nothing (spec §6: in-flight
/// requests never restore deleted data).
@MainActor
@Observable
public final class StudyBankModel: StudyTopicSaving {
    public enum Shelf: Equatable, Sendable {
        case saved
        case transient
    }

    public private(set) var data: StudyBankData
    public private(set) var transient = StudyBankData()
    public private(set) var saveChoice: StudyPreferences.SaveChoice
    public private(set) var invitationHandled: Bool
    public private(set) var epoch = 0
    /// Practice opened and not (fully) in the bank yet, on the saved shelf
    /// (kept on this device) and the transient one (this run only).
    private var pendingSets: [Shelf: [PendingPracticeSet]] = [:]
    /// Changes the store refused that no screen is waiting for (a topic from
    /// an answered card, a deleted chat's links, a reported question), and
    /// answers whose sheet may close first: each goes again, in order, ahead
    /// of the next write, or with `retrySaving`.
    private var owed: [Owed] = []
    /// The waiting practice on disk is behind `pendingSets[.saved]`; written
    /// again with the next change, or with `retrySaving`.
    private var pendingOwed = false

    /// What "Clear saved topics" removed, in memory only, while it can still
    /// be undone. The device's copy is already gone, so nothing is left if
    /// the app closes.
    private var cleared: Cleared?

    private struct Cleared {
        var data: StudyBankData
        let transient: StudyBankData
        let pendingSets: [Shelf: [PendingPracticeSet]]
        /// The study days and achievements that went with it.
        var loop: StudyLoopStore.Contents?
    }

    private struct Owed {
        /// For what an answer would save: its topic, and the chat answer it
        /// came from. Nil: it saves no topic.
        var topic: (skill: CoachSkill, messageId: UUID?)?
        /// A checked answer: its submission id (owed once, however often it
        /// is tried) and the epoch it was checked in (an erase drops it).
        var answer: (submissionId: String, epoch: Int)?
        let apply: (inout StudyBankData) -> Void
    }

    /// Sessions discarded in this run: a late write from a session model
    /// still in memory is dropped.
    @ObservationIgnored private var removedSessionIds: Set<UUID> = []
    /// Skills that went in this run, with the chat they came from or because
    /// the student removed them: an answer still on its way doesn't bring one
    /// back. And those that became another (labels edited to match it).
    @ObservationIgnored private var goneSkillIds: Set<UUID> = []
    @ObservationIgnored private var mergedSkillIds: [UUID: UUID] = [:]
    @ObservationIgnored private let store: StudyBankStore
    @ObservationIgnored private let preferences: StudyPreferences
    @ObservationIgnored var now: () -> Date = Date.init
    /// Spec R2 §10: the local pilot recorder, shared with the chat (set by
    /// AppFeature; nil records nothing). Study sessions and practice sheets
    /// write their events through it.
    @ObservationIgnored public var telemetry: CoachTelemetry?
    /// Study days and effort achievements, told of every change here and
    /// cleared with the bank. Nil: nothing is counted (tests, previews).
    @ObservationIgnored public let loop: StudyLoopStore?

    public init(store: StudyBankStore, preferences: StudyPreferences, loop: StudyLoopStore? = nil) {
        self.loop = loop
        self.store = store
        self.preferences = preferences
        self.data = StudyBankData()
        self.saveChoice = preferences.saveChoice
        self.invitationHandled = preferences.invitationHandled
        // An erase the store refused last time comes first: nothing it
        // should have removed is read.
        guard settleErase() else { return }
        data = store.load()
        // The bank and the waiting practice are two files: one may have been
        // written without the other, and the bank is right.
        let waiting = store.loadPending()
        pendingSets[.saved] = waiting
        updatePending(.saved) { sets in
            sets = sets.filter { !$0.isExpired(at: now()) }.compactMap { $0.settled(with: data) }.filter(mayStay)
        }
        settleDates()
        tellLoop()
    }

    /// Answers dated in the future (the clock was wrong) come back to now.
    private func settleDates() {
        attempt(.saved) { _ = $0.settleFutureDates(now: now()) }
    }

    private func tellLoop() {
        guard let loop else { return }
        // Each topic once, as the Progress screen has them.
        let shown = data.shown(with: transient)
        var all = shown.saved
        all.skills += shown.unsaved.skills
        all.items += shown.unsaved.items
        all.attempts += shown.unsaved.attempts
        loop.record(all)
    }

    /// The saved shelf survives relaunch (false: memory only).
    public var isPersistent: Bool { store.isPersistent }

    /// Anything saved (the Study and Progress tabs stay reachable for it even
    /// while practice is switched off on the server).
    public var hasSavedData: Bool { !data.isEmpty || !(pendingSets[.saved] ?? []).isEmpty }

    /// "Clear saved topics" has something to clear: study days are kept
    /// even while topics aren't.
    public var hasSomethingToClear: Bool { hasSavedData || loop?.isEmpty == false }

    /// Something couldn't be written and is waiting to go again.
    public var hasUnsavedChanges: Bool { !owed.isEmpty || pendingOwed }

    /// "Try again" under that notice.
    public func retrySaving() {
        attempt(.saved) { _ in }
    }

    // MARK: - The saving choice

    public var savesTopics: Bool { saveChoice == .on }

    public var offersInvitation: Bool { saveChoice == .unset && !invitationHandled }

    public func acceptSaving() {
        setChoice(.on)
    }

    public func declineSaving() {
        setChoice(.off)
    }

    /// Study's and Settings' switch. Off stops NEW saving only; what is
    /// saved stays until "Clear saved topics" (spec §6 distinguishes them).
    public func setSaving(_ on: Bool) {
        setChoice(on ? .on : .off)
    }

    private func setChoice(_ choice: StudyPreferences.SaveChoice) {
        saveChoice = choice
        invitationHandled = true
        preferences.saveChoice = choice
        preferences.invitationHandled = true
        guard choice != .on else { return }
        // A topic the device hasn't managed to save yet isn't saved any more;
        // an answer on it stays for this run only.
        let late = owed.filter { $0.topic.map { shelf(for: $0.skill, messageId: $0.messageId) == .transient } ?? false }
        if !late.isEmpty {
            owed.removeAll { $0.topic.map { shelf(for: $0.skill, messageId: $0.messageId) == .transient } ?? false }
            attempt(.transient) { bank in
                for change in late where change.answer?.epoch == epoch { change.apply(&bank) }
                for change in owed where change.topic == nil { change.apply(&bank) }   // reported meanwhile
            }
        }
        // Practice open on a topic that isn't saved can't save it any more:
        // it stays for this run only.
        let leaving = (pendingSets[.saved] ?? []).filter { !mayStay($0) }
        guard !leaving.isEmpty else { return }
        updatePending(.saved) { $0.removeAll { set in !mayStay(set) } }
        updatePending(.transient) { $0 += leaving }
    }

    /// A waiting set belongs on the saved shelf: its topic is saved, or
    /// saving is on.
    private func mayStay(_ set: PendingPracticeSet) -> Bool {
        set.newSkill.map { shelf(for: $0.skill) == .saved } ?? true
    }

    // MARK: - From the chat (StudyTopicSaving)

    /// On launch: a date from when the clock was ahead must not start to
    /// count once that day comes. (Also before each graded answer: `commit`.)
    public func settleFutureDates() {
        for shelf in [Shelf.saved, .transient] { attempt(shelf) { $0.settleFutureDates(now: now()) } }
    }

    /// The student answered Merc's card on that answer.
    public func recordEncounter(skill: CoachSkill, conversationId: UUID?, messageId: UUID) {
        guard savesTopics else { return }
        let at = now()
        mutateOrOwe(.saved, topic: (skill, messageId)) {
            $0.recordEncounter(skill, conversationId: conversationId, messageId: messageId, now: at)
        }
    }

    public func isSaved(skill: CoachSkill) -> Bool {
        data.skill(matching: skill) != nil
    }

    public func isSaved(skill: CoachSkill, messageId: UUID) -> Bool {
        data.skill(fromMessage: messageId) != nil || isSaved(skill: skill)
    }

    /// False: the device couldn't save it (nothing changed; tap again).
    @discardableResult
    public func saveForReview(skill: CoachSkill, conversationId: UUID?, messageId: UUID) -> Bool {
        attempt(.saved) { bank in
            guard let id = bank.recordEncounter(skill, conversationId: conversationId, messageId: messageId,
                                                now: now()) else { return }
            bank.setPrioritized(true, skillId: id)
        }
    }

    /// A chat was deleted (spec §6): on both shelves, its links go, items
    /// made from its answers are invalidated (unattempted) or unlinked, and
    /// a chat skill nothing else supports goes.
    public func forgetSources(conversationId: UUID, messageIds: Set<UUID>) {
        cleared = nil   // an undo would bring the deleted chat's links back
        for shelf in [Shelf.saved, .transient] {
            mutateOrOwe(shelf) { $0.removeSources(conversationId: conversationId, messageIds: messageIds) }
            // Waiting practice on a topic that went with the chat goes too.
            let known = Set(bank(shelf).skills.map(\.id))
            updatePending(shelf) { sets in
                for i in sets.indices {
                    let new = sets[i].newSkill?.id
                    sets[i].dropSkills { !known.contains($0) && $0 != new }
                }
                sets.removeAll(where: \.isEmpty)
            }
        }
    }

    /// "Merc was wrong" (spec §5.4, §11): practice made from that answer
    /// counts for nothing, even what the student already answered.
    public func invalidateDerived(messageId: UUID) {
        cleared = nil
        for shelf in [Shelf.saved, .transient] {
            mutateOrOwe(shelf) { $0.invalidateDerived(messageIds: [messageId]) }
        }
    }

    public func practiceResults(for launch: PracticeLaunch) -> any PracticeResultRecording {
        StudyResultRecorder(bank: self, skill: launch.skill, sourceMessageId: launch.sourceMessageId,
                            sourceConversationId: launch.sourceConversationId, epoch: epoch)
    }

    // MARK: - Editing (Saved topics)

    // Each says whether it was saved: false changed nothing, and the screen
    // says so. The waiting practice is a second file, so a change to both has
    // an order: what a crash between the two leaves must still be true.

    @discardableResult
    public func removeSkill(id: UUID) -> Bool {
        let before = data
        guard before.skill(id: id) != nil else { return true }
        // Removed once the bank says so. Its waiting questions go now too; if
        // that file can't be written yet it is owed, and a relaunch before
        // then drops them (`settled`).
        guard attempt(.saved, { $0.removeSkill(id: id) }) else { return false }
        attempt(.transient) { $0.removeSkill(id: id) }
        let drop: (inout [PendingPracticeSet]) -> Void = { sets in
            for i in sets.indices { sets[i].dropSkills { $0 == id } }
            sets.removeAll { set in
                set.isEmpty || set.newSkill.flatMap { before.skill(matching: $0.skill)?.id } == id
            }
        }
        updatePending(.transient, drop)
        updatePending(.saved, drop)
        return true
    }

    @discardableResult
    public func editSkill(id: UUID, subject: String, topic: String, skill: String) -> Bool {
        let edit: (inout StudyBankData) -> UUID? = {
            $0.editSkill(id: id, subject: subject, topic: topic, skill: skill)
        }
        // If it merges into another skill, practice still waiting follows,
        // and first: that other skill is in the bank either way.
        var probe = data
        let kept = edit(&probe)
        return pendingFirst({ sets in
            guard let kept, kept != id else { return }
            for i in sets.indices { sets[i].moveSkill(id, to: kept) }
        }, then: {
            var became: UUID?
            guard attempt(.saved, { became = edit(&$0) }) else { return false }
            if let became, became != id { mergedSkillIds[id] = became }
            return true
        })
    }

    /// Whether `id` went in this run, so nothing may bring it back.
    func isGone(skillId id: UUID) -> Bool { goneSkillIds.contains(id) }

    /// The skill `id` became, when its labels were edited to match another.
    func mergedSkill(_ id: UUID) -> UUID? { mergedSkillIds[id] }

    @discardableResult
    public func setPrioritized(_ prioritized: Bool, skillId: UUID) -> Bool {
        attempt(.saved) { $0.setPrioritized(prioritized, skillId: skillId) }
    }

    /// "Clear saved topics": every saved record goes, practice not answered
    /// yet included; the saving choice is kept (clearing is not turning off).
    /// `undoClear` brings it all back until the app is left or the bank
    /// changes again (`StudyCopy.clearMessage` says when that is).
    public func clearSavedTopics() {
        var before = Cleared(data: data, transient: transient, pendingSets: pendingSets)
        for late in owed where late.answer.map({ $0.epoch == epoch }) ?? true { late.apply(&before.data) }
        cleared = nil
        defer { cleared = before }
        epoch += 1
        preferences.eraseOwed = true
        settleErase()
        data = StudyBankData()
        transient = StudyBankData()
        pendingSets = [:]
        owed = []
        pendingOwed = false
        before.loop = loop?.clear()
    }

    public var canUndoClear: Bool { cleared != nil }

    /// Put back everything the last "Clear saved topics" removed. False: the
    /// device couldn't save it; it is still cleared, and may be tried again.
    /// Answers that were being checked when it was cleared stay dropped.
    @discardableResult
    public func undoClear() -> Bool {
        guard let before = cleared else { return false }
        // An erase the store refused is called off with the clear.
        let owedErase = preferences.eraseOwed
        preferences.eraseOwed = false
        do {
            try store.save(before.data)
        } catch {
            preferences.eraseOwed = owedErase
            return false
        }
        data = before.data
        transient = before.transient
        // Saving may have been turned off since: practice on a topic that
        // isn't saved comes back for this run only (as in `setChoice`).
        let waiting = before.pendingSets[.saved] ?? []
        let staying = waiting.filter(mayStay)
        pendingSets = [.saved: staying, .transient: (before.pendingSets[.transient] ?? []) + waiting.filter { !mayStay($0) }]
        pendingOwed = !writePending(staying)
        if let days = before.loop { loop?.restore(days) }
        cleared = nil
        return true
    }

    /// The app was left, or the bank changed: the clear is final.
    public func endUndo() {
        cleared = nil
    }

    /// Finish an erase the store still owes. False: it refused again; what is
    /// on disk is never read or added to until it is gone.
    @discardableResult
    private func settleErase() -> Bool {
        guard preferences.eraseOwed else { return true }
        do {
            try store.deleteAll()
            preferences.eraseOwed = false
            return true
        } catch {
            return false
        }
    }

    /// Before "Delete my data" reaches the server: anything still in flight
    /// records nothing from now on.
    public func beginErase() {
        cleared = nil
        epoch += 1
    }

    /// "Delete my data" / reset: every record and both preferences.
    public func eraseAll() {
        clearSavedTopics()
        cleared = nil
        preferences.reset()
        saveChoice = .unset
        invitationHandled = false
        loop?.eraseAll()
    }

    // MARK: - Practice results

    /// Where a skill's results go: the saved shelf when the skill is saved,
    /// or saving is on (it is saved now); otherwise this run only.
    /// `messageId`: the chat answer it came from, whose skill may have other
    /// labels by now.
    public func shelf(for skill: CoachSkill, messageId: UUID? = nil) -> Shelf {
        let saved = messageId.map { isSaved(skill: skill, messageId: $0) } ?? isSaved(skill: skill)
        return saved || savesTopics ? .saved : .transient
    }

    /// The bank's id for `skill` on `shelf`, adding it there if needed (a
    /// skill saved outright, with no answer behind it).
    @discardableResult
    func ensureSkill(_ skill: CoachSkill, on shelf: Shelf, origin: StudySkill.Origin) -> UUID? {
        var id = bank(shelf).skill(matching: skill)?.id
        if id == nil { attempt(shelf) { id = $0.saveSkill(skill, now: now(), origin: origin) } }
        return id
    }

    /// Save one graded answer on `shelf`: its skill (if new), the questions,
    /// the attempt and the session, in ONE write keyed by the attempt's
    /// submission id. Throws `StudyBankError` when the device couldn't save
    /// it: nothing changed, on disk or here, and the same call may be made
    /// again. After an erase since `epoch` it saves nothing (`dropped`).
    @discardableResult
    public func commit(_ answer: StudyGradedAnswer, on shelf: Shelf, epoch: Int) throws -> StudyCommitOutcome {
        guard epoch == self.epoch else { return .dropped }
        var answer = answer
        answer.session?.updatedAt = now()
        // A discarded session never comes back; the result still counts.
        if let session = answer.session, removedSessionIds.contains(session.id) { answer.session = nil }
        var outcome = StudyCommitOutcome.dropped
        try mutate(shelf) {
            // A date from when this device's clock was ahead (spec §9 item 1).
            _ = $0.settleFutureDates(now: now())
            outcome = $0.commit(answer, now: now())
        }
        return outcome
    }

    /// The same for a sheet that may be closed before the student tries again
    /// (or before the grade comes): an answer the device refuses waits here
    /// too, and goes with the next write. It still throws, so that a sheet
    /// that is open can say so.
    func commitOrOwe(_ answer: StudyGradedAnswer, on shelf: Shelf, epoch: Int) throws {
        do {
            try commit(answer, on: shelf, epoch: epoch)
        } catch {
            let id = answer.attempt.submissionId
            if !owed.contains(where: { $0.answer?.submissionId == id }) {
                let at = now()
                owed.append(Owed(topic: answer.skill.map { ($0.skill, answer.source?.messageId) }, answer: (id, epoch)) {
                    $0.commit(answer, now: at)
                })
            }
            throw error
        }
    }

    /// Questions already written on a skill, newest first: the bank's, and
    /// those of practice still waiting for its first answer. Sent as `avoid`
    /// and dropped if they come back, so a new question is never a repeat.
    public func recentStems(skillId: UUID, skill: CoachSkill, limit: Int, on shelf: Shelf) -> [String] {
        let stored = bank(shelf)
        let key = StudyBankData.dedupeKey(subject: skill.subject, topic: skill.topic, skill: skill.skill)
        var items = stored.items.filter { $0.skillId == skillId }
        for set in pendingSets[shelf] ?? [] {
            let same = set.newSkill.map {
                StudyBankData.dedupeKey(subject: $0.skill.subject, topic: $0.skill.topic, skill: $0.skill.skill) == key
                    || stored.skill(matching: $0.skill)?.id == skillId
            } ?? false
            let known = Set(items.map(\.id))
            let waiting = set.items.filter { item in
                (item.skillId == skillId || (same && item.skillId == set.newSkill?.id)) && !known.contains(item.id)
            }
            items += waiting
        }
        return Array(items.sorted { $0.createdAt > $1.createdAt }.prefix(limit).map(\.question))
    }

    /// A reported item, or one Merc found wrong: out of every score.
    public func exclude(itemId: String, reported: Bool, epoch: Int) {
        guard epoch == self.epoch else { return }
        for shelf in [Shelf.saved, .transient] {
            mutateOrOwe(shelf) { bank in
                if reported { bank.markReported(itemId: itemId) } else { bank.markInvalidated(itemId: itemId) }
            }
        }
    }

    // MARK: - Sessions

    /// The progress of a session that is in the bank (its first answer put it
    /// there): position, answers held, results read. A discarded session
    /// never comes back (a grade still in flight when the student discarded
    /// it writes nothing), and questions removed from the bank meanwhile (a
    /// removed skill) stay out. False: not saved.
    @discardableResult
    public func saveSession(_ session: StudySession, on shelf: Shelf, epoch: Int) -> Bool {
        guard epoch == self.epoch, !removedSessionIds.contains(session.id),
              let stored = bank(shelf).session(id: session.id) else { return true }
        var session = session
        session.updatedAt = stored.updatedAt
        guard session != stored else { return true }   // nothing moved since the last write
        session.updatedAt = now()
        return attempt(shelf) { $0.storeSession(session) }
    }

    /// Keep practice that isn't all in the bank, so it can be picked up
    /// again; or let it go once it is (or is over). Questions on a skill that
    /// was removed meanwhile stay out. A set with questions still to come is
    /// kept whatever the bank has. False: it couldn't be kept.
    @discardableResult
    public func hold(_ set: PendingPracticeSet, on shelf: Shelf, epoch: Int) -> Bool {
        guard epoch == self.epoch, !removedSessionIds.contains(set.id) else { return true }
        var set = set
        set.session.updatedAt = now()
        let stored = bank(shelf)
        let known = Set(stored.skills.map(\.id) + [set.newSkill?.id].compactMap { $0 })
        set.dropSkills { !known.contains($0) }
        set.session.scope.skillIds.removeAll { !known.contains($0) }
        var inBank = false
        if var saved = stored.session(id: set.id), set.items.allSatisfy({ stored.item(id: $0.id) != nil }) {
            saved.updatedAt = set.session.updatedAt
            inBank = saved == set.session
        }
        let keep = set.session.isUnfinished && !set.isEmpty && (!inBank || set.job != nil)
        return updatePending(shelf) { sets in
            sets.removeAll { $0.id == set.id }
            if keep { sets.append(set) }
            // Room for the newest: the oldest nobody answered anything in
            // goes, never one with the student's answers.
            while sets.count > PendingPracticeSet.limit,
                  let oldest = sets.firstIndex(where: { $0.id != set.id && !$0.hasAnswers }) {
                sets.remove(at: oldest)
            }
        }
    }

    /// Practice waiting for an answer, by its session's id.
    public func pendingSet(id: UUID, on shelf: Shelf) -> PendingPracticeSet? {
        pendingSets[shelf]?.first { $0.id == id }
    }

    /// Questions of that set may still come (it was closed while they were
    /// being written).
    public func isStillWriting(id: UUID, on shelf: Shelf) -> Bool {
        pendingSet(id: id, on: shelf)?.job != nil
    }

    /// Discard. False: the device couldn't save that.
    @discardableResult
    public func removeSession(id: UUID) -> Bool {
        // The waiting copy first: the other way round, a crash in between
        // would bring the discarded session back from it.
        guard pendingFirst({ $0.removeAll { $0.id == id } }, then: {
            data.session(id: id) == nil || attempt(.saved) { $0.removeSession(id: id) }
        }) else { return false }
        removedSessionIds.insert(id)
        attempt(.transient) { $0.removeSession(id: id) }
        updatePending(.transient) { $0.removeAll { $0.id == id } }
        return true
    }

    /// Sessions to offer under "Unfinished practice", newest first: those in
    /// the bank and those waiting for their first answer.
    public var unfinishedSessions: [(StudySession, Shelf)] {
        [Shelf.saved, .transient].flatMap { shelf -> [(StudySession, Shelf)] in
            let pending = (pendingSets[shelf] ?? []).map(\.session)
            let stored = bank(shelf).sessions.filter { session in
                session.isUnfinished && !pending.contains { $0.id == session.id }
            }
            return (stored + pending).map { ($0, shelf) }
        }.sorted { $0.0.updatedAt > $1.0.updatedAt }
    }

    public func bank(_ shelf: Shelf) -> StudyBankData {
        shelf == .saved ? data : transient
    }

    // MARK: - Storage

    /// The only way the bank changes. The store goes first: `data` moves only
    /// once it is saved, so a refused write leaves both as they were.
    private func mutate(_ shelf: Shelf, _ change: (inout StudyBankData) -> Void) throws {
        switch shelf {
        case .saved:
            var next = data
            for late in owed where late.answer.map({ $0.epoch == epoch }) ?? true { late.apply(&next) }
            change(&next)
            if next != data {
                guard settleErase() else { throw StudyBankError.saveFailed("erase owed") }
                try store.save(next)
                // Only now: a refused write leaves the undo as it was.
                cleared = nil
                noteGone(from: data, to: next)
                let isNewSkill = next.skills.count > data.skills.count
                data = next
                if isNewSkill { telemetry?.report(.skillSaved) }
                tellLoop()
            }
            if !owed.isEmpty { owed = [] }
            if pendingOwed { updatePending(.saved) { _ in } }
        case .transient:
            var next = transient
            change(&next)
            if next != transient {
                cleared = nil
                noteGone(from: transient, to: next)
                transient = next
                tellLoop()
            }
        }
    }

    private func noteGone(from before: StudyBankData, to after: StudyBankData) {
        goneSkillIds.formUnion(before.skills.map(\.id))
        goneSkillIds.subtract(after.skills.map(\.id))
    }

    /// For a change a screen is waiting on: whether it was saved.
    @discardableResult
    private func attempt(_ shelf: Shelf, _ change: (inout StudyBankData) -> Void) -> Bool {
        do {
            try mutate(shelf, change)
            return true
        } catch {
            return false
        }
    }

    /// For a change nobody is waiting on: a refused one goes again later.
    private func mutateOrOwe(_ shelf: Shelf, topic: (skill: CoachSkill, messageId: UUID?)? = nil,
                             _ change: @escaping (inout StudyBankData) -> Void) {
        if !attempt(shelf, change) { owed.append(Owed(topic: topic, apply: change)) }
    }

    /// Change the practice waiting on `shelf`, for this run whatever the
    /// device says: false means the file couldn't follow yet (`pendingOwed`).
    @discardableResult
    private func updatePending(_ shelf: Shelf, _ change: (inout [PendingPracticeSet]) -> Void) -> Bool {
        let before = pendingSets[shelf] ?? []
        var next = before
        change(&next)
        let behind = shelf == .saved && pendingOwed
        guard next != before || behind else { return true }
        if next != before { cleared = nil }
        pendingSets[shelf] = next
        guard shelf == .saved else { return true }
        pendingOwed = !writePending(next)
        return !pendingOwed
    }

    private func writePending(_ sets: [PendingPracticeSet]) -> Bool {
        settleErase() && (try? store.savePending(sets)) != nil
    }

    /// One change to the waiting practice and the bank, the practice first.
    /// False: one was refused, and both are as they were.
    private func pendingFirst(_ change: (inout [PendingPracticeSet]) -> Void, then changeBank: () -> Bool) -> Bool {
        let before = pendingSets[.saved] ?? []
        var next = before
        change(&next)
        if next != before {
            guard writePending(next) else { return false }
            pendingSets[.saved] = next
            pendingOwed = false
        }
        guard changeBank() else {
            if next != before { updatePending(.saved) { $0 = before } }
            return false
        }
        return true
    }
}

/// A practice sheet's results (Ask's "Practice this", Study's single-skill
/// practice): saved when the skill is, else for this run only.
@MainActor
final class StudyResultRecorder: PracticeResultRecording {
    private weak var bank: StudyBankModel?
    private let skill: CoachSkill
    private let sourceMessageId: UUID?
    private let sourceConversationId: UUID?
    private let epoch: Int

    init(bank: StudyBankModel, skill: CoachSkill, sourceMessageId: UUID?, sourceConversationId: UUID?, epoch: Int) {
        self.bank = bank
        self.skill = skill
        self.sourceMessageId = sourceMessageId
        self.sourceConversationId = sourceConversationId
        self.epoch = epoch
    }

    var savesResults: Bool {
        guard let bank else { return false }
        return bank.shelf(for: skill, messageId: sourceMessageId) == .saved && bank.isPersistent
    }

    func record(_ attempt: PracticeAttempt) throws {
        guard let bank, bank.epoch == epoch else { return }
        let shelf = bank.shelf(for: skill, messageId: sourceMessageId)
        let origin: StudySkill.Origin = [.study, .review].contains(attempt.launchSource) ? .topic : .chat
        let new = PendingStudySkill(skill: skill, origin: origin)
        var item = attempt.item.map { StudyItem(practice: $0, skillId: new.id, sourceMessageId: sourceMessageId,
                                                createdAt: attempt.submittedAt) }
        item?.checked = attempt.checked
        item?.steps = attempt.steps
        let record = StudyAttempt(itemId: attempt.itemId, skillId: new.id,
                                  submissionId: attempt.submissionId ?? "item:\(attempt.itemId)",
                                  at: attempt.submittedAt, correct: attempt.correct, isFirst: true,
                                  serverEligible: attempt.eligible, origin: attempt.origin, reason: attempt.reason)
        let source = sourceMessageId.map { StudyGradedAnswer.Source(messageId: $0, conversationId: sourceConversationId) }
        try bank.commitOrOwe(StudyGradedAnswer(attempt: record, items: [item].compactMap { $0 }, skill: new,
                                               source: source, excluded: attempt.excluded),
                             on: shelf, epoch: epoch)
    }

    var isCurrent: Bool { bank.map { $0.epoch == epoch } ?? true }

    func exclude(itemId: String) {
        bank?.exclude(itemId: itemId, reported: true, epoch: epoch)
    }
}

extension StudyItem {
    /// Cache a served item (its sealed token, never a key).
    public init(practice item: PracticeItem, skillId: UUID, sourceMessageId: UUID?, createdAt: Date) {
        self.init(id: item.itemId, skillId: skillId, sourceMessageId: sourceMessageId, question: item.question,
                  responseType: item.responseType.rawValue,
                  choices: item.choices.map { StudyChoice(id: $0.id, label: $0.label) },
                  unit: item.unit, itemToken: item.itemToken, origin: item.origin, genVersion: 1,
                  createdAt: createdAt)
    }

    /// Back to what the practice screens show.
    public var practiceItem: PracticeItem? {
        guard let type = PracticeResponseType(rawValue: responseType) else { return nil }
        return PracticeItem(itemToken: itemToken, itemId: id, origin: origin, responseType: type, question: question,
                            choices: choices.map { CoachChoice(id: $0.id, label: $0.label) }, unit: unit)
    }
}
