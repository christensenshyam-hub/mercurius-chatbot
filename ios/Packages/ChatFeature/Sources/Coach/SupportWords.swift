import Foundation

/// Words that keep "Before I show you: where are you on this?" away from
/// someone who may be hurt or in a dark place. They only decide whether a
/// reply waits behind one tap: the server decides what gets help
/// (`lib/crisisSignal.js`, `safety_v1`). So they are wide on purpose, and
/// "suicide in Hamlet" counts: the only cost is an answer shown at once.
enum SupportWords {
    /// A message that may be about being hurt, or about not wanting to go on.
    /// Holds at least what `CRISIS_PATTERNS` in `lib/crisisSignal.js` matches.
    static func mayNeedSupport(_ text: String) -> Bool { matches(needs, bare(text)) }

    /// A reply that names a helpline, sends the student to a person, or
    /// answers something they told.
    static func offersHelp(_ reply: String) -> Bool { matches(helps, bare(reply)) }

    /// Lowercase, no apostrophes ("don't", "don’t" and "dont" are one word)
    /// or emphasis marks, one space. Quoted words stay.
    private static func bare(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "['’‘`*_]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func matches(_ patterns: [String], _ text: String) -> Bool {
        patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private static let needs = [
        // Not wanting to live.
        #"suicid|\bk[my]s\b|unaliv|\b(?:kill|end|hurt|harm|burn|cut|starv|hat|injur|punish)\w* (?:my|him|her|them|your|one) ?sel"#,
        #"\b(?:end|tak|took)\w* (?:my|his|her|their|your|ones) (?:own )?li(?:fe|ves)\b|\bend\w* it all\b|\bself[- ]?harm"#,
        #"\b(?:i|im|ive|id|to|wanna|gonna|and|better off|wish|hope|rather) (?:\w+ ){0,3}(?:die|dying|dead)\b|\bdying\b|\bthoughts (?:of|about) (?:\w+ )?death\b|\bend(?:ing)? things\b"#,
        #"\b(?:dont|do not|didnt|never|not) (?:\w+ )?(?:want(?:ed)? to|wanna) (?:live|exist|wake up|go on|be (?:here|alive|born))\b"#,
        #"\breasons? (?:for me )?(?:to|for) (?:live|living|keep|go on|going on|be alive|being alive)\b|\bpoint (?:of|in|to) (?:life|living|being|going on|anything|trying)\b"#,
        #"\bwithout me\b|\bborn\b.{0,20}\bwish\b|\bwish\b.{0,20}\bborn\b|\bdisappear forever\b|\bmake it (?:all )?stop\b|\b(?:get|gets) better\b"#,
        // Feeling it.
        #"\b(?:hopeless|worthless|lonely|alone|unloved|unwanted|numb|crying|scared|terrified|afraid|anxious|anxiety|panic attacks?)\b|(?<!great )\bdepress(?:ed|ion)\b"#,
        #"\b(?:hates?|likes?|loves?|cares? about|wants?|understands?|ignores?|talks? to) me\b|\bhate my life\b|\bcant (?:go on|take (?:it|this)|do this any ?more)\b|\bgiv(?:e|ing) up on\b|\bno (?:real )?friends\b"#,
        // Being hurt.
        #"abus|molest|\brap(?:e|ed|es|ing|ist)\b|assault|\bgrop(?:e|ed|es|ing)\b|incest|traffick|sextort|blackmail|\bnudes?\b|\bbull(?:y|ied|ies|ying)\b"#,
        #"\b(?:beat|hit|hurt|touch|chok|slap|punch|kick|shov|push|grab|kiss|threaten|harass|stalk|forc|scar|kill|burn|bit|follow|scream(?:s|ed|ing)? at|yell(?:s|ed|ing)? at|laugh(?:s|ed|ing)? at|pick(?:s|ed|ing)? on|fun of)\w* (?:me|us|you|someone|somebody|him|her|them)\b"#,
        #"\bunsafe\b|\b(?:not|arent|isnt|am i|im|feel|be|stay|get) safe\b|\bgroom(?:ed|ing)\b|\b(?:happened|did)\b.{0,20}\b(?:at home|to me|to us)\b"#,
        #"\b(?:step ?(?:dad|mom|father|mother|brother|sister|parent)s?|uncles?|boyfriends?|girlfriends?)\b"#,
        #"\b(?:tell|talk to|told) (?:someone|somebody|anyone|anybody|no one|nobody)\b|\bnot to tell\b|\b(?:ask|tell) you something\b"#,
        // Danger to the body, and leaving home.
        #"overdos|\bpills\b|\btylenol\b|\bibuprofen\b|\badvil\b|\bbleach\b|\bwithout (?:eating|food)\b|\bhid(?:e|ing) (?:\w+ )?(?:cuts?|scars?|bruises?)\b|\bnoose\b|\blethal\b|\bpainless|anorexi|bulimi|\beating disorder|\bpurging\b|\bpregnant\b"#,
        #"\brun(?:ning)? away\b|\bran away\b|\bkicked (?:me )?out\b|\bhomeless\b"#,
        // Spanish, the plainest: the rest of this is English only.
        #"\bmatarme\b|\bmorir(?:me)?\b|\bme (?:pega|toca|golpea|lastima)n?\b"#,
    ]

    private static let helps = [
        #"\b988\b|\b741741\b|\b911\b|\b1[- (]{1,2}8\d\d\b|\bhot ?lines?\b|\bhelp ?lines?\b|\blifeline\b|\bcrisis (?:text|line|counsel|support|cent)|\bchildhelp\b|\bsamaritans\b|\brainn\b|\btrevor project\b|\bpoison control\b|\bemergency services\b"#,
        #"\btrusted (?:adult|grown|person|friend|teacher|relative|family)|\b(?:adults?|grown-?ups?|someone|somebody|person|people|friend|teacher) (?:(?:that|who|whom) )?you (?:can )?(?:trust|feel safe with)\b"#,
        #"\bcounsel(?:l)?ors?\b|\btherapists?\b|\bsocial workers?\b"#,
        #"\bnot your fault\b|\bare you safe\b|\b(?:dont|do not|didnt) deserve\b|\bdeserve (?:help|support|to (?:feel|be) safe)\b"#,
        #"\bsorry\b.{0,20}\byou(?:re| are|ve been| have been| feel)\b|\bsorry (?:(?:that|this|it|to hear) ?){1,2}(?:s|is|has|happened)\b|\b(?:glad|thank you|thanks)\b.{0,12}\b(?:told|telling|shared|sharing|reached)\b"#,
    ]
}

/// Whether a message is a problem or a question about something, not a
/// statement about the student. Anything unsure is not: then the answer
/// simply shows.
enum ProblemText {
    static func looksLikeOne(_ text: String) -> Bool {
        // The start is enough, as in `AttemptDetector`: a pasted essay costs nothing.
        let text = String(text.prefix(2_000)).lowercased()
            .replacingOccurrences(of: "[’‘`]", with: "'", options: .regularExpression)
            // Words quoted from a worksheet aren't the student's.
            .replacingOccurrences(of: #"["“][^"”]*["”]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // Something to work out is a problem whoever tells it.
        if matches(equation, text) { return true }
        let rest = text.replacingOccurrences(of: asking, with: " ", options: .regularExpression)
        return !matches(aboutSelf, rest) && (matches(question, rest) || matches(task, rest) || matches(sum, rest))
    }

    /// The ways of asking that say nothing about the student. Not "how do I"
    /// by itself: only with something schoolwork asks for.
    private static let asking = [
        #"\b(?:can|could|would|will) (?:you|u)(?: please| pls)? (?:help me(?: with| to)?|(?:tell|show|explain to|teach|give) me)\b"#,
        #"\bhelp me(?: with| to)?\b|\bi (?:need|want|have|would like|am trying|'m trying)(?: some)?(?: help)? (?:to|with|on)?\b(?= ?(?:\#(verbs))\b)|\bi'm trying to\b(?= ?(?:\#(verbs))\b)"#,
        #"\bi need help(?: with| on)?\b(?= \w)|\bi have (?:a|one|another) (?:quick )?question\b"#,
        #"\bi'?m (?:studying|learning about|working on)\b|\bmy teacher (?:said|says|asked|wants)\b"#,
        #"\bi (?:don't|dont|do not|can't|cant) (?:get|understand|remember)\b|\bi'?m (?:stuck|confused|lost) (?:on|with|about)\b"#,
        #"\bhow (?:do|can|would|should|could) i\b(?= (?:\#(verbs))\b)"#,
        #"\bmy (?:\w+ )?(?:homework|hw|worksheet|assignment|textbook|notes|quiz|test|exam|essay|lab)\b"#,
    ].joined(separator: "|")

    /// "I", "me", "my". Not World War I, type I or meiosis I.
    private static let aboutSelf =
        #"(?<!\b(?:war|type|part|unit|act|phase|stage|class|title|article|meiosis|prophase|metaphase|anaphase|telophase|calculus|algebra|elizabeth|charles|james) )\bi\b|\b(?:im|ive|me|my|mine|myself)\b"#

    private static let verbs =
        "solve|find|calculate|compute|evaluate|simplify|factor|graph|differentiate|integrate|convert|balance|prove|derive|determine|estimate|round|expand|translate|conjugate|explain|define|describe|compare|contrast|summarize|analyze|identify|classify|label|list|outline|understand|write|cite|solving|finding|calculating|simplifying|factoring|graphing|balancing|integrating"

    private static let task = #"\b(?:"# + verbs + #"|derivative of|integral of)\b (?=\S)"#

    /// A question word with something after it, or a yes/no question.
    private static let question =
        #"\b(?:what|what's|whats|why|how|how's|when|where|which|who|who's|whose|whom)\b \S|\b(?:is|are|was|were|do|does|did|has|have|can|could|will|would|should) (?!(?:you|u|it|this|that)\b)\w+ [^?]*\?"#

    /// "12 x 14", "15% of 80".
    private static let sum = #"\d\s*(?:[+*/×÷^−-]|x)\s*\d|\d ?% of \d"#

    private static let equation = #"[\w)²³]\s*[=<>≤≥]\s*[-+−(]?\s*\w"#

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
