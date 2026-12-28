import Foundation

/// What a typed message asks for, read the way the server reads it
/// (lib/coach/intent.js; the patterns below are that file's, verbatim, and
/// CoachIntentContractTests keeps them equal). The composer uses it so a
/// short "Just show me the steps", "let me figure it out" or "thanks" typed
/// while a card is open goes as a new turn the server routes itself (direct
/// help, guided, no card) instead of being bound to the card as an answer
/// (spec §5.1, §5.5, §5.6 "Moving on").
enum CoachIntent {
    /// lib/coach/intent.js SHOW_STEPS_RE
    static let showStepsPattern = #"\b(?:show|give|walk) (?:me )?(?:all )?(?:the |your )?(?:steps|working|work|full solution)\b|\bstep[- ]by[- ]step\b|\bshow (?:me )?how (?:you|to) (?:got|get|solved?) (?:it|that|this)\b"#
    /// lib/coach/intent.js EXPLAIN_SIMPLY_RE
    static let explainSimplyPattern = #"\bexplain (?:it |that |this )?(?:simply|more simply|simpler|like i'?m (?:5|five|a kid))\b|\b(?:simpler|easier) (?:explanation|version|words)\b|\bin (?:plain|simple) (?:english|words)\b|\bexplain (?:it |that |this )?directly\b"#
    /// lib/coach/intent.js JUST_ANSWER_RE
    static let justAnswerPattern = #"\bjust (?:the|give me the|tell me the|want the|need the) (?:final )?answer\b|\b(?:answer|result) only\b|\bjust (?:give|tell) me (?:it|the answer)\b|(?:^|[,;:.!-] ?|\band )(?:please )?no (?:more )?(?:questions?|quiz(?:zing)?)(?: please)?[.!]*$|\bskip the (?:question|quiz)\b|(?:^|[,;:.!-] ?|\band )(?:please )?don'?t (?:quiz|ask) me(?: (?:any )?(?:questions?|anything))?(?: please)?[.!]*$"#
    /// lib/coach/intent.js GUIDE_RE
    static let guidePattern = #"\bwithout (?:showing|giving|telling|revealing) (?:me )?(?:the |my |your )?(?:answer|solution|result)\b|\b(?:don'?t|do not|dont) (?:just )?(?:tell|give|show) me (?:the |my )?(?:answer|solution|result)\b|\blet me (?:figure|work) (?:it |this |that )?out\b|\blet me (?:try|solve|do) (?:it |this |that )?(?:myself|on my own|by myself|first)\b|\bi (?:want|wanna|'d like) to (?:solve|figure out|work out|do) (?:it|this|that) (?:myself|on my own|by myself)\b|\bguide me (?:first|without)\b|\bhints? only\b|\bonly (?:a )?hints?\b|\bjust (?:a |give me a )?hint\b"#
    /// lib/coach/intent.js GREETING_RE
    static let greetingPattern = #"^(?:hi|hey|hello|yo|sup|hiya|howdy|good (?:morning|afternoon|evening)|thanks|thank you|thx|ty|ok(?:ay)?|cool|bye|goodbye|see ya|gn|good night)(?: (?:merc|mercurius|there|so much|a lot))?[\s!.?😊🙂👋]*$"#

    private static let compiled: [NSRegularExpression] = [
        showStepsPattern, explainSimplyPattern, justAnswerPattern, guidePattern, greetingPattern,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// lib/coach/intent.js norm(): lower case, curly quotes and backticks to
    /// ', runs of whitespace to one space, trimmed.
    static func normalized(_ text: String) -> String {
        var t = text.lowercased()
        for quote in ["\u{2019}", "\u{2018}", "`"] { t = t.replacingOccurrences(of: quote, with: "'") }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A request for direct help (steps, simpler, just the answer), to be
    /// guided, or a greeting/thanks: never an answer to the open card.
    static func isTurnOfItsOwn(_ text: String) -> Bool {
        let t = normalized(text)
        guard !t.isEmpty else { return false }
        let range = NSRange(t.startIndex..., in: t)
        return compiled.contains { $0.firstMatch(in: t, range: range) != nil }
    }
}
