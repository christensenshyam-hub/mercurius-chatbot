import Foundation

/// Which lesson each unit-check question tests, so a failed quiz can name
/// the lessons to go back to instead of "review the unit's lessons".
///
/// Authored by reading each question in `MercuriusCurriculum.unitTests`
/// against the lesson objectives and the lesson guides in server.js
/// (`CURRICULUM_PROMPT`, each lesson's "Teach:" line). A question about the
/// skill a unit's review lesson practises (Unit 3's stakeholder analysis)
/// maps to that review lesson. Every id here must name a lesson in the
/// question's own unit (the map's integrity test checks both directions).
enum UnitTestLessonMap {
    static let lessonForQuestion: [String: String] = [
        // Unit 1: How AI Actually Works
        "ut1_q1": "u1_l1", // tokenization
        "ut1_q2": "u1_l1", // next-token prediction
        "ut1_q3": "u1_l2", // where knowledge comes from (training)
        "ut1_q4": "u1_l3", // hallucination
        "ut1_q5": "u1_l3", // fluency isn't accuracy

        // Unit 2: Bias & Fairness
        "ut2_q1": "u2_l1", // data bias: where bias entered
        "ut2_q2": "u2_l2", // COMPAS error rates across groups
        "ut2_q3": "u2_l2", // the fairness impossibility result
        "ut2_q4": "u2_l3", // Gender Shades
        "ut2_q5": "u2_l1", // human choices in data and design

        // Unit 3: AI in Society
        "ut3_q1": "u3_l1", // résumé screener trained on past hires
        "ut3_q2": "u3_l2", // stakes of medical diagnosis
        "ut3_q3": "u3_l3", // plagiarism-detector false positives
        "ut3_q4": "u3_l4", // what a stakeholder analysis maps
        "ut3_q5": "u3_l4", // benefits and harms fall on different groups

        // Unit 4: Prompt Engineering
        "ut4_q1": "u4_l1", // framing steers the answer
        "ut4_q2": "u4_l2", // few-shot
        "ut4_q3": "u4_l2", // chain-of-thought
        "ut4_q4": "u4_l3", // prompting for confidence and failure modes
        "ut4_q5": "u4_l3", // counterarguments and verifiable sources

        // Unit 5: Ethics & Alignment
        "ut5_q1": "u5_l1", // the alignment problem
        "ut5_q2": "u5_l1", // specification gaming
        "ut5_q3": "u5_l2", // autonomous weapons, human control
        "ut5_q4": "u5_l3", // open vs. closed release
        "ut5_q5": "u5_l3", // concentration of AI power

        // Unit 6: Spotting AI
        "ut6_q1": "u6_l1", // diffusion models
        "ut6_q2": "u6_l2", // Content Credentials / C2PA
        "ut6_q3": "u6_l2", // glitches are weak tells
        "ut6_q4": "u6_l3", // voice-clone money call
        "ut6_q5": "u6_l4", // the liar's dividend

        // Unit 7: Using AI Well
        "ut7_q1": "u7_l1", // learning vs. offloading
        "ut7_q2": "u7_l2", // fabricated citations
        "ut7_q3": "u7_l2", // sycophancy
        "ut7_q4": "u7_l3", // what counts as cheating
        "ut7_q5": "u7_l4", // what you type into a chatbot

        // Unit 8: The Frontier
        "ut8_q1": "u8_l1", // agent vs. chatbot
        "ut8_q2": "u8_l1", // the risk of real actions
        "ut8_q3": "u8_l2", // multimodal
        "ut8_q4": "u8_l3", // the jagged frontier
        "ut8_q5": "u8_l4", // questioning a bold accuracy claim
    ]

    /// The short line a failed quiz's lesson list hangs under: "Revisit
    /// this lesson, then retake the check:" (or "these lessons" for more
    /// than one). Nil for no lessons, so the caller keeps its general line.
    /// The lessons follow as a list (`revisitItems`), not folded into one
    /// long sentence.
    static func revisitLead(for lessons: [Lesson]) -> String? {
        switch lessons.count {
        case 0: return nil
        case 1: return "Revisit this lesson, then retake the check:"
        default: return "Revisit these lessons, then retake the check:"
        }
    }

    /// One list row per lesson, in the order given: "Lesson 3: <title>".
    static func revisitItems(for lessons: [Lesson]) -> [String] {
        lessons.map { "Lesson \($0.number): \($0.title)" }
    }
}
