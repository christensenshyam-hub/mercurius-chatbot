import Testing
@testable import ChatFeature

@Suite("Commit first: does the message hold an attempt?")
struct AttemptDetectorTests {
    @Test("The student's own answer, guess or working", arguments: [
        "I got 5 but the book says 6",
        "is it 3x=15?",
        "Solve 3x+7=22. I got x = 5",
        "i keep getting 4.2 and idk why",
        "We ended up with 12 grams, does that sound right",
        "I’ve got -3 for number 4",
        "my answer is sodium chloride",
        "My guess is that the moon blocks the light",
        "I think it's B",
        "i think the answer is mitosis",
        "I'd say it's the second one",
        "Is the answer 42?",
        "is it B?",
        "Why do we have seasons, is it because the earth is tilted?",
        "check my work: 2x+4=10, 2x=14, x=7",
        "what did i do wrong 2x+4=10 2x=6 x=4",
        "I divided both sides by 3 and now I'm stuck",
        "i tried factoring it and it didn't work",
        "3x+7=22 so 3x = 15",
        "2x + 4 = 10 → 2x = 6",
        "Here's my thesis: the war began over trade and land",
        "my attempt: F = ma",
        // Unsure, and still an answer.
        "I don't know if this is right but my answer is mitosis",
        "I don't know if this is right but i think it's mitosis",
        "I don't know why but I got 5",
        "my answer is different from the key, I got 5",
        "I think photosynthesis makes oxygen, is that right?",
        "is the answer mitosis?",
        "I believe it's 12",
        "im pretty sure its 12",
        "I'm guessing it's B",
        // Other shapes of a value or of working.
        "3x+7=22, x=5?",
        "3x+7=22, x = 5, right?",
        "I did 22-7=15 then 15/3=5",
        "got 5 but the key says 6",
        "i got x^2",
        "i got .5",
        "I got negative 3",
        "i got 5, right?",
        "I subtracted 7 from both sides",
        "i added 7 to 22 and got lost",
        "I multiplied the numerators first",
        // A word problem or a score, and an attempt after it.
        "I put 3 marbles in a bag with 5 red ones. What is the probability of red? I think it's 3/8",
        "How many moles is that? I got 2.5",
        "I got 70 on my math test but for this one I got 12",
        "I got 12 grams. What is my mistake?",
    ])
    func attempts(text: String) {
        #expect(AttemptDetector.containsAttempt(text))
        #expect(AttemptDetector.decide(text, inThread: false) == .skip(.hasAttempt))
        #expect(AttemptDetector.decide(text, inThread: true) == .skip(.hasAttempt))
    }

    @Test("No attempt in it: a problem, a plea, someone else's answer, a score", arguments: [
        "solve 3x+7=22",
        "Solve x+y=5 and x-y=1",
        "What is the limiting reactant when 4 mol N2 reacts with 9 mol H2?",
        "why is the sky blue",
        "I have no idea how to start this",
        "I tried but I'm lost",
        "i think it's hard, can you help",
        "I think it's due tomorrow, help with question 3",
        "my answer is wrong and I don't know why",
        "I don't think I get this",
        "I got 3 wrong on my quiz, can you help me study fractions",
        "I got 85 on my last test, how do I do better on the next one",
        "I got 5 problems left",
        "I got 5 apples and gave 2 away. How many are left?",
        "I have 5 apples and eat 2. How many are left?",
        "I added 5 g of NaCl to 100 mL of water. What is the molarity?",
        "I added 50 mL of acid to 100 mL of base. What's the pH?",
        "I put 20 g of ice in water. What is the final temperature?",
        "I put 3 marbles in a bag with 5 red ones. What is the probability of red?",
        "I got 5 apples and gave 2 away. What is left?",
        "I divided 12 cookies by 3 friends. How many did each get?",
        "I got 10 math problems to do, first one: solve 2x+4=10",
        "I got 70 on my math test, how do I improve",
        "my answer is wrong for question 4",
        "I don't know if my answer is right",
        "I don't know what my answer is supposed to be",
        "I'm not pretty sure it's due",
        "What is the answer to question 5?",
        "Is the answer positive or negative?",
        "What is y when y = 2x + 3 and x = 5?",
        "Solve for y: y = 2x + 3, x = 5?",
        "Maria says \"I got 12\". Is she correct?",
        "Tom thinks the answer is 12. Is Tom correct?",
        "Is it possible to divide by zero?",
        "is it cheating to use a calculator",
        "is this right",
        "Balance H2 + O2 → H2O",
        "write a thesis about the causes of World War I",
        "",
    ])
    func notAttempts(text: String) {
        #expect(!AttemptDetector.containsAttempt(text))
    }

    @Test("Help with what's on screen, inside a thread", arguments: [
        "why did you divide by 3?",
        "what do you mean by limiting",
        "explain that again",
        "Explain simply",
        "can you explain step 2",
        "I don't get it",
        "can I have a hint",
        "where does the 15 come from?",
        "you said x = 5 but why",
        "another example please",
        "and what about winter",
    ])
    func help(text: String) {
        #expect(AttemptDetector.isHelpRequest(text))
        #expect(AttemptDetector.decide(text, inThread: true) == .skip(.helpInThread))
    }

    @Test("A new problem is asked about, first or later in a thread", arguments: [
        "solve 5x-2=18",
        "Find the area of a circle with radius 4",
        "next question: what caused the French Revolution",
        "I'm stuck on this one: 2x+9=21",
    ])
    func newProblem(text: String) {
        #expect(!AttemptDetector.isHelpRequest(text))
        #expect(AttemptDetector.decide(text, inThread: true) == .ask)
        #expect(AttemptDetector.decide(text, inThread: false) == .ask)
    }

    @Test("Greetings and thanks are never asked about")
    func smallTalk() {
        for text in ["hi", "Hey Merc!", "thanks so much", "ok", "?", ""] {
            #expect(AttemptDetector.decide(text, inThread: false) == .skip(.notAProblem), "\(text)")
        }
    }

    @Test("A photo is a new problem, unless the words ask about Merc's answer")
    func photos() {
        #expect(AttemptDetector.decide("", hasPhoto: true, inThread: false) == .ask)
        #expect(AttemptDetector.decide("this one", hasPhoto: true, inThread: true) == .ask)
        #expect(AttemptDetector.decide("why did you do this", hasPhoto: true, inThread: true) == .skip(.helpInThread))
        #expect(AttemptDetector.decide("i got 7", hasPhoto: true, inThread: false) == .skip(.hasAttempt))
    }

    @Test("A very long paste is read quickly")
    func longPaste() {
        let paste = String(repeating: "i got the point of it all = so it is ", count: 20_000)
        let clock = ContinuousClock()
        let spent = clock.measure { _ = AttemptDetector.decide(paste, inThread: true) }
        #expect(spent < .seconds(1))
        let story = String(repeating: "i got 5 apples and i think it is, ", count: 20_000)
        #expect(clock.measure { _ = AttemptDetector.decide(story, inThread: true) } < .seconds(1))
    }
}
