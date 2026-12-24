import Foundation
import NetworkingKit
import PersistenceKit

/// A handful of ORIGINAL starter topics (spec §7) for a student with no
/// saved history. Written for Mercurius; no official exam content, unit
/// numbers, affiliation or coverage claims.
public struct StarterTopic: Equatable, Sendable, Identifiable {
    public let course: String
    public let skill: CoachSkill

    public var id: String { StudyBankData.dedupeKey(subject: skill.subject, topic: skill.topic, skill: skill.skill) }
}

public enum StarterTopics {
    public static let all: [StarterTopic] = [
        topic("AP Calculus", "Derivatives", "Chain rule",
              "Differentiate a function built from one function inside another."),
        topic("AP Calculus", "Integrals", "u-substitution",
              "Evaluate an integral by substituting for an inner expression."),
        topic("Chemistry", "Stoichiometry", "Limiting reactants",
              "Find product yield from the starting amounts of two reactants."),
        topic("Chemistry", "Gases", "Ideal gas law",
              "Relate pressure, volume, temperature and amount of a gas."),
        topic("Psychology", "Memory", "Encoding and retrieval",
              "Explain how information is stored and recalled, with an example."),
        topic("Psychology", "Research methods", "Correlation and causation",
              "Decide what a study design can and cannot show."),
        topic("US History", "Founding era", "Federalists and Anti-Federalists",
              "Compare the arguments for and against ratifying the Constitution."),
        topic("US History", "Reconstruction", "Reconstruction amendments",
              "Identify what the 13th, 14th and 15th Amendments changed."),
        topic("Biology", "Energy in cells", "Cellular respiration",
              "Trace how cells release energy from glucose."),
        topic("Biology", "Genetics", "Punnett squares",
              "Predict offspring ratios from parents' genotypes."),
        topic("Human Geography", "Population", "Demographic transition model",
              "Place a country in a stage from its birth and death rates."),
        topic("Human Geography", "Cities", "Central place theory",
              "Explain how settlement size relates to the services offered."),
    ]

    private static func topic(_ course: String, _ topic: String, _ skill: String, _ objective: String) -> StarterTopic {
        StarterTopic(course: course, skill: CoachSkill(subject: course, topic: topic, skill: skill, objective: objective))
    }
}

/// "Choose a topic": free text such as "AP Chemistry, limiting reactants"
/// parsed on the device into a skill payload (spec §7). Nothing is guessed
/// beyond the words typed: no unit numbers, no invented subject.
public enum TopicParser {
    /// Words that name a subject when typed alone or first.
    static let subjects: [(String, String)] = [
        ("ap calculus ab", "AP Calculus AB"), ("ap calculus bc", "AP Calculus BC"), ("ap calculus", "AP Calculus"),
        ("calculus", "Calculus"), ("precalculus", "Precalculus"), ("algebra", "Algebra"), ("geometry", "Geometry"),
        ("statistics", "Statistics"), ("ap statistics", "AP Statistics"),
        ("ap chemistry", "AP Chemistry"), ("chemistry", "Chemistry"),
        ("ap biology", "AP Biology"), ("biology", "Biology"),
        ("ap physics", "AP Physics"), ("physics", "Physics"),
        ("ap psychology", "AP Psychology"), ("psychology", "Psychology"),
        ("ap us history", "AP US History"), ("apush", "AP US History"), ("us history", "US History"),
        ("world history", "World History"), ("ap world history", "AP World History"),
        ("ap human geography", "AP Human Geography"), ("human geography", "Human Geography"),
        ("economics", "Economics"), ("english", "English"), ("literature", "Literature"),
        ("government", "Government"), ("environmental science", "Environmental Science"),
    ]

    /// Nil when there is nothing usable (empty, or only punctuation).
    public static func parse(_ raw: String) -> CoachSkill? {
        let text = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard StudyBankData.normalize(text).count >= 2 else { return nil }
        let separators: [String] = [",", ":", " - ", " — ", " – ", ";", "/"]
        var parts: [String] = [text]
        for separator in separators where text.contains(separator) {
            let split = text.components(separatedBy: separator)
            let head = split[0]
            let tail = split.dropFirst().joined(separator: separator)
            parts = [head, tail]
            break
        }
        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) }
            .filter { !$0.isEmpty }
        let subject: String
        let rest: String
        if parts.count >= 2 {
            subject = known(parts[0]) ?? capitalizedFirst(parts[0])
            rest = parts[1]
        } else if let (name, remainder) = leadingSubject(parts.first ?? text) {
            subject = name
            rest = remainder
        } else {
            // No subject named: the phrase is the subject (the student can
            // edit it); nothing narrower is invented.
            subject = capitalizedFirst(parts.first ?? text)
            rest = ""
        }
        let skill = capitalizedFirst(rest)
        let objective = skill.isEmpty
            ? "Practice core ideas in \(subject)."
            : "Practice \(skill.lowercased()) in \(subject)."
        return CoachSkill(subject: String(subject.prefix(120)), topic: "", skill: String(skill.prefix(120)),
                          objective: String(objective.prefix(300)))
    }

    /// A typed topic that names a person or a school detail (spec §6: the
    /// bank never keeps personal names or school details): an email, a phone
    /// number, a title and a name ("Mr. Rivera's chemistry quiz"), a named
    /// school, "my teacher", a class period. Such a topic is still practiced
    /// (the student asked for it), but only for this run: it is never saved
    /// on the device. The server's card rules (lib/coach/card.js) are
    /// narrower because a card's skill is written by Merc, not typed.
    public static func hasPersonalDetails(_ skill: CoachSkill) -> Bool {
        let text = [skill.subject, skill.topic, skill.skill, skill.objective].joined(separator: " \n ")
        let range = NSRange(text.startIndex..., in: text)
        return personalPatterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    private static let personalPatterns: [NSRegularExpression] = [
        #"[A-Z0-9._%+-]+@[A-Z0-9-]+\.[A-Z]"#,
        #"(?:\+?\d[\s.-]?)?\(?\b\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}\b"#,
        #"\b(?:Mr|Mrs|Ms|Mx|Miss|Coach|Sr|Sra)\.?\s+[A-Z][a-z]+|\b(?i:mr|mrs|ms|mx)\.\s*[a-z]+"#,
        #"\b(?:high|middle|elementary|junior high|primary|secondary|charter|prep|preparatory)\s+school\b"#,
        #"\b(?:school district|homeroom)\b|\b(?:class|school)\s+period\s*\d\b|\b\d(?:st|nd|rd|th)\s+period\b"#,
        #"\b(?:my|our)\s+(?:teacher|teachers|class|classmates?|school|tutor)\b"#,
    ].compactMap { pattern in
        // Titles are case-sensitive ("Mr. Rivera", not "mr rivera"); the rest
        // ignore case.
        let caseSensitive = pattern.contains("Mr|Mrs")
        return try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
    }

    static func known(_ phrase: String) -> String? {
        let key = StudyBankData.normalize(phrase)
        return subjects.first { $0.0 == key }?.1
    }

    /// "chemistry limiting reactants" → ("Chemistry", "limiting reactants").
    static func leadingSubject(_ phrase: String) -> (String, String)? {
        let key = StudyBankData.normalize(phrase)
        for (name, label) in subjects.sorted(by: { $0.0.count > $1.0.count }) {
            if key == name { return (label, "") }
            if key.hasPrefix(name + " ") {
                let words = phrase.split(separator: " ")
                let count = name.split(separator: " ").count
                guard words.count > count else { return (label, "") }
                return (label, words.dropFirst(count).joined(separator: " "))
            }
        }
        return nil
    }

    static func capitalizedFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return first.uppercased() + trimmed.dropFirst()
    }
}
