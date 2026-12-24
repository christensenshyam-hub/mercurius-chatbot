import Foundation

/// Decides whether "Before I show you: where are you on this?" is asked
/// (`commitFirst`, R2 fixes section 8 item 1). On the device, English only,
/// nothing stored or logged.
///
/// Both mistakes are cheap, because the answer is already on its way: asked
/// when it shouldn't be, the line takes one tap; skipped when it shouldn't
/// be, the answer simply shows. So an attempt has to be plain in the words.
/// "I tried but I'm lost" is not one: it says nothing about the answer.
public enum AttemptDetector {
    public enum Decision: Equatable, Sendable {
        case ask
        case skip(Reason)
    }

    public enum Reason: Equatable, Sendable {
        /// The message already holds the student's own try.
        case hasAttempt
        /// A question about what's on screen, inside a thread.
        case helpInThread
        /// A greeting, thanks, or nothing to try.
        case notAProblem
    }

    /// `inThread`: Merc has already answered something in this chat.
    public static func decide(_ text: String, hasPhoto: Bool = false, inThread: Bool) -> Decision {
        let text = clean(text)
        if containsCleanAttempt(text) { return .skip(.hasAttempt) }
        if inThread, !hasPhoto || matches(aboutTheAnswer, text), isCleanHelpRequest(text) { return .skip(.helpInThread) }
        if !hasPhoto, matches(smallTalk, text) || !text.contains(where: \.isLetter) && !hasNumber(text) {
            return .skip(.notAProblem)
        }
        return .ask
    }

    /// Whether the message holds the student's own answer, guess or working.
    public static func containsAttempt(_ text: String) -> Bool { containsCleanAttempt(clean(text)) }

    /// Inside a thread, a message is help with what's there unless it clearly
    /// brings a new problem: words about Merc's answer always mean help;
    /// otherwise a new problem needs an equation, a task with a number, "next
    /// question", or a long message. Unsure means help, so a follow-up is
    /// never held up.
    public static func isHelpRequest(_ text: String) -> Bool { isCleanHelpRequest(clean(text)) }

    // MARK: - Attempt

    private static func containsCleanAttempt(_ text: String) -> Bool {
        // Words that look like an attempt and aren't are cut out, and only
        // them: the rest of the message can still hold one.
        let text = [notStated, story, score].reduce(text) {
            $0.replacingOccurrences(of: $1, with: " ", options: .regularExpression)
        }
        for pattern in [gotNumber, saidAnswer, statement, ownWork, ownText, isItValue, isTheAnswer, workedStep]
        where matches(pattern, text) { return true }
        if matches(finalValue, text), !matches(#"\b(what|find|evaluate|calculate|compute|plug)\b|\bsolve for\b"#, text) {
            return true
        }
        // "Is this right?" needs something to check.
        return matches(checkMe, text) && (hasEquation(text) || matches(#"\b(answer|x|y) (is|=)"#, text))
    }

    /// "5", "-3", "$4", ".5", "negative 3".
    private static let number = #"(?:(?:negative|minus) )?[-+−]?[$(]?\.?\d"#
    /// A number, "x = …", "x^2", a choice letter, a root or pi.
    private static let value =
        "(?:" + number + #"|[-−]?[a-z]\s*(?:=|\^|²|³|[-+*/]\s*\d)|[-−][a-z]\b|[a-e]\b(?!\s+\w)|√|π|pi\b)"#

    /// "I got 5", "I keep getting x = 4", "we ended up with 12", or "got 5" to start.
    private static let gotNumber =
        #"(?:\b(?:i|we) (?:just |only |also |always )?(?:got|get|keep getting|kept getting|ended up with|came up with|calculated|found|have gotten)|^(?:so |ok |and )?(?:just |only )?got)(?: that)?(?: it (?:is|was|to be)| the answer(?: is| was| as)?| an answer of| like| about| around)? "# + value

    /// "My answer is…", "I think it's…", "I believe it's…", "pretty sure it's…", "I put B".
    private static let saidAnswer =
        #"\bmy (?:answer|guess|result) (?:is|was|came out)\b|\b(?:i(?: would|'d)? (?:guess|guessed|say|said|chose|picked|put|think|thought|believe)|i(?:'?m| am) (?:guessing|thinking)|(?<!not )(?:pretty|fairly|almost) sure)(?: that)? (?:it's|its|it is|it was|it would be|the answer(?: is|'s| was| would be)|x|y|"#
        + number + #"|[a-e]\b(?!\s+\w))(?!(?: \w+)? (?:hard|difficult|confusing|due|easy|weird|dumb|stupid|boring|on|about|from)\b)"#

    /// "I think photosynthesis makes oxygen, is that right?"
    private static let statement =
        #"\bi (?:think|thought|believe) (?!i\b)\w+ [^?]*\b(?:is (?:that|this|it) (?:right|correct|true)|am i (?:right|correct)|right\s*\?|correct\s*\?)"#

    /// "I divided both sides by 3", "I tried factoring", "I did 22-7=15".
    /// "Added", "divided" and the like need a math object: "I added 5 g of
    /// salt" is a problem's story.
    private static let ownWork =
        #"\bi (?:then |also |first |just )?(?:(?:factored|distributed|plugged|substituted|squared|cross-multiplied|simplified|converted|balanced|integrated|differentiated) \w|(?:multiplied|divided|added|subtracted) (?:[^.?!]{0,40}\b(?:(?:both|each|the other|the left|the right) sides?|the (?:equations?|exponents?|fractions?|numbers?|terms?|numerators?|denominators?|coefficients?|powers?)|them|by (?:\S*\d|[a-z]\b))|\S*\d (?:and|to|from) \S*\d))|\bi (?:tried|started by|began by) (?:to )?(?:multiply|divid|add|subtract|factor|distribut|plug|substitut|squar|cross|simplify|convert|balanc|integrat|differentiat)|\bi did [^.?!]*\d[^.?!=]*=\s*"#
        + number

    /// "Here's my thesis: …", "my attempt: …".
    private static let ownText =
        #"\b(here is|here's|heres|this is) my (own )?(answer|work|working|attempt|try|solution|thesis|draft|paragraph|sentence|translation)\b\W+\w+\W+\w+\W+\w+|\bmy (answer|work|working|attempt|solution|thesis|draft)\s*:\s*\S"#

    /// "Is it 3x=15?", "is the answer B?", "is it because…".
    private static let isItValue =
        #"\b(?:is|was|would|wouldn't|isn't) (?:it|the answer|x|y)(?: be| just| equal to| equals)? (?:"# + number + #"[^?]*\?|[a-z]\s*=|[a-e]\s*\?|because\b)"#

    /// "Is the answer mitosis?", not "what is the answer to 5?" or "is the answer positive or negative?".
    private static let isTheAnswer =
        #"(?<!\b(?:what|which|how|where) )\b(?:is|was|would) the answer (?:be )?(?!(?:right|correct|wrong|always|ever|the same|supposed|going|different|to|for|in|on|at|of|that|this)\b)(?![^?]*\bor\b)[a-z][\w' -]{1,40}\?"#

    private static let checkMe =
        #"\b(is (this|that|it) (right|correct)|am i (right|correct)|did i (do|get) (this|that|it)|(what|where) did i (do|go|mess)|check my)\b"#

    /// A line of working: "so x = 5", "→ 3x = 15".
    private static let workedStep = #"(\bso|\btherefore|=>|→|⇒)\s*,?\s*\w{1,6}\s*=\s*"# + number

    /// "3x+7=22, x=5?", with an equation before it and nothing after.
    private static let finalValue =
        #"\d\s*[,;.]?\s+(?!(?:when|if|where|at|for|given|and|let)\b)[a-z]\s*=\s*"# + number
        + #"[\d./]*\s*(?:,?\s*(?:right|correct|is (?:that|this|it) (?:right|correct)))?\s*\?\s*$"#

    // MARK: - What only looks like an attempt

    /// They say there was an answer, or what it is not, or that they don't know.
    private static let notStated =
        #"\b(?:(?:if|whether) )?my (?:answer|guess|result) (?:is|was) (?:wrong|incorrect|different|off|not|right|correct)\b|\bi (?:don't|dont|do not) (?:think|know)\b(?: (?:what|why|how|where|which|when)\b(?:(?!\b(?:but|and|so)\b)[^.,!?;])*)?"#

    /// A word problem told in the first person: "I put 3 marbles in a bag…
    /// What is the probability of red?" A number, a thing, then the question.
    private static let story =
        #"\b(?:i|we) (?:\w+ )?(?:got|get|found|put|added|subtracted|multiplied|divided|converted|balanced)(?: about| around| another)? [$(]?\d(?:\S*[^\s,;:.?!])? (?!(?:but|and|or|for|as|on|in|at|to|from|by|then|than|when|while|because|cause|bc|cuz|so|is|was|if|which|that|with|after|the|not|instead|though|too|again|i|it|what|how|can|did|does|do)\b)[a-z](?=.*(?:\bhow (?:many|much)\b|[.?!,;:] (?:and |so )?(?:what's|what is|what are|what was|what will|find|calculate|solve)\b(?! (?:the |my )?(?:mistake|error|wrong|issue))))"#

    /// "I got 3 wrong", "I got 85 on my math quiz", "I got 5 problems left".
    private static let score =
        #"\b(?:got|get|found|have gotten) [^\s=]*[^\s=,;:.?!](?:(?: (?!(?:but|and|or|for|on|in|is|to|when|because|so|that|with)\b)\w+)? (?:wrong|right|correct|questions?|problems?|more|left|minutes?|mins?|hours?|days?|points?|out of|pages?|assignments?|tests?|things?|examples?|chapters?)\b| (?:on|in) (?:my|the|our|a|this) (?:\w+ ){0,2}(?:test|quiz|exam|homework|hw|final|midterm|class)\b)"#

    // MARK: - Help inside a thread

    private static func isCleanHelpRequest(_ text: String) -> Bool {
        if matches(aboutTheAnswer, text) { return true }
        if matches(#"\b(next|new|another|different) (question|problem|one)\s*[:\-,]"#, text) { return false }
        if hasEquation(text) || (matches(task, text) && hasNumber(text)) { return false }
        return text.split(separator: " ").count < 20
    }

    private static let aboutTheAnswer =
        #"\b(why|how) (did|do|does|would|is|are) (you|we|that|this|it)\b|\bwhat (do|did) you mean\b|\bwhere (did|does) .{1,30} come from\b|\b(explain|say|show|do|go over) (that|this|it|simply|again|more|the (last|first|second|third|next))\b|\bstep (\d|one|two|three)\b|\b(in )?simpler\b|\banother example\b|\ba hint\b|\b(you|you've) (said|wrote|got|used|made)\b"#

    private static let task =
        #"\b(solve|find|calculate|evaluate|simplify|factor|graph|differentiate|integrate|convert|balance|prove|determine|how (many|much|far|long|fast))\b"#

    private static let smallTalk =
        #"^(hi|hey|hello|yo|sup|thanks|thank you|thx|ty|ok|okay|k|cool|got it|yes|yeah|yep|no|nope|bye|good (morning|afternoon|evening|night))( so much| a lot| there| merc)*[\s!.?]*$"#

    // MARK: - Text

    private static func hasNumber(_ text: String) -> Bool { text.contains(where: \.isNumber) }

    private static func hasEquation(_ text: String) -> Bool { matches(#"[\w)²³]\s*[=<>≤≥]\s*[-+−(]?\s*\w"#, text) && hasNumber(text) }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// Lowercase, straight apostrophes, one space, and nothing in double
    /// quotes: words quoted from a worksheet aren't the student's. Only the
    /// start is read, so a pasted essay costs nothing.
    private static func clean(_ text: String) -> String {
        var text = String(text.prefix(2_000)).lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"[“"][^”"]*[”"]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bi'?ve got\b"#, with: "i got", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }
}
