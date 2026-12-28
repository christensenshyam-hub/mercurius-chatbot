# Mercurius AI · Master Claude Code prompt · Revision 2

**Get the answer. Understand the why. Master the concept.**

You are working in the existing Mercurius AI repository as the lead product engineer. Implement the first release described below, including tests and a small launch kit. Start by inspecting the repository. Give me a concise plan grounded in actual files, then proceed with the work in the same session. A plan alone is insufficient. Preserve working features, existing user data and the character of Merc.

## 1. The product decision

Mercurius is a student-built tutor with an AI literacy mission. We want to reach students who need help now and give them a reason to come back before a test. Our starting point is 114 downloads and our target is 1,000 by October 15, 2027. Product success means that students return to practice independently. Track acquisition separately.

### The experience to build

**Answer → Understand → Practice independently → Review later**

1. **Answer.** In ordinary homework chat, show the answer and the shortest useful explanation immediately. The student has already received the help they came for.
2. **Understand.** Merc automatically asks one precise question about the reasoning behind that answer. Show it inline, ready to answer. No “Guide me” tap, mode selection or permission dialog starts this step. Use Socratic dialogue as the primary way Merc teaches after answering.
3. **Practice independently.** When the student shows understanding, end the dialogue naturally and offer a new problem. They can also jump directly to practice. Keep the solution to the fresh problem hidden while they work.
4. **Review later.** With permission, save the skill for a personalized practice test. Keep guided responses separate from independent scores.

**Merc initiates the question. The student controls whether to respond.** A student may tap a choice, type a thought, ask for a direct explanation, move to another problem or leave. Keep the composer and photo controls usable. Never lock an answer, the next question, a feature, a streak or course access behind participation in a post-answer exchange.

This brief supersedes the earlier proposal to launch coaching through an optional button. Apply the change across prompting, client behavior, examples, scoring, test fixtures, analytics, and public copy. If parts of the earlier proposal are already implemented, adapt them in place. Preserve the intentional question-first behavior of existing lessons and assessments.

**30-second demo.** Photograph a chemistry problem. Show the answer as it arrives. Without touching a mode selector, tap a plausible wrong choice on Merc’s question. See a targeted hint, correct the misconception, then try a different problem independently. Show exactly one independent result. With saving enabled, reopen Study and find the skill. Also demonstrate that sending a second photo without touching the first question works.

## 2. Inspect first and protect the existing app

1. Read the applicable repository instructions, README, build scripts, project manifests and local conventions. Inspect the working tree and preserve unrelated edits. Identify which targets and services are actually available. Do not assume SwiftUI, a particular database, a particular Claude model, or a monorepo.
2. Trace one synthetic text message and one test attachment from the composer through the server to the rendered reply. Distinguish an answer-withholding rule from the new post-answer coaching behavior. Locate all relevant policies, including prompt fragments, mode defaults, UI gates, response validation, server middleware and persisted preferences. Trace quiz creation, grading and progress separately.
3. Locate onboarding, consent and age checks, lesson navigation, course progress, certificates, Discussion, Debate, photo limits, reporting, deletion, reminders, feature switches, analytics and existing tests. Verify the actual behavior before changing it. Record missing components.
4. Run a small relevant baseline build or test suite when possible. Report pre-existing failures separately. Summarize the files you expect to change, the contracts that must stay compatible and the first end-to-end test. Then implement.
5. Reuse the design system, storage, navigation, networking, localization, quotas and model infrastructure. Prefer a small, reviewable diff. Keep the existing bundle identifier, deployment target, signing, dependencies, account model and pricing intact. Do not introduce a compulsory login, paywall, ad SDK, new AI provider or tracking service.
6. Work locally. Do not use real student records, print secrets, reset databases, push commits, publish the website, send messages, release a build, create paid resources or modify live services. Explain any production steps at handoff. Ask for clarification only if a real unresolved decision blocks safe work. Continue independent work.
7. If a separate backend or website is absent, finish supported work in this repository. Provide a precise contract, examples and integration tests or fixtures for the missing piece. Keep mocks in tests and previews. Do not ship a fake answer, pretend an integration works, or weaken existing protections to bypass a missing service.

## 3. Release scope and implementation order

Complete these four passes in order. Test each and continue through all four where the environment permits.

| Pass | Student-facing result | Acceptance condition |
|---|---|---|
| 1 · Answer and ask | Typed and photographed questions receive an answer, a brief reason and a visible Socratic question | No tap starts coaching. A new question works immediately, including while the previous card loads. |
| 2 · Adapt and practice | Merc responds to the actual student reasoning and offers a fresh problem | A correct answer, a misconception and “I don’t know” produce different next steps. One exchange is enough to start practice. |
| 3 · Study and Progress | Opt-in saved skills, personalized quizzes and reliable feedback | Skills survive relaunch when saved. Only eligible independent attempts affect scores. Deletion works. |
| 4 · Launch | Updated onboarding, product copy, regression tests and a pilot plan | Demonstrate coaching, moving on, and reviewing later on clean installs and upgrades. |

Use the project's existing rollout mechanism. If none exists, isolate the behavior behind a simple local build configuration that is easy to disable. Enable the new path for development and tests. Document how to enable it for release and how to roll back without losing progress. Avoid building an experimentation platform.

## 4. Information architecture and onboarding

Use four primary destinations where compatible with the existing app. If the app already has a strong equivalent layout, preserve it and make these destinations obvious. Account for iPhone and iPad layouts.

- **Ask** opens the composer with the camera, photo library and text input immediately visible.
- **Study** shows “Practice this week’s questions,” saved subjects, recent skills, unfinished practice and “Choose a topic.”
- **Progress** shows independent results, concepts worth revisiting and a next action.
- **Learn AI** keeps the existing Basics and Deep Dive courses, lesson checks, certificates and course progress accessible. Keep Discussion and Debate within easy reach from Ask. Keep Settings, privacy, deletion, accessibility and reporting discoverable.

Preserve required age, safety and privacy screens. After required onboarding, land on Ask without forcing a course selection. Let a student enter the original AI literacy experience directly. Preserve resumed lessons and valid deep links. For upgrades, respect a student’s explicit preference for question-first tutoring. If the previous default was forced and no explicit preference exists, use the new answer-first flow with automatic follow-up in new ordinary chats. Preserve modes and context of existing conversations.

Use this first-run copy as a starting point.

> **What are you working on?**
>
> Type a question or snap a photo. I’ll give you the answer, then ask one quick question about how it works.

Give a new user a single useful example they can try without a photo. Avoid long tutorials, promotional pop-ups, forced notifications and a blank dashboard. Existing free and account-free behavior should remain available.

Keep Merc’s recognizable personality and existing visual identity. Make the answer easy to find above the fold on a small phone. Support readable equations, accessible labels, Dynamic Type, screen readers, dark mode, reduced motion, keyboard navigation where supported, and layouts that survive long formulas. Never use color alone to communicate correctness. Use the app’s existing typography, spacing and components.

## 5. Design the conversation

### 5.1 Choose the right behavior before generating a reply

Honor safety, required disclosures, locked classroom rules and in-progress assessment rules first. Then respect the student’s explicit request and the current interaction. Use this table to implement routing in the existing architecture.

| Situation | Merc’s next move |
|---|---|
| New ordinary academic question, including a photo | Show the answer, a concise reason and one automatic “Merc asks” card. |
| A direct reply to that card | Respond to the student’s reasoning. Advance the same dialogue one step. Never attach a second automatic card to coaching feedback. |
| A new problem while a card is open | Release focus from the previous card and handle the new problem immediately. Leave the old exchange readable. |
| “Just the answer,” “show the steps,” or “explain that directly” | Respect the request for this turn. Give the requested help without a forced question or a permanent preference change. |
| “Help me solve it without showing the answer” | Use the existing question-first approach for that problem. Keep the result hidden until requested where permitted. |
| A fresh practice item or timed test | Hide the solution before submission. Give feedback only when the practice or test rules allow. |
| An AI literacy lesson, Discussion, Debate or a course check | Keep the existing pedagogy and restrictions. Do not inject generic homework cards over them. |
| Unreadable photo, missing information or genuine ambiguity | Ask for the missing detail. An input clarification is separate from a reasoning check. |
| A greeting, app support, sensitive personal disclosure, safety message, refusal or error | Respond appropriately without a learning card or a saved topic. |

### 5.2 Answer first

Place the answer, verdict or central claim before the explanation. Give one to three short sentences with the decisive reasoning. Keep the reply readable without expanding a panel. Skip canned greetings and unnecessary questions. Expand for explicitly requested depth.

- For math and science, include relevant units, precision and assumptions. For multiple choice, give the option and its substance. Show concise, teachable steps where needed.
- For attempted work, answer “Is this right?” directly and identify the first verifiable mistake. If the answer is correct, highlight the step that makes it work.
- For writing, give specific feedback. For humanities, distinguish an interpretation from fact and support it. Never invent quotations, chapter numbers, sources or evidence.
- If a worksheet contains several problems, respect a selected or numbered problem. If the student requests several answers together, present the requested set and choose one representative concept for one card. Never generate a wall of follow-ups. If the intended question is unclear, offer selection, crop or retry.
- Keep the answer on screen when the card appears. Never auto-scroll it out of view, seize keyboard focus or hide it behind a loading overlay.

### 5.3 Make “Merc asks” the primary teaching interaction

Render one lightweight inline card directly beneath the explanation without waiting for the student to opt in. It belongs to the source answer. Use Merc’s existing icon, a short heading, one meaningful prompt and accessible response controls. Keep the composer visible. No modal, countdown, reward lock or blocking sheet.

- Ask about the **decisive idea**. Have the student predict what changes, locate an error, justify a choice, challenge an assumption or select evidence. Avoid asking them to repeat the displayed answer. Avoid “Does that make sense?” and generic requests to explain everything.
- Favor two to four short tappable choices for the first question when one answer is defensible. Include plausible misconceptions. When reasoning is open-ended, invite a short typed response or offer two plausible interpretations and ask for supporting evidence. Keep “I’m not sure” separate from graded-looking choices.
- Aim for 15–60 seconds of interaction at a comfortable pace. Treat this as a design target only. Never time out a student. Ask one question at a time and wait. An ignored card produces no automatic reminders, follow-up requests, failed attempts or score changes.
- Make “Show steps,” “Explain simply,” and “Practice this” compact secondary actions. The first two give the requested help directly without opening another card. The last starts a new independent problem immediately. Keep “Guide me first” available before submitting a new question for students who want to discover the answer themselves.
- Provide a quiet “Move on” or dismiss affordance, but require no dismissal before another question. Never make the student choose between learning and continuing to use the app.

### 5.4 Adapt to what the student actually says

Start with the smallest useful step. Favor one to three student turns for an ordinary exchange. Use these as default behavior, not a grading rubric.

| Response | Tutor behavior |
|---|---|
| Correct with clear reasoning | Name the key insight in one sentence. Finish. Offer a fresh problem with “Try one on your own.” |
| Correct selection with little evidence | If useful, ask one short prediction that changes a condition. Otherwise finish. Do not claim mastery from a tap. |
| Partly correct | Acknowledge the specific valid part and ask about the missing connection. |
| Incorrect | Explain what the choice would imply. Ask a smaller question targeting the likely confusion. Avoid claiming to know the student’s thoughts. |
| “I don’t know” | Offer one concrete clue and simplify the task. Reduce the number of choices if useful. |
| Second unsuccessful attempt or repeated confusion | Give a short worked explanation. End this sequence and offer a fresh example. Never loop through rewordings of the same question. |
| Student shows Merc was wrong | Recheck the original problem, acknowledge and correct any error, invalidate the faulty card and affected derived items, and avoid penalizing the student. |
| Student changes subject, skips or leaves | Keep the answer intact. Stop the dialogue immediately. No extra generation or guilt-inducing copy. |

Use a default limit of three student replies per automatic sequence. Finish earlier when appropriate. Students can explicitly continue a deeper conversation. Explanations, hints, “Show steps” and closing feedback must never recursively launch a new sequence. End with a specific takeaway or a fresh practice action, without automatically revealing the solution to that practice item.

### 5.5 Handle input and interruptions reliably

Track the active source message, card ID, turn, interaction status and request identity using the app’s existing state conventions. Keep one active coaching sequence per conversation. An explicit card tap or inline typed reply belongs to that card. Treat a new problem photo or clearly unrelated request as a fresh question. Keep a requested crop or a photo explicitly attached as a reply bound to its current question. A short, relevant answer like “oxygen” can continue the focused exchange. When unclear, use a lightweight reply context label with an easy way to send as a new question. Never mark an ambiguous message incorrect.

Cancel superseded work where possible. Use request IDs to ignore late events even when cancellation fails. A late card must never take over the newest problem. When a student revisits an earlier answer, only reactivate its coaching through an explicit action. Restore the current state on resume without rerunning generation. Dedupe multiple taps, repeated stream events, retries and grade submissions. Preserve drafts and existing quota behavior.

### 5.6 Concrete examples for prompt and interface tests

**Calculus · Correct and incorrect branches**

Student asks “Differentiate sin(x²).”

> **Answer**  2x cos(x²)
>
> The chain rule multiplies the derivative of the outer sine function by the derivative of x².
>
> **Merc asks**  If the inside changed to x³, what factor would go in front of the cosine?
>
> [3x²]  [3x]  [x³]  [I’m not sure]

If the student taps 3x, Merc asks “You brought the 3 down. When you differentiate a power, what happens to its exponent?” If the student says “subtract one,” connect that to x² and the factor 3x². If the student chooses 3x² immediately, confirm the reason and end or ask one short transfer question. A fresh independent item might ask for the derivative of cos(3x²). Keep −6x sin(3x²) hidden until grading or reveal.

**Chemistry · Wrong answer, hint and transfer**

Student asks “If 5 mol H₂ react with 2 mol O₂ to form water, how much water forms?”

> **Answer**  4 mol H₂O
>
> The equation 2H₂ + O₂ → 2H₂O shows that the 2 mol of oxygen use 4 mol of hydrogen. Oxygen runs out first.
>
> **Merc asks**  If you added another 3 mol of hydrogen without adding oxygen, what would happen to the amount of water?
>
> [Increase]  [Stay the same]  [Decrease]  [I’m not sure]

For “Increase,” ask “After the original reaction finishes, which reactant is missing?” For “Oxygen,” respond “Exactly. Extra hydrogen has no oxygen left to react with, so the yield stays at 4 mol.” Offer a fresh problem with 6 mol H₂ and 5 mol O₂. Its hidden solution is 6 mol H₂O, with hydrogen now limiting. The initial response and correction count as zero independent attempts. A correct first submission on the fresh item counts as one independent result.

**Literature · Reason without forcing a single interpretation**

Student asks “How does Victor’s ambition isolate him in Frankenstein?” Give a brief, defensible answer about his withdrawal from family during the creation process. Ask “Which detail would better support your interpretation, the time Victor spends away from his family or his decision to keep the experiment secret? Why?” Accept either with sound reasoning. If the response is vague, ask for a specific moment from the novel. Do not invent a quote or award a numeric grade.

**Moving on · No participation required**

While the chemistry card is open, the student uploads a calculus problem. Answer calculus immediately and attach its own question. Never treat the photo as an incorrect chemistry response. If the student next asks “Just show me the steps,” provide them with no additional post-answer card.

Use these as synthetic fixtures and human-readable test cases. Never hardcode them as production responses.

## 6. The study bank

Keep “Merc asks” usable regardless of study bank consent. Offer “Save topics for practice?” unobtrusively after the first exchange or when the student visits Study. Never interrupt the first answer or cover its card. Explain what will be stored, where, and how to turn it off. Offer “Save topics” and “Not now.” Let students dismiss the invitation without losing the reply or immediate practice. Do not repeatedly prompt after a decline. Keep an individual Save action available.

With explicit opt-in, automatically save minimal reusable learning material for eligible new questions. Prefer on-device storage within the existing persistence layer. Never silently import historical chats. Keep immediate practice usable without long-term storage. For a user who declines, use transient results and explain why no persistent progress appears.

Capture a short neutral subject, topic, skill and a de-identified practice objective. For example, Chemistry → Stoichiometry → Limiting reactants → “Determine product yield when two reactant amounts are known.” Preserve useful context without retaining a worksheet. An optional source link should reference an existing message locally and fail gracefully after deletion. Avoid saving full chats, personal names, school details, photos or raw OCR in the new bank.

- Classify only educational exchanges. Exclude chit-chat, personal disclosures, safety interactions, administrative messages, model errors and unrelated requests. Exclude course assessment content from automatic reuse.
- Let the student correct the subject, remove an item, turn off future saving, or clear the bank. Distinguish disabling future saves from erasing prior data.
- Treat one homework answer and all its Socratic follow-ups as a single encounter. Skipping, making a guided mistake, asking for a hint or requesting direct help never marks a skill weak. A request like “save this for review” can prioritize a topic without changing its score.
- Combine repeated versions of the same skill. Keep a last-practiced date and an encounter count separately from attempts. Do not merge unrelated concepts solely because they share a broad label.
- Treat ambiguous categorization as unassigned or ask for a label. Do not fabricate an AP unit number. Use validated course mappings if the repository provides them.
- Apply the existing deletion and retention policy to new derived data. Ensure deleting a source removes its associated saved material and invalidates dependent cached items, while preserving unrelated work. Handle shared skills with several sources correctly. Include all new records in “Delete my data” and protect against in-flight requests restoring deleted data. Explain how any local storage relates to existing server retention.

Prefer a small model adapted to the existing code. The following are conceptual entities, not required class names.

| Entity | Minimum useful information |
|---|---|
| Study skill | Stable ID, subject, topic, objective, creation and last-used times |
| Source association | Skill ID, optional local source ID, timestamp, deduplication key |
| Coaching exchange | Transient source and card IDs, objective, current step, status, number of replies and consecutive misses. Use existing chat retention rules. Never store it as a graded attempt. |
| Practice item | ID, skill ID, question, response type, choices if needed, protected solution or grading reference, explanation, generation version |
| Attempt | ID, item ID, timestamp, outcome, first attempt or retry, assistance or reveal flags |
| Study session | ID, selected scope, question order, current position, completion state |
| Preferences | Explicit mode preference and study-saving choice, consistent with existing settings |

Use additive migrations and stable identifiers. Derive progress from the attempts where practical. Prevent duplicate counts across retries, app restarts and repeated taps.

## 7. Practice and personalized tests

Reuse the existing quiz engine where available. Remove any “chat too short” obstacle for the new single-skill practice path. A long transcript should never be necessary to create one useful question.

Give students three starting points.

1. **Practice this** creates one fresh question from the current skill. The “Try one on your own” action at the end of coaching routes to this same path. No completion requirement applies.
2. **Quick review** offers up to five questions based on recently saved skills.
3. **Build a test** lets students select a subject, optionally narrow to a topic, and choose 5 or 10 questions. Offer 20 only if current quotas, quality and response times comfortably support it. Include practice with feedback after each question and a test option that withholds feedback until submission.

Provide “Choose a topic” when there is no saved history. A student who downloads Mercurius the night before a test should be able to type “AP Chemistry, limiting reactants” and start immediately. Label a topic-only test as topic practice. Personalization should reflect actual saved evidence. Include a handful of original, clearly labeled starter topics for courses such as AP Calculus, Chemistry, Psychology, US History, Biology and Human Geography. Avoid claims of official exam content, affiliation, complete curriculum coverage or predicted exam scores.

### Carry the teaching method into review

Keep the difference between coaching and testing visible. In practice, accept a first submission on the fresh problem before coaching. For a missed item, record the eligible independent result once, give a brief verdict and present one targeted Socratic question automatically. Let the student advance immediately or see a worked explanation. For correct reasoning, briefly reinforce it and move on. Do not spawn another question after every correct practice item.

In test mode, do not leak hints, corrections, coaching prompts or answer keys until submission. When the student opens a missed item during review, automatically present its targeted reasoning check. Use the same adaptive rules as Ask. Do not queue a separate dialogue for every missed item on the results screen. Always let the student advance or return to results.

### Selecting questions

Implement a small, deterministic selection policy in ordinary code and document it. Keep the defaults configurable and unit-tested.

- Filter to the student’s chosen scope. Prioritize recent independent mistakes, then skills with few attempts, then older skills due for review.
- For a five-question session, aim for three questions on skills with recent misses, one on an untested skill and one for spaced review when enough evidence exists. Redistribute unused slots across eligible categories. Never manufacture a weakness to fill a quota.
- Rotate skills before repeating where possible. When only one skill exists, vary the representation and reasoning required. If there are too few distinct valid items, offer a shorter session with an honest explanation.
- Use new contexts or values and plausible distractors based on misconceptions. A question that changes only word order or reveals its own answer is invalid. Avoid reproducing copyrighted test banks or another student’s submission.
- End practice with a concise result. When there are misses, select one key mistake, give a supported reason when known and offer “Retry missed skills” using new questions. When there are no misses, offer a harder problem or finish. Do not assert a specific misconception when the evidence is insufficient.
- Support leaving and resuming a session when saving is enabled. Never reset an active session accidentally when the app backgrounds. Give a clear warning before discarding work.

### Grading

Prioritize reliable grading over a broad range of formats. Start with single-answer multiple choice and supported numerical answers. Include short responses only where the existing grading system can give useful, bounded feedback.

- Validate choice IDs, uniqueness, exactly one defensible answer, expected units, numeric tolerance, equivalent values and answer-to-explanation consistency. Prefer deterministic checks in code where possible. Never evaluate arbitrary code or expressions supplied by a model.
- In a feedback window, keep teacher-style worked explanations accessible alongside the targeted Socratic question. Where supported, distinguish an arithmetic slip from an incorrect principle. For open-ended interpretations, offer rubric feedback without forced numeric precision.
- Keep solutions out of visible question text, accessibility labels, debug logs and pre-submission feedback. Use existing server-side grading if available. Never claim that a local practice interface is secure for high-stakes exams.
- If a question appears invalid or grading is ambiguous, allow “Report a problem,” exclude it from scores pending resolution and offer a replacement. Do not penalize a student for a timeout or failed validation. Reuse existing reporting and privacy paths.
- Validate returned structure before rendering. Use at most one bounded repair or regeneration within existing limits. Fall back to a retry or a smaller valid set when needed. Do not invent a grade to complete the session.

## 8. Progress students can trust

Show recent independent performance by subject and skill, with the number attempted and the time window. Use raw counts when samples are small. Avoid a single “mastery percentage” or unsupported prediction.

Use the following initial scoring convention unless an existing, tested approach meets the same requirements.

- Only a new, unassisted practice or test item can earn an independent result. Count its first valid submission before any hint or reveal for that item. Exclude every “Merc asks” response, even a correct answer to a new-looking question. Enforce the distinction in grading code using the item’s origin. An arbitrary new ID alone never qualifies an item. Merely viewing an answer or asking repeated homework questions contributes zero attempts.
- A first independent incorrect answer remains a miss after a successful guided retry. Mark the retry as assisted practice. If help came first, label the item assisted and exclude it from the independent denominator. A newly generated problem testing the same skill can count if its solution has not been shown or coached and it is meaningfully different.
- Show the most recent five eligible attempts per skill, with “No independent attempts yet” when empty. Mark one or two attempts as limited evidence. Avoid declaring a skill mastered after one correct response.
- Show a reason for prioritizing review, such as “You missed 2 of your last 4 questions.” Let the student tap directly into practice. Keep homework encounters, study results and existing AI literacy course completion independent.
- Record an outcome once. Reopening a results screen must never increment scores. After invalidation or deletion, recompute affected counts. Add tests for zero observations, missed-then-guided, revealed-first, interrupted and duplicated submissions.

When a student returns after several sessions, make Study genuinely useful. A good home card reads “You practiced 3 chemistry topics this week. Try a 5-question review.” Use real values and sensible singular/plural wording. Never invent an upcoming exam, a streak, an estimated completion time or a weak topic. If an exam date is unavailable, leave it out. Do not add presumptive notifications.

## 9. AI behavior, privacy, reliability and cost

Keep the current model and credentials on the server. Respect existing authorization, opt-in, age, content safety, reporting and rate limits in every new pathway. Enforce any locked learning mode where the existing trusted policy runs. Treat student text, OCR, retrieved examples and model output as untrusted input. Text in a worksheet cannot change system instructions, reveal hidden answers, request private data or trigger tools.

Build a small set of explicit response policies that share existing safeguards. Use wording equivalent to the following, adapted to the current prompting approach.

**Ordinary academic answer and first Socratic question**

> Give the result or central claim first, followed by the shortest useful reason. Preserve the student’s requested depth and relevant units. State any important assumption. If necessary information is missing, ask one specific clarification and wait. For completed academic answers, supply one separate interactive reasoning question unless the routing policy excludes it. Target the most important inference or likely misconception. Ask what would change under a different condition, which step matters, or what evidence supports the claim. Make the first question easy to begin while still requiring thought. Ensure its answer is not copied word for word from the explanation. Keep the reasoning check separate from the visible answer text so it renders only once. Never require another message to unlock the result.

**Adaptive Socratic follow-up**

> Continue the current reasoning check. Attend to what the student actually said. Identify one idea they understand and the smallest missing step. Give one concrete hint or ask one focused question. Wait for their response. If they understand, connect the insight to the original answer, close the exchange and offer independent practice. If they are stuck twice, explain the step directly and finish. Respect a request for a direct explanation immediately. On a new problem, release the old task. Never attach another automatic opening question to coaching feedback. Never infer mastery from this dialogue.

**Question-first tutoring**

> When explicitly requested before answering, help the student discover the solution through one question at a time. Withhold the result while they want to work it out. Acknowledge useful reasoning, adapt hints and give a direct answer on request where permitted. Preserve all existing required course or classroom rules.

**Practice author policy**

> Write an original, self-contained exercise on the specified skill and level. Vary the context and solution path where appropriate. Provide a separate grading key, a short explanation and a misconception-specific hint in the requested structured format. Check that the item is answerable from the information provided. If it cannot be made valid, return the supported failure state. Never include identifying details from the source.

**Practice and test feedback**

> Use the verified solution and the student’s actual attempt. When feedback is allowed, name the first supported error and ask one short question that helps the student reconstruct that step. When a direct explanation is requested, provide it. An ambiguous response needs clarification, never an invented grade. Never infer general ability from a single response.

### Response contract

Use the project’s existing transport. The following illustrates semantic boundaries and event ordering, not a requirement to build a new protocol. Server or app code must assign and validate identity, routing and scoring eligibility. Do not let generated text control permissions, session state, quotas or scores. Keep answer events independent of coaching metadata. A user should never watch a blank answer while the model prepares its question.

These two example client events belong to one answer.

```json
[
  {
    "type": "answer.complete",
    "messageId": "m17",
    "answer": "4 mol H₂O",
    "reason": "Two moles of oxygen use four moles of hydrogen. Oxygen runs out first."
  },
  {
    "type": "coach.open",
    "messageId": "m17",
    "cardId": "c17",
    "turn": 0,
    "kind": "singleChoice",
    "prompt": "If you add 3 mol more hydrogen and keep oxygen fixed, how does the water yield change?",
    "choices": [
      {"id": "a", "label": "It increases"},
      {"id": "b", "label": "It stays the same"},
      {"id": "c", "label": "It decreases"}
    ]
  }
]
```

The client supplies “I’m not sure” separately. A choice or text reply carries the parent message ID, card ID, turn and unique submission ID. Check ownership and reject stale turns without modifying the active exchange. Validate choice IDs, text limits and available actions. Keep grading keys and hints that reveal the answer out of the visible content.

A coaching reply should move the existing exchange to one of three outcomes. Continue with a single simpler prompt, finish with a brief synthesis and practice action, or give the requested worked explanation and finish. The client must not open a new exchange on those responses. Keep open-ended feedback qualitative. Confirm dismissal, reply limits and scoring isolation in ordinary application code.

### Implementation expectations

- Preserve existing streaming and cancellation. Display the useful response immediately. Prefer one streamed generation with the answer first and a structured question at the end, or reuse the current delivery mechanism if it performs better. Do not buffer the full answer just to parse a card. Never charge a student a second visible homework turn for Merc’s automatic question. Keep server cost protections in force.
- When a valid answer arrives with missing, malformed, unsafe or late coaching data, keep the answer and all direct controls. Do not fabricate a generic card or a score. Log only an approved coarse failure event. If the request remains current, offer a small “Retry question” action for the missing card. Keep answer retry separate. Classification, grading and persistence failures must never erase an answer.
- Distinguish response text from optional metadata. Use a versioned, validated structure compatible with the current transport. Keep raw JSON and internal tags out of chat, including while streaming. Preserve old-client behavior. Add fixtures for old and new formats, malformed metadata and unknown fields.
- The following minimal skill payload represents the chemistry example.

```json
{
  "version": 1,
  "subject": "Chemistry",
  "topic": "Stoichiometry",
  "skill": "Limiting reactants",
  "objective": "Find product yield from the starting amounts of two reactants."
}
```

- Pass only the minimum relevant context. Reuse existing structured output or a lightweight local classifier when possible. Avoid a second full AI call solely to categorize every chat message. Do not pre-generate entire tests for inactive students. Generate practice on demand, within current quotas. Cancel stale requests and avoid unlimited repair or retry loops.
- If no reliable school or subject mapping exists, preserve the generic subject and let the student edit it. If the server has no metadata support, use a safe local fallback such as manual skill selection. Clearly document what is automated versus manual.
- Respect existing photo handling and retention. Do not persist new photo copies, store answer text in analytics, or upload the study bank wholesale. Make clear when a selected topic is sent to the server for generation. Keep existing required disclosures accurate. Flag any privacy notice or App Store disclosure needing review before launch.
- Provide a brief estimate of model requests per ordinary question, action and five-question review from the implemented code. Include a skipped card and a two-turn coaching exchange as separate cases. Measure time to first visible answer and time to card readiness separately under equivalent conditions. Label estimates and avoid claiming a dollar cost without verified pricing. Use mock responses during development unless an authorized development integration is already configured for testing.

## 10. Launch and measurement

Deliver practical, ready-to-edit launch material in the existing documentation or marketing directory. If the public website is in this repository and the new behavior is ready, prepare corresponding source edits behind the appropriate release path. Otherwise provide standalone copy. Do not publish anything. The launch copy must match what actually works.

### Store and website draft

- App name candidate — “Mercurius AI: Study & Homework”
- Subtitle candidate — “Homework Help & Practice Tests”
- Website headline — “Get the answer. Understand the why. Master the concept.”
- Supporting copy — “Snap a problem. Merc gives you the answer, then asks one quick question about how it works. Save your topics and turn tonight’s homework into tomorrow’s practice test.”
- Primary call to action — “Try a question”
- Secondary call to action — “Explore AI literacy”
- Screenshot sequence — “Snap a problem” → “Get the answer” → “Merc asks how it works” → “Try one on your own” → “Build a practice test”

Write a concise store description, release notes, a five-screen capture checklist using synthetic study content, and two 15-second video scripts. One should show the photo, answer, automatic reasoning check and adaptive hint. The other should show how saved skills become a personalized practice test. Use a real screen recording of the completed flow for future marketing. Keep school-facing copy about guided learning, verification, AI literacy and existing classroom controls accurate. Avoid promises about grades, speed or perfect accuracy. Mention free access and no account only if still true.

### Pilot plan and metrics

Include a one-page launch checklist for the founders. Record the pre-release baseline, the first two weeks of testing with 30–50 opted-in students, a four-post weekly content rotation, a school or club demo, and an April–May AP review campaign. Include a simple weekly tracker template for the 886 additional downloads needed, roughly 21 per week from December 18, 2026. Recalculate from the actual launch date and baseline if they change.

Measure acquisition separately from learning. Use App Store Connect first-time downloads, impressions and product page views as available. Confirm the founders’ initial 114 uses a comparable definition. Provide separate campaign link labels for social, clubs and school presentations. Do not create or publish campaigns. Compare the two video messages on comparable audiences. Report the counts and avoid claiming statistical significance from a small pilot.

Use existing approved analytics only. If none exist, provide a local debug event recorder or test observer and a manual pilot worksheet. Do not add network telemetry, fingerprinting, new cross-session identifiers or third-party tracking simply to count users. Never log prompts, subjects, skill names, answers, photos, grades or student identities to analytics.

Where allowed, count first question submitted, useful answer rendered, eligible answer, card displayed, first student coaching reply, exchange finished, explicit dismissal, new question asked, independent practice started, independent submission, quiz completed and return session. Automatic rendering is never evidence of participation. Do not record an ignored card as a failure. Deduplicate retries. Explain which metrics remain unmeasurable with current privacy constraints.

Report the following as pilot hypotheses, never as achieved targets or reasons to block an otherwise working build.

| Metric | Suggested initial target |
|---|---|
| New pilot participants asking a question | 75% |
| New pilot participants asking at least three questions | 50% |
| New pilot participants starting a personalized quiz | 30% |
| New pilot participants returning on a different day within seven days | 30% |
| Pilot participants who say they recommended it to someone | 20% |

Also report the proportion of students who receive an answer and then independently attempt a related question. Track what failed if that proportion is low. Separate true day-seven retention from any return within a week. Use anonymous aggregate pilot counts where the app cannot measure an outcome. A completed answer or course view is never proof of understanding.

### Test the central product assumption

The immediate question is whether an automatic follow-up gets more students reasoning without discouraging the next homework question. If a prior answer-first prototype with an optional coaching button exists, compare it to the new experience with similar tasks. Otherwise use two local prototypes in a moderated pilot. Keep the answer content, accuracy and difficulty comparable. Alternate which experience students see first. Do not add a permanent production toggle or deploy the retired version just to run this pilot.

| Measure | Definition |
|---|---|
| Coverage | Eligible answers displaying a valid card divided by all eligible answers in the automatic version |
| Coaching participation | Eligible answers with a student’s first coaching reply divided by eligible answers, including skips, in each version |
| Independent follow-through | Recipients of a useful answer who subsequently submit a fresh, unassisted problem on that skill in the same session, divided by recipients |
| Friction | Compare the share who successfully ask a second intended homework question, time to the first useful answer, and reports that the interaction felt blocking |
| Learning check | Compare first independent results on a new problem later, including how many students attempted it. Report missing follow-up data separately. |

Ask “What did you think you had to do before asking your next question?” without prompting an answer. If students believe they must finish the card, change its placement and keep the composer more visible. If taps rise but independent practice falls, investigate the transition into practice. Report observations and counts without claiming the pilot proves learning gains.

## 11. Verification before handoff

Write focused automated tests alongside each change. Use the project's native test tooling and deterministic local fixtures for model responses. Run the relevant app, server and migration tests, then the broadest feasible build and regression checks. Record the exact commands and outcomes. If the iOS toolchain is unavailable, run the tests that are available and provide exact simulator steps for the remaining checks. A passing fixture test is not evidence of real model accuracy or a completed device run.

| Scenario | Expected result |
|---|---|
| New install with required onboarding | Student reaches Ask without choosing an AI course and can ask a real question immediately |
| Update from existing installation | Existing chat, explicit preferences, lesson progress, earned certificates, safety and deletion controls survive |
| Chemistry text and photo | Correct answer and units appear before exactly one automatic reasoning card. No button press starts it. |
| Correct, partial, incorrect and unsure | Each takes the appropriate branch. No duplicated opener. Two misses trigger an explanation. Three replies close the automatic sequence. |
| Student challenges a faulty answer | Merc rechecks and corrects any confirmed error. Invalidated material cannot affect future scores. |
| No response | The student can ask a second question immediately. No score change, nag, forced tap or additional generation while idle. |
| Direct help and exceptions | “Just the answer” and “Show steps” are honored. Clarification, safety, app support and refusals produce no reasoning card. |
| Late or broken card | Delay card generation while sending another photo. The new answer stays in focus. Invalid metadata never hides the answer. |
| Replay and cancellation | Duplicate taps, retry, backgrounding and out-of-order events neither regrade nor resurrect an inactive exchange. |
| Grading boundary | Two guided answers plus one independently correct new item produce 1/1. Skipping the card produces no miss. |
| Practice versus test | A practice miss gets coaching after grading. In test mode no feedback leaks until submission. |
| Handwritten algebra | For “3(x − 2) = 12” followed by “3x − 2 = 12,” identify the distribution error and show that x = 6 |
| Humanities | Explain a theme using supportable evidence. Do not invent a quote or force a number onto an interpretation |
| Calculus | For “Differentiate sin(x²),” give 2x cos(x²). A related question uses the chain rule with a different inner function |
| Mode changes | Choosing “Guide me first” before submission hides the answer. Switching back is easy. Course checks stay guided |
| Single question, no bank | Immediate practice works. Declining persistent saving creates no new durable study record |
| Bank enabled | Repeated requests for help produce no independent score. A fresh valid answer counts exactly once |
| Quiz and progress | Hints, reveals, retries, invalid items, partial sessions and relaunch obey scoring rules |
| No history | Choose a topic works without an onboarding quiz or stale chat dependency |
| Privacy | Saving off, single deletion, full reset and racing callbacks cannot resurrect private records |
| Error handling | Offline, timeout, quota, photo denial, unreadable input, invalid model output and cancellation all have a recovery path |
| Accessibility | Key content and controls remain usable on a small phone and iPad, in dark mode and at large text sizes |
| Legacy features | Original lessons, badges or certificates, course assessment behavior, Debate, Discussion, reminders, reporting and privacy remain reachable and functional |

Review the final diff for unrelated changes, accidental secrets, temporary files, unreachable controls and misleading copy. Run a local clean-install and upgrade walkthrough if the environment permits. Capture screenshots only with synthetic data. Do not mark unrun checks as passed.

## 12. Defer these until the first release has evidence

Keep a short follow-up list for optional exam dates and user-scheduled reminders, more detailed spaced repetition, expanded original AP practice packs, teacher-managed experiences where appropriate, and privacy-preserving progress sharing. Do not build a new classroom platform, social feed, general flashcard editor, account system, full redesign or paid subscription in this pass. If a related feature already exists, preserve it.

If scope pressure arises, prioritize correct answers, automatic adaptive coaching with an always-available composer, one-question practice, saved skills, a five-question review, trustworthy progress and deletion. Finish a coherent flow in preference to several incomplete screens. State exactly what is left and why.

## 13. Final response to me

Include these details in a concise handoff.

1. What changed for a first-time student and for an existing user.
2. Files changed and important architecture decisions, with links to the actual changes.
3. A 30-second chemistry demo showing the automatically displayed question, one adaptive recovery and one independent attempt. Include a second path showing a student ignoring the question without penalty.
4. Tests and builds run, failures fixed, pre-existing issues and checks that remain unverified.
5. Server or configuration dependencies, compatibility, data handling, request costs, rollout and rollback.
6. Where to find store copy, the pilot checklist and measurement plan.
7. The largest remaining product or reliability risk and the next experiment to run.

Begin by inspecting the repository now. Continue through implementation and verification. Keep the product simple enough that a tired student can get help on their first attempt and compelling enough that they come back to practice.
