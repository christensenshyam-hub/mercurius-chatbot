import Foundation

extension StudyBankData {
    /// What the student sees as their topics, each once: `saved` is this
    /// bank with the run's answers on its topics added, `unsaved` the run's
    /// other topics that have answers. In memory only. The Progress screen,
    /// the reviews it names and the achievements all read this, so they
    /// can't disagree.
    ///
    /// A topic of the run is a saved one when subject and name match. With no
    /// subject on one side, the name is enough if only one topic on the other
    /// side has it (as in `mergingTypedTwins`).
    public func shown(with run: StudyBankData) -> (saved: StudyBankData, unsaved: StudyBankData) {
        var saved = mergingTypedTwins()
        var rest = run.mergingTypedTwins()
        let runNames = Dictionary(grouping: rest.skills) { Self.normalize($0.displayName) }.mapValues(\.count)
        for skill in rest.skills {
            let name = Self.normalize(skill.displayName)
            guard let twin = saved.shownTwin(of: skill, name: name, isOnlyOne: runNames[name] == 1) else { continue }
            saved.addAnswers(on: skill.id, of: rest, to: twin)
            rest.removeSkill(id: skill.id)
        }
        rest.skills.removeAll { skill in !rest.attempts.contains { $0.skillId == skill.id } }
        return (saved, rest)
    }

    private func shownTwin(of skill: StudySkill, name: String, isOnlyOne: Bool) -> UUID? {
        if let same = skills.first(where: { $0.dedupeKey == skill.dedupeKey }) { return same.id }
        let named = skills.filter { Self.normalize($0.displayName) == name }
        guard skill.assigned else { return named.count == 1 ? named[0].id : nil }
        let filed = named.filter { $0.subject == skill.subject }
        if filed.count == 1 { return filed[0].id }
        return named.count == 1 && !named[0].assigned && isOnlyOne ? named[0].id : nil
    }

    private mutating func addAnswers(on id: UUID, of run: StudyBankData, to target: UUID) {
        upsertItems(run.items.filter { $0.skillId == id }.map { item in
            var item = item
            item.skillId = target
            return item
        })
        for var attempt in run.attempts(skillId: id) {
            attempt.skillId = target
            recordAttempt(attempt)
        }
    }
}
