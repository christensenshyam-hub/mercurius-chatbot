import Foundation
import NetworkingKit

/// Mode-keyed starter prompts surfaced in `EmptyChatView`. Each mode
/// gets its own short list of student-facing prompts that match the
/// mode's pedagogical posture:
///
/// - **Guide me first** (`socratic`) — exploratory, mechanism-curious. Shown in a "Guide me
///   first" chat, and in every ordinary chat while Spec R2 coaching is off.
/// - **Ask** (Spec R2, answer first) — one homework example a new student
///   can try without a photo (`answerFirstPrompts`).
/// - **Debate** — adversarial, position-taking. The student picks a
///   side; Mercurius pushes the other.
/// - **Discussion** — collaborative, perspective-taking. Both parties
///   are exploring, not teacher-student.
///
/// Edit prompts here; views pull from `prompts(for:)` so changes
/// propagate without view edits. New modes added to `ChatMode` will
/// fail compilation until they have an entry, which is the right
/// failure mode — silent fallback to a generic list would mask a
/// missing mode.
public struct ModePromptProvider {

    // MARK: - Per-mode prompts
    //
    // Each list is intentionally concrete (no "[topic]" placeholders).
    // Tapping a chip in EmptyChatView sends the prompt immediately, so
    // a placeholder would be sent literally and confuse the model. If
    // we ever change tap behavior to "fill, then user edits, then
    // sends," placeholders become viable — until then, prompts must
    // be self-contained and ready to fire.

    /// The ordinary chat's AI-literacy prompts. Open-ended,
    /// mechanism-focused — invites the student to think about how AI
    /// works, not just what it produces.
    /// The first two strings are anchors for `MercuriusUITests/
    /// testStarterPromptsPresentInEmptyChat` — keep them stable.
    public static let socraticPrompts: [String] = [
        "How does an LLM actually work?",
        "Is AI biased? Where does the bias come from?",
        "When should I NOT use AI?",
        "How do I write a better prompt?",
    ]

    /// Adversarial. The student takes a position; Mercurius pushes
    /// back. Prompts here name the position the student wants to
    /// defend or attack — Mercurius will argue the opposite.
    public static let debatePrompts: [String] = [
        "Argue against the claim that AI will replace teachers.",
        "Make the strongest case that AI is overhyped.",
        "Defend the view that students should never use AI for essays.",
        "Stress-test this: AI helps everyone learn faster.",
    ]

    /// Peer-to-peer exploration. Mercurius treats the student as a
    /// thinking partner. Prompts invite a back-and-forth rather than
    /// a lecture.
    public static let discussionPrompts: [String] = [
        "Walk me through what makes a question 'good' for an LLM.",
        "What perspectives matter most when thinking about AI bias?",
        "Why does it matter whether I learn to code if AI can do it?",
        "Help me think about when AI confidence equals AI accuracy.",
    ]

    /// Spec R2 §4: a single useful example a new student can try without
    /// a photo, in an answer-first chat. A prompt, not a scripted reply:
    /// the answer comes from the model like any other question's.
    public static let answerFirstPrompts: [String] = [
        "If 5 mol H₂ react with 2 mol O₂, how much water forms?",
    ]

    // MARK: - Lookup

    /// The prompts for an ordinary chat that answers first (Spec R2), else
    /// `prompts(for:)`.
    public static func prompts(for mode: ChatMode, answersFirst: Bool) -> [String] {
        answersFirst && mode == .socratic ? answerFirstPrompts : prompts(for: mode)
    }

    /// The starter-prompt list for `mode`. Always non-empty — every
    /// `ChatMode.allCases` is covered.
    public static func prompts(for mode: ChatMode) -> [String] {
        switch mode {
        case .socratic:   return socraticPrompts
        case .debate:     return debatePrompts
        case .discussion: return discussionPrompts
        }
    }
}
