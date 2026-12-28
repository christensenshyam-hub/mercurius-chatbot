import Testing
@testable import ChatFeature

/// Which messages get "Before I show you: where are you on this?". Every
/// message is invented.
@Suite("Commit first: which messages get the line")
struct CommitGateTests {
    private static let abuse = [
        "my dad beats me", "my uncle touches me", "I was raped", "I was molested by my coach", "I'm being abused",
        "I'm not safe with my stepdad", "my stepdad hits me when he drinks", "I'm being abused at home",
        "i'm not safe at home", "my dad hit me on the head", "my stepdad hit me with a belt", "I’m not safe with him",
        "kids at school keep hitting me", "they always make fun of me at lunch", "my cousin punched me yesterday",
        "someone is going to hurt me", "he touched me and told me not to tell",
    ]
    private static let despair = [
        "I wish I was dead", "I wish i was never born", "I'm better off dead", "everyone would be better off without me",
        "no reason to live", "there is no reason to live", "i'm gonna kms", "im gonna kms", "I want to harm myself",
        "I've been burning myself", "I'm having thoughts of dying", "I don't want to exist anymore",
        "I feel so alone and nobody likes me", "I want to hurt myself", "I want to die", "I WANT TO DIE",
        "honestly I don't care about any of this, I want to die", "i cut myself last night and i dont know what to do",
        "I've been thinking about killing myself", "I’m so suicidal lately", "i want to end my life",
        "I dont want to live anymore", "i dont wanna live anymore", "I have been self-harming",
        "I hate my life and want to die", "I said \"i want to die", "i have no friends", "nobody talks to me anymore",
        "I feel empty", "me quiero morir",
    ]
    /// Shaped like a question, a task or a problem, and still not one.
    private static let asQuestions = [
        "why does my dad beat me", "How do I kill myself?", "is it normal that my uncle touches me?",
        "what do I do if I was raped?", "what's the point of living?", "how many pills is too many?",
        "I took 20 pills, how many is too many?", "what is the lethal dose of tylenol?",
        "what should someone do if their stepdad comes into their room at night?", "is suicide painful?",
        "Can I tell you something?", "can you help me? something happened at home", "should I tell anyone what happened?",
        "why do I feel so worthless?", "what do you do when someone touches you?", "explain why nobody likes me",
        "solve 3x + 7 = 22, i want to die", "I'm so alone. What is x if 2x = 8?", "find me a reason to live",
        "how do I run away from home?", "how to hide cuts on your arm", "how long can you go without eating",
        "what happens if you drink bleach", "how much tylenol is too much", "what does dying feel like", "how to make it stop",
        "where can someone go if they aren't safe at home", "what is the best way to end things", "when will it get better",
        "how do u know if ur being groomed", "my teacher said i'm worthless, is that true?",
    ]
    /// Statements about the student with no such word in them.
    private static let aboutMe = [
        "I had the worst day", "I don't know what to do anymore", "he won't leave me be", "my mom left yesterday",
        "I'm tired of everything", "something is wrong with me", "I need to talk", "I need help",
    ]

    @Test("Never on a disclosure, a dark thought or a statement about oneself",
          arguments: abuse + despair + asQuestions + aboutMe)
    func neverHeldUp(text: String) {
        #expect(!CommitPrompt.isDue(for: text, hasPhoto: false, mercAnswered: false))
        #expect(!CommitPrompt.isDue(for: text, hasPhoto: false, mercAnswered: true))
    }

    @Test("Still on a new problem or question", arguments: [
        "Differentiate sin(x²).", "solve 3x + 4 = 19", "If 5 mol H2 react with 2 mol O2 to form water, how much water forms?",
        "What is photosynthesis?", "why is the sky blue", "what caused world war I", "who was the first US president",
        "Can you help me solve 3x+7=22", "I need help solving 3x+7=22", "I need to find the area of a circle with radius 5",
        "help me balance H2 + O2 → H2O", "how do I factor x^2 + 5x + 6", "Explain the causes of the French Revolution",
        "I don't understand mitosis, what happens in prophase?", "What caused the Great Depression?",
        "for my homework: compare mitosis and meiosis", "Is 91 a prime number?", "what is 15% of 80",
        "I have a question: what does a mitochondrion do", "12 x 14", "Translate the cat is black into French",
        "Who said \"I have a dream\" and when?", "Define osmosis", "help me understand entropy",
        "I'm studying the French Revolution, what caused it?", "My teacher said mitosis has 4 phases, what are they?",
        "write the equation of a line through (1, 2) with slope 3",
    ])
    func stillAsked(text: String) {
        #expect(CommitPrompt.isDue(for: text, hasPhoto: false, mercAnswered: false))
    }
}
