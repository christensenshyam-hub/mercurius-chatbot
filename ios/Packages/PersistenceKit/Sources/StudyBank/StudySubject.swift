import Foundation

/// The subjects a saved topic can be filed under: one fixed list, so the
/// same topic can't land under two names (R2 fixes, section 3 item 5; the
/// preview filed two AI questions under "AI literacy" and "Digital
/// literacy"). The server holds the same list (`lib/coach/subjects.js`);
/// `tests/fixtures/r2-fixes/subject-cases.json` is replayed by both sides.
///
/// It lives in PersistenceKit, not StudyFeature, because the rules that save
/// and read a skill (`StudyBankData`, the records) are here and every one of
/// them goes through `canonical`.
public enum StudySubject: String, CaseIterable, Codable, Sendable, Identifiable {
    case math = "Math"
    case biology = "Biology"
    case chemistry = "Chemistry"
    case physics = "Physics"
    case earthScience = "Earth and environmental science"
    case computerScience = "Computer science"
    case aiLiteracy = "AI literacy"
    case english = "English"
    case history = "History"
    case geography = "Geography"
    case economics = "Economics"
    case government = "Government and civics"
    case psychology = "Psychology"
    case worldLanguages = "World languages"
    case artAndMusic = "Art and music"
    case health = "Health"
    /// Anything the list doesn't name.
    case other = "Other"

    public var id: String { rawValue }

    /// The one way a subject is named: a name on the list is itself, a known
    /// other name is its subject ("AP Calculus" is Math), anything else is
    /// `other`. Level words ("AP", "II") are dropped one at a time until a
    /// name fits. Never a partial match: "Math history" is Other, not a guess.
    public static func canonical(_ raw: String) -> StudySubject {
        var name = nameKey(raw)
        while true {
            if let subject = byName[name] { return subject }
            if let lead = leading.first(where: { name.hasPrefix($0 + " ") }) {
                name.removeFirst(lead.count + 1)
            } else if let space = name.lastIndex(of: " "), isTrailing(name[name.index(after: space)...]) {
                name = String(name[..<space])
            } else {
                return .other
            }
        }
    }

    /// Lowercase, no accents, "&" is "and", periods and apostrophes dropped,
    /// other punctuation is a space (the server's `normalize`).
    static func nameKey(_ raw: String) -> String {
        let folded = raw.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        for scalar in folded.unicodeScalars {
            switch scalar {
            case "a"..."z", "0"..."9": out.unicodeScalars.append(scalar)
            case "&": out += " and "
            case ".", "'", "’": break
            default: out += " "
            }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    // Words that say which level a course is, not what it is about.
    private static let leading = ["ap", "pre ap", "ib", "honors", "honours", "accelerated", "advanced", "intermediate",
                                  "introductory", "intro to", "introduction to", "fundamentals of", "general", "basic",
                                  "college", "high school", "gcse", "igcse", "a level", "regents"]
    private static let trailing: Set<String> = ["ab", "bc", "hl", "sl", "i", "ii", "iii", "iv", "honors", "honours",
                                                "class", "course", "basics"]

    private static func isTrailing(_ word: Substring) -> Bool {
        trailing.contains(String(word)) || (1...3).contains(word.count) && word.allSatisfy { ("0"..."9").contains($0) }
    }

    /// Other names for each subject, as `nameKey` writes them.
    static let aliases: [(StudySubject, [String])] = [
        (.math, ["maths", "mathematics", "arithmetic", "algebra", "prealgebra", "pre algebra", "linear algebra",
                 "geometry", "trigonometry", "trig", "precalculus", "pre calculus", "precalc", "calculus", "calc",
                 "multivariable calculus", "statistics", "stats", "probability", "probability and statistics",
                 "statistics and probability", "discrete math"]),
        (.biology, ["bio", "life science", "life sciences", "cell biology", "molecular biology", "genetics",
                    "botany", "zoology", "microbiology", "marine biology"]),
        (.chemistry, ["chem", "organic chemistry", "inorganic chemistry", "biochemistry"]),
        (.physics, ["mechanics", "electricity and magnetism", "physics c mechanics",
                    "physics c electricity and magnetism"]),
        (.earthScience, ["earth science", "earth and space science", "environmental science",
                         "environmental studies", "geology", "astronomy", "meteorology", "oceanography", "ecology",
                         "climate science"]),
        (.computerScience, ["cs", "comp sci", "computer science a", "computer science principles", "computing",
                            "programming", "computer programming", "coding", "software engineering",
                            "information technology", "robotics", "data science", "cybersecurity"]),
        (.aiLiteracy, ["ai", "artificial intelligence", "machine learning", "generative ai", "ai basics",
                       "ai ethics", "ai and media literacy", "digital literacy", "digital citizenship",
                       "media literacy", "information literacy", "technology literacy"]),
        (.english, ["ela", "language arts", "english language arts", "english language", "english literature",
                    "english lit", "english language and composition", "english literature and composition",
                    "literature", "american literature", "british literature", "world literature", "reading",
                    "writing", "composition", "grammar", "poetry", "creative writing"]),
        (.history, ["us history", "united states history", "american history", "apush", "world history",
                    "world history modern", "european history", "ancient history", "modern history", "art history",
                    "social studies"]),
        (.geography, ["human geography", "physical geography", "world geography"]),
        (.economics, ["econ", "microeconomics", "macroeconomics", "finance", "personal finance", "business"]),
        (.government, ["government", "civics", "us government", "american government", "politics",
                       "political science", "government and politics", "us government and politics",
                       "united states government and politics", "comparative government and politics", "law"]),
        (.psychology, ["psych"]),
        (.worldLanguages, ["foreign language", "foreign languages", "world language", "languages", "spanish",
                           "french", "german", "latin", "italian", "portuguese", "russian", "chinese", "mandarin",
                           "japanese", "korean", "arabic", "hebrew", "hindi", "american sign language", "asl",
                           "spanish language", "spanish language and culture", "spanish literature and culture",
                           "french language and culture", "german language and culture",
                           "italian language and culture", "chinese language and culture",
                           "japanese language and culture"]),
        (.artAndMusic, ["art", "arts", "fine arts", "visual art", "visual arts", "studio art", "drawing",
                        "painting", "photography", "music", "music theory", "theater", "theatre", "drama", "dance",
                        "film"]),
        (.health, ["health science", "health education", "physical education", "pe", "nutrition", "anatomy",
                   "anatomy and physiology", "medicine"]),
        (.other, []),
    ]

    private static let byName: [String: StudySubject] = {
        var out: [String: StudySubject] = [:]
        for subject in allCases { out[nameKey(subject.rawValue)] = subject }
        for (subject, names) in aliases {
            for name in names { out[name] = subject }
        }
        return out
    }()
}

/// A skill's labels as they are filed.
struct StudyLabels: Equatable {
    let subject: StudySubject
    let topic: String
    let skill: String
    /// The subject as it was written, when that says something the list
    /// doesn't ("AP Calculus", "Photosynthesis"): sent with a practice
    /// request so the questions fit the course, never shown as a subject.
    let course: String?

    init(subject raw: String, topic: String, skill: String, course: String? = nil) {
        let subject = StudySubject.canonical(raw)
        let name = StudySubject.nameKey(raw)
        let written = name == StudySubject.nameKey(subject.rawValue) || StudyBankData.vagueSubjects.contains(name)
            ? nil : raw
        self.subject = subject
        self.course = course ?? written
        self.skill = skill
        // One phrase and nothing narrower ("Photosynthesis"): it stays
        // readable as the topic once the subject is one from the list.
        let empty = StudyBankData.normalize(topic).isEmpty && StudyBankData.normalize(skill).isEmpty
        self.topic = empty ? (self.course ?? topic) : topic
    }

    /// Normalized subject + topic + skill: what makes two rows one skill.
    var dedupeKey: String {
        [subject.rawValue, topic, skill].map(StudyBankData.normalize).joined(separator: "|")
    }
}

/// A `dedupeKey` read back into its three normalized parts.
struct StudyKey: Equatable {
    let subject: Substring
    let topic: Substring
    let skill: Substring

    /// (`normalize` leaves no "|" in a part.)
    init(_ dedupeKey: String) {
        let parts = dedupeKey.split(separator: "|", omittingEmptySubsequences: false)
        subject = parts.first ?? ""
        topic = parts.count > 1 ? parts[1] : ""
        skill = parts.count > 2 ? parts[2] : ""
    }

    private var isOther: Bool { subject == Self.other }
    private static let other = StudyBankData.normalize(StudySubject.other.rawValue)

    /// What a list shows it as.
    var name: Substring { !skill.isEmpty ? skill : !topic.isEmpty ? topic : subject }

    /// One phrase that names no subject on the list ("Photosynthesis").
    var isPhrase: Bool { isOther && skill.isEmpty && !topic.isEmpty }

    /// Whether this is `full` with parts left out, as a typed topic has them:
    /// a subject and a skill ("Chemistry, limiting reactants"), or a phrase
    /// that is `full`'s topic or skill. Never a subject alone ("Chemistry"),
    /// and never two things under Other, where one skill name can belong to
    /// two courses.
    func isShort(for full: StudyKey) -> Bool {
        guard !full.isOther else { return false }
        if isPhrase { return topic == full.topic || topic == full.skill }
        return subject == full.subject && topic.isEmpty && !skill.isEmpty && skill == full.skill && !full.topic.isEmpty
    }
}
