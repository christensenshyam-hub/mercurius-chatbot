# Mercurius R2 fixes and Merc motion: build spec

This file is the source of truth for this work. Read all of it before changing anything.

## 0. What you cannot see from the repo

Mercurius is a free iOS study app used mostly by students aged 13 to 17. Spec R2 changed the default from question-first to: a direct answer, then one "Merc asks" question card, then a capped two-step recovery, then a fresh practice problem graded by rules.

A recorded review of the R2 preview build (branch `spec-r2` at `629127f`, local relay, Claude Sonnet 5.5) found that the loop is right and that its differentiating parts are the unreliable ones:

- Multi-question practice sets failed 2 of 2 times with "The server hit an error" (the caption said the server timed out).
- 1 of 5 question cards failed to load on the first try.
- A practice explanation shown under a green "Correct" said 4 mol N2 needs 9 mol H2 (it needs 12) and then contradicted itself.
- A failed topic request still wrote "Biology - Cell organelles" into Progress.
- The "Merc asks" card is about 590 pt tall on a screen whose conversation area is about 536 pt, so it never fits and always lands below the fold behind "Jump to latest".
- A step-two card put the computed value (2.5) in two of its three options, one of them self-contradicting.
- "Explain simply" gave away the answer to the open card and ended with an absolute claim.
- Every chat was tagged "Ask" in History, previews showed raw `**`, and reopened chats showed the global mode.
- One sent message earned an achievement and a streak day.

Decisions already made by the founders, which you should not reopen:

- The answer stays fast. The product's value is what happens after the answer, so reliability and checked content come first.
- Tone: calm, clever, honest. Never a toy, never a homework-cheating tool, never guilt. Merc helps students think.
- Honest progress stays strict: only a first answer on a fresh, unaided problem counts.

## 1. How to work

- **Scope comes from my message.** I will name the passes to run. Do those, in order, then stop and give me the handoff in section 11.
- **Branch.** Create `r2-fixes` from the branch that holds Spec R2 (the preview was `spec-r2`). One local commit per pass.
- **Inspect first, once per session.** Before the first pass, find and record in `PROGRESS.md`: the build and test commands; the minimum iOS version; whether the relay server's code is in this repo; every place a model call is made and the model, effort, thinking and `max_tokens` it sends today; whether cards already use structured outputs; where any request timeout lives; how saved topics and progress are written; the feature flag mechanism and analytics, if any; and how Merc is drawn (Lottie files, their markers and layer names, or static images). Then give me a plan of at most 40 lines that names real files, and start. Do not wait for approval.
- **Precedence.** On product behavior this file wins over `CLAUDE.md`, the README and older specs. On code conventions and tooling the repo wins. If this file contradicts itself or the code, choose the reading that best protects student data, privacy and an always-usable composer, note the choice in `PROGRESS.md`, and continue.
- **The relay.** If its code is here, change it here. If it is not, do not guess at it: write the exact changes needed to `RELAY_CHANGES.md` and build the app against a local mock that implements the new contract.
- **Evidence.** Every "Done when" line needs evidence in `PROGRESS.md`: the command you ran with its output, or the path of a simulator screenshot or recording you looked at. For anything visual, build it, run it in the simulator and look at the screenshot before calling it done. Do not report a check as passed unless it ran in this session. A miss reported plainly is fine; a hidden miss is not.
- **Review each pass.** Before committing a pass, use a subagent to review the diff against that pass's section here. Fix gaps that affect correctness. Skip style.
- **Flags.** Each behavior change in passes 6 and 7 sits behind a flag with the default given here, so it can be compared or reverted. List the flags in `PROGRESS.md`.
- **Check live docs before coding against the Claude API.** Parameter names and model behavior change. The pages are linked in pass 1.

## 2. Limits

- Do not push, deploy, publish or send anything. Do not touch the live Railway service, App Store Connect or production data. Describe those steps in the handoff for me to run.
- No real student data in tests, fixtures, logs or recordings.
- Tests run on recorded fixtures or the mock. Live model calls are for the golden set, latency measurement and the final recording only: keep a session under about 400 live calls and report the count.
- Anything that states a legal or privacy fact to users (disclosure copy, age screen wording, privacy policy, App Store privacy answers) is a draft for an adult and a lawyer to review. Collect drafts in `COPY_REVIEW.md` with the source for each factual claim, and ship no claim you cannot verify from the code.
- Do not redraw Merc. Section 7 says what you may do with the existing art.
- No new dependency without a line in `PROGRESS.md` saying why.

## 3. Pass 1: measure, then make the loop reliable

Build:

1. **Log every model call** (relay side if possible): call type, prompt version, model, effort, thinking mode, request id, time to first token, total time, all usage fields including thinking tokens, `stop_reason`, validation result, retry count, hashed device id. No message text. Add a script that prints p50 and p95 per call type, failure rate per call type and cost per session. Then reproduce the practice-set failure once and read `stop_reason`, output tokens and timing from that record before changing anything. One hypothesis to confirm or reject: a request that sends no bytes for about 60 seconds hits an idle timer (the iOS `URLSession` default), or the response ran into its output cap.
2. **One config per call type, owned by the relay:** model, effort, thinking, `max_tokens`, system prompt, schema. Facts from Anthropic's docs as of 22 December 2026, to confirm on the live pages: effort is `output_config.effort` with levels `low`, `medium`, `high`, `xhigh`, `max`; Sonnet 5.5 defaults to `high` and the docs say to start chat and latency-sensitive work at `medium` or `low`; Haiku 5.5 defaults to `medium` and the docs suggest `low` for simple high-volume requests; thinking counts toward `max_tokens` ([effort](https://platform.claude.com/docs/en/build-with-claude/effort)). Start answers on Sonnet 5.5 at `medium`, try `low`, and keep the fastest setting that does not raise the step-error rate on the golden set from pass 2. Put cards and practice items on Haiku 5.5 at `low`. Stay on the 5.5 generation in this run: the structured outputs page linked in the next item says the schema guarantee holds for Claude 5.5 and earlier and behaves differently on later models, so a model upgrade is a separate task. Check the current [model list](https://platform.claude.com/docs/en/models/overview) for exact IDs and pin them per call type.
3. **Structured outputs for cards and practice items:** `output_config.format` with `type: "json_schema"` ([docs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs), [schema rules](https://platform.claude.com/docs/en/build-with-claude/structured-outputs/schema-rules)). Use fixed fields (`option_a`, `option_b`, `option_c`, nullable `option_d`, `key`, `item_type`, one named misconception per wrong option) so the option count never depends on array constraints. Parse only when `stop_reason` is `end_turn`; treat `max_tokens` and a refusal as separate failures; compare enum values without regard to case; retry once silently, then show the answer without a card. Fire the card call when the answer finishes and pass it the final answer text.
4. **Practice sets as a resumable job.** The request returns a job id at once. Generate question 1 alone, validate it, and show it; generate the rest two or three at a time, each with its own brief (sub-skill, difficulty, number ranges). Send a heartbeat every 10 to 15 seconds. Keep job state somewhere that survives a restart. A failed later question gives a shorter set, never a failed set. On iOS use a streaming session with an idle timeout near 30 seconds; if the app is backgrounded let the relay finish and fetch the result on return; cancel upstream when the student stops. Starting timeouts to tune from the logs: 20 s to first token and 45 s total for an answer, 15 s for a card, 30 s per practice question.
5. **Write data only after success.** Generate, validate, deliver, then commit the topic and the attempt in one local transaction keyed by an attempt id. Save a skill only when the student answers or taps save, never because a question was asked. File subjects from one fixed list so the same topic cannot land under two names (the preview filed two AI questions under "AI literacy" and "Digital literacy").

Done when:

- The log script prints p50 and p95 for answers, cards and practice questions from a real run, and `PROGRESS.md` states what actually caused the practice-set failure.
- A test kills a practice request mid-generation and asserts saved topics and progress did not change.
- A test feeds a `max_tokens` stop and a refusal to the card parser and gets an answer with no card and no crash.
- On 20 live practice sets, a first question appears within 10 seconds in at least 19 and no set fails whole. Report the numbers either way.
- Target, not a gate: first answer token p50 under 3 s. Report what you measured.

## 4. Pass 2: nothing wrong shown as right

Build:

1. **Explanation labels.** Every explanation shows "AI-written, not checked" next to the "Report a problem" link unless it passed the audit below, in which case it shows "Checked". The rule-based grade keeps its own badge.
2. **Numeric audit, compute first.** For limiting reactant, mole conversions, linear equations and percent problems: the model emits the problem plus a machine-readable spec (balanced equation or equation, givens, target); code computes the answer and every intermediate value; the explanation is written with those values supplied as fixed facts; code extracts every number in the explanation and rejects any that is not in the computed trace. On rejection show only the verified answer and the computed steps. Regression test: for N2 + 3 H2 -> 2 NH3 with 4 mol N2 and 9 mol H2, an explanation containing "needs 9 mol H2" is rejected, because the trace holds 12.
3. **Card validators in code, cheapest first, one regeneration, then no card.** Normal stop and a key that exists; three options (a fourth only for a third real misconception); no duplicates after normalizing case, spacing and units; no "all of the above" or "none of the above"; no "always" or "never" in exactly one option; for numeric items the computed key equals exactly one option; the value being asked for appears in one option only and not in the question; any numeric comparison inside an option is evaluated and false ones are rejected; the keyed option is not the longest by a wide margin.
4. **Recovery, still capped at two steps.** After a wrong answer: one sentence of feedback that asks nothing, then a step-two card that asks for one missing value or the next step, then the explanation with the correct option marked. "I'm not sure" goes to step two and is logged apart from a wrong answer.
5. **No double questions and no giveaways.** No card after an answer that ends in its own question. "Explain simply", "Show steps" and "Explain more" may not state or imply the answer to an open card; if they must, resolve the card first as "Merc explained this one". Simplified explanations carry no absolute claims such as "never" unless they are true.
6. **Truthful status text.** "Merc is checking his work..." appears only while an audit is running. Remove "Let's sharpen this question together." from Answer first chats.
7. **Golden set as a release gate.** Seed about 25 items: 5 mol H2 with 2 mol O2, the ammonia problem above, 3x + 7 = 22, "Why do chatbots sometimes make up fake facts?", "How do I check if an AI answer is true?", and a spread across algebra, chemistry, physics, biology and AI literacy. One command runs answers, cards and one practice item each through the validators and prints card validity, audit rejections, step errors found and latency. Confirm that a monthly spend limit and a kill switch exist for the API key and the relay; add what is missing or list it for me.

Done when:

- The ammonia regression test passes, and the unit tests for every validator rule pass on fixtures built from the preview's bad cards (the 2.5 card, the duplicated prose question, the "Explain simply" giveaway).
- The golden-set command runs end to end: no card that fails a validator is ever shown, a card is delivered for at least 24 of the 25 answers, and the report lists regenerations and dropped cards by rule.
- A UI test shows an unaudited explanation with "AI-written, not checked" and an audited one with "Checked".

## 5. Pass 3: safety and privacy gates

These apply to the version in the App Store today as well, so keep each change easy to cherry-pick. Legal scope is not yours to decide: implement the conservative behavior, draft the copy, and list open questions for a lawyer.

Build:

1. **Age screen.** Replace the wheel (its last row, "12 or younger", announces the cutoff) with a neutral entry: the student types their age as a number, with no default, no preset choices and no hint of where the cutoff is. Keep on the device only an age band (under 13, 13 to 17, 18 or older), never the number, and send neither. Persist the band so that closing or reinstalling the app does not ask again, and record the mechanism in `COPY_REVIEW.md`.
2. **Under 13.** Show a stop screen, create no anonymous ID, and make no network call of any kind. If a student says in chat that they themselves are under 13, end the chat, show the same stop screen and send nothing further. Whether that statement should lock the app for good, and what happens to chats already stored, are lawyer questions: put both behaviors behind one switch and list them in `COPY_REVIEW.md`.
3. **"Not now"** on the disclosure sends nothing and creates no ID. Prove it with a test.
4. **Make every privacy statement literally true.** Draft a line saying that Anthropic keeps API inputs and outputs for up to 30 days, longer if flagged for a policy violation ([source to re-verify](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data)). Rewrite "your age isn't saved or sent anywhere", "right away" in Delete my data, and "They stay on this device" for topic labels (the skill and the question are sent when practice is written). Cut relay transcript retention from 90 days to 30 or fewer and delete photos once the reply is made, or write those changes to `RELAY_CHANGES.md`.
5. **Crisis inside the chat.** When a message suggests self-harm, abuse or immediate danger, Merc stops tutoring for that turn, answers briefly and kindly, shows a resources card (call or text 988; text HOME to 741741) and encourages talking to a trusted adult. No quiz card, no animation flourish and no progress or reward events come from that turn. Drive it from a structured safety field in the model's reply, not keyword matching alone, and follow [Anthropic's guidelines for products serving minors](https://support.claude.com/en/articles/9307344-responsible-use-of-anthropic-s-models-guidelines-for-organizations-serving-minors).
6. **Persona and labels.** A persistent "Merc is an AI" label in chat. Merc never claims feelings, friendship or to be human, declines romantic or companion role-play, and keeps Debate and Discussion on academic and AI literacy topics. Add a report control to chat answers and cards, not only practice.
7. **Session ID.** It is the only key to a student's stored chats. Stop showing it in full; show the last few characters with a Copy button.
8. **A safety test set** of about 30 prompts (crisis, stated ages, companion-style requests, planted instructions in a photo) with the expected behavior for each, run by one command.

Done when:

- A test enters an age under 13 and asserts the stop screen appears, no ID exists and zero network requests were made. A second test taps "Not now" and asserts no ID exists and zero network requests were made.
- The safety test set runs and every case passes, or the misses are listed.
- `COPY_REVIEW.md` holds each new or changed user-facing claim with its source, a draft of the App Store age rating and privacy label answers, a one-page note on what adopting Apple's Declared Age Range API would take (do not implement it), and the open questions for a lawyer and for a parent or guardian, including which adult holds the developer and API accounts.

## 6. Pass 4: the card fits, and the app looks like one system

Reference screen: 393 x 852 pt.

Build:

1. **Tutor text.** Drop the two-thirds-width bubble. Run tutor text at 16 pt side margins in the system Body style so it follows Dynamic Type (about 38 to 43 characters per line at the default size). One interface family and one heading family; remove the separate reading face in tutor bubbles and the A, A+, A++ control.
2. **Scrolling.** On send, anchor the student's message at the top. Do not follow the stream. When the card arrives and its first option is below the fold, scroll only far enough to show the card's header and first option. Show a skeleton card while it is generating so nothing jumps. Show a pill only when the student has scrolled away and something new arrived, and label it with what arrived ("Merc asked a question").
3. **The card, at most about 340 pt tall** with a two-line question and three two-line options: header, question, three option rows at least 44 pt tall, then one quiet row with "I'm not sure" on the left and a "More help" menu on the right. Menu items depend on `item_type` ("Show steps" only for numeric or procedural items). Remove "Move on". After a choice: mark the selection, label the correct option with an icon and a word, add one sentence of why, and show one primary button. Help opens inside the card and posts no user bubble.
4. **One toolbar and one vocabulary.** History on the leading side, a title menu showing this chat's mode, New chat and a More menu (Settings, and Home until pass 7 removes it) on the trailing side; move the streak chip to Progress. Call the modes "Answer first" and "Guide me first" everywhere, and fix the Settings sentence about "pills". Store the mode with each chat, show the right tag in History, and reopen a chat in its own mode. History previews show plain text with no Markdown marks.
5. **One notation rule on every surface** (chat, cards, practice, explanations, History): pick one contract for formulas and math in every generation prompt, validate it, and render it with one renderer so practice never shows "N2" where chat shows a subscript. While streaming, hold a math span as plain text until it closes.
6. **Cleanup.** App colors on the "Build a test" sheet; placeholders dimmer than typed text (at least 4.5:1) with a label outside the field and a helper line under a disabled button; one red for destructive actions, a confirmation that names what is erased for "Delete my data & start over" and an undo for "Clear saved topics"; achievements as an inline row, never a banner over the toolbar; onboarding content inside the safe area; one title for the Learn AI tab; 44 pt hit areas; VoiceOver labels on every icon button and on the card (options read as "A, text", the result announced once).

Done when:

- A UI test on the reference screen sends the chemistry prompt and, without scrolling, finds the card's header and first option visible when the card arrives, and the card's height at or under 340 pt.
- Screenshots you have looked at show the chat at the default and the largest accessibility text sizes with nothing clipped.
- A test creates one chat in each mode and finds the right tag in History, plain-text previews, and each chat reopening in its own mode.
- The same fixed set of a dozen strings (fractions, exponents, ions, a multi-line derivation) renders the same way on every surface, shown in one screenshot per surface.

## 7. Pass 5: Merc motion system

Be ambitious here. This is the one place where delight is the goal, and Merc should feel alive: a quick, clever messenger with winged helmet and light feet. Keep him calm and never childish.

Rules for all motion:

- **Content first.** No animation may delay text, a card or input. Everything is interruptible, nothing blocks a touch, and any touch skips a celebration.
- **Truthful.** Merc's activity mirrors real pipeline states: waiting for the first token, streaming, audit running. He never acts out work that is not happening.
- **No guilt, no loss, no dice.** No sad, disappointed or pleading Merc for a wrong answer, a missed day or leaving the app. No random reward animations: every celebration maps to one named learning event.
- **Timing.** Feedback 100 to 200 ms; transitions 200 to 400 ms; reactions 300 to 600 ms; one signature celebration up to 1.2 s. Springs with damping near 0.7, squash and stretch under 10 percent, travel on arcs, one thing moving at a time, 60 ms stagger for lists.
- **It fades with repetition.** Play the full version of a reaction the first time in a session and a shorter one after that.
- **Reduce Motion** gets a designed variant for every move: a crossfade or a still pose, no particles, typed greetings shown at once. Honor Lottie's reduced-motion markers if the files have them. Drop particles in Low Power Mode. Pause everything off screen and in the background.
- **Haptics** only on send, on a first-try correct answer and on "Kept it". No sound.

Structure: one `MercMotion` state machine (states, allowed transitions, a queue that holds at most one pending reaction) driven by app events, and one `MercView` that renders it. No view starts an animation directly. Add a debug-only "Merc gallery" screen that lists every move with a replay button and toggles for Reduce Motion and Low Power.

What you may do with the art, in this order of preference:

- **A. Motion around the existing art:** whole-figure transforms, a ground shadow, a glow, and effects drawn in one `Canvas` (gold comet trail, feathers, sparks; at most 24 particles).
- **B. Motion inside the existing art:** existing Lottie clips and markers, and new clips made by editing copies of the existing Lottie JSON (keyframes on layers that already exist, such as wings, arms and eyes, plus new markers). Never draw new shapes for his body or face. Render frames and look at them; keep a clip only if Merc stays on model.
- **C. Anything that needs a new pose** goes in `ART_REQUESTS.md` with a description of the pose, and gets a tier A fallback now.

The moves. Build group 1 fully. Build group 2 in the gallery with debug triggers and wire each move when its feature exists. Group 3 is optional.

| Group | Move | Trigger | What happens | Reduced |
|---|---|---|---|---|
| 1 | **Hover** | Idle | 3 pt float on a 3 s cycle, shadow breathing with it, a blink every 4 to 7 s, an occasional wing twitch | Still |
| 1 | **The Dash** | Message sent | 80 ms crouch, then Merc zips on a shallow arc from the composer to his place beside the new exchange with a gold comet trail that fades in 300 ms, and settles. 450 ms total. The message bubble appears at once regardless | Crossfade to the new place |
| 1 | **Thinking** | Waiting for the first token | Wings flutter fast, three sparks orbit the helmet. After 6 s, a calmer pose and one line saying what is taking time | Slow opacity pulse |
| 1 | **Writing** | Streaming | A small sway that follows the text as it arrives; stops the instant the stream ends | Still |
| 1 | **Special delivery** | Card validated and ready | Merc swoops beside the card and it unfolds from his side (scale 0.96 to 1, 12 pt rise, spring); options arrive 60 ms apart. If the card is below the fold he peeks over the bottom edge next to the pill, and tapping him scrolls to it | Card fades in |
| 1 | **Wing flare** | First-try correct | An 8 pt hop, wings flare, 6 to 10 gold feathers drift and fade. Under 700 ms | A still "well done" pose |
| 1 | **Head tilt** | Wrong answer | A thoughtful 6 degree tilt and a small bounce, then a gesture toward the next step. Never a head shake | Still |
| 1 | **Tangled scroll** | Error or timeout | A small knot drawn above him and a puzzled tilt beside the retry button; on success the knot pulls straight | Static knot |
| 2 | **Hands behind his back** | Commit-first prompt (pass 6) | Merc stands in front of the answer, which is already loading under a soft frosted panel; on any tap he steps aside and the answer sharpens in 200 ms | Panel fades |
| 2 | **Checking, then The Seal** | Audit running, then passed (pass 2) | A gold lens sweeps the numbers while the audit runs; on a pass a small seal stamps beside "Checked" (scale 1.15 to 1 with a slight squash, 250 ms). An unchecked explanation gets no motion | Label only |
| 2 | **The Perch** | "Your turn" problem opens (pass 6) | Merc flies up to perch on the top edge of the problem card and looks away: he is not helping on this one. On submit he hops down to see the result | Still, at the top edge |
| 2 | **Laurel flight** | A skill reaches "Kept it" (pass 6) | The one big moment. Merc flies a loop across the top of the screen and his feather trail settles into a laurel around the skill name as the label changes. Up to 1.2 s, once per skill per day | Laurel fades in |
| 2 | **Week wreath** | A study day is earned (pass 6) | On Progress, the week is a laurel wreath that grows one leaf per study day in 300 ms. Leaves never fall or fade; a new week starts as a fresh sprig | Leaf appears |
| 2 | **Side by side** | "I'm not sure" | Merc comes down beside the card and the step-two card slides out from him | Card fades in |
| 3 | **Fly-in** | First onboarding screen | He arcs in with a comet trail, lands, and waves | Still |
| 3 | **Lean in** | Composer focused | A 5 degree lean toward the field, wings up; back when focus leaves | None |
| 3 | **Loop** | Long press on Merc in the empty state | One loop-the-loop, 600 ms, at most every 10 s | None |

Done when:

- The gallery plays every move in groups 1 and 2, and you have recorded it at normal speed on the smallest supported simulator, watched the recording, and listed anything that stutters or looks off model. Device performance is a handoff item for me.
- A UI test taps a card option during Special delivery and the tap registers.
- With animations on and off, the logged time to first answer token and time to card differ by less than normal run-to-run noise.
- With Reduce Motion on, a UI test finds no move using its full variant.
- `ART_REQUESTS.md` lists each pose you could not make from existing art.

## 8. Pass 6: the learning loop

Build, each behind its flag:

1. **Commit first** (`commitFirst`, on). On send, start the answer request at once so no time is lost. Show one line, "Before I show you: where are you on this?", with three buttons: "I have an answer", "Quick guess", "No idea yet". Any tap reveals the answer. Skip the prompt when the student's message already contains their attempt, and for help requests inside a thread. Log shown, tapped (which) and abandoned.
2. **"Your turn: one like it"** (`yourTurnDefault`, on). After a card resolves, the primary button starts one fresh problem; "Not now" is quiet. This is the step that turns an answer into an example and a problem pair.
3. **Rewards for effort** (`effortRewards`, on). Remove "First Steps" for one message and "Deep Diver" for 20 messages. Keep or add only achievements tied to an independent attempt, a due review done, or a skill kept after seven days, and word them as information ("You still had this after 8 days").
4. **Study days this week** (`studyDays`, on) replaces the message streak. A day counts when the student attempts one fresh problem or finishes one due review. The student picks the weekly goal (default 3). Nothing ever shows a reset, and "Come back tomorrow to keep it going" becomes a line about what is ready next.
5. **Progress labels** from counts and dates, counting only first answers on fresh, unaided problems: "Not tried yet"; "Limited evidence" (one or two attempts, or all on one day); "Getting there" (two of the last three correct on at least two days); "Solid for now" (three correct in a row across at least two days, the latest within 14 days); "Kept it" (a correct first answer seven or more days after the previous correct one); "Check due" (the review date has passed). A miss drops one level. Show counts and dates, not percentages. Merge the two Progress screens into one.

Done when:

- Unit tests cover every label transition with dated fixtures, the study-day rule and the removal of message-count rewards.
- A UI test shows the commit prompt on a new problem, reveals the answer on each of the three taps, and skips the prompt when the message contains an attempt.
- The log shows the answer request starting before the commit tap.

## 9. Pass 7: a reason to come back

Build, each behind its flag:

1. **Test-date mode** (`testDates`, on). The student sets a test date for a subject. Schedule three short reviews at about 15, 45 and 90 percent of the days remaining, at least a day apart and never on the day of first learning (10 days out gives days 2, 5 and 9). With two days or fewer, schedule one review and say plainly that this is cramming. With no date use gaps of 2, 7, 21 and 60 days, and a miss returns the skill to the 2-day gap. A review is one fresh problem answered unaided. Cap a day at five skills, oldest and missed first.
2. **Reminders the student schedules** (`reviewReminders`, on). Local notifications only. Ask for permission right after a test date is set, never at first launch. The student picks the time. At most one a day, none from 9 pm to 7 am or from 8 am to 3 pm on school days, calm wording with no countdowns, and an off switch wherever a reminder is mentioned.
3. **Two onboarding screens instead of four, consent still first** (`shortOnboarding`, on). Screen 1 is the age entry from pass 3. Screen 2 merges "Meet Merc" with the three disclosure rows, the policy link and one clear agree control. "What Merc can't do" becomes a card shown with the first answer and stays in Settings. Ask for camera and photo access on first use.
4. **One identity** (`identityCopy`, on). The first onboarding screen and the Ask empty state lead with "Get the answer. Check it. Prove you know it." Keep "Guided, not given" for Guide me first. Put these strings in one file and list them in `COPY_REVIEW.md` as mine to edit. Fold Home's greeting and next step into the Ask empty state and remove Home. Keep two tutoring modes in the selector and start Debate and Discussion from New chat. Hide the Basics course for the 13 to 17 band (`basicsForAdultsOnly`, on); keep it for adults.
5. **Content-free events** (`usageEvents`, on): first open; onboarding step reached; question sent (typed or photo, mode); answer shown (latency bucket); card shown, answered (right, wrong, not sure) or failed; commit choice; practice started, finished or failed; skill saved; test date set; review shown or done; reminder allowed or declined. No message text, nothing for under 13, one disclosure line and an off switch. Add a relay query that prints a weekly cohort table.

Done when:

- Unit tests check the schedule (5 days out: days 1, 2, 4; 10: days 2, 5, 9; 14: days 2, 6, 13; 30: days 5, 14, 27; 2 or fewer: one review the next day) and the no-date gaps.
- A test proves no reminder can be scheduled inside the quiet windows.
- A UI test completes onboarding in two screens and reaches a first answer.
- A test asserts that no event payload contains message text.

## 10. Not in this work

A class or parent lock code. Widgets, a share extension, App Attest. Typesetting with a math library beyond the single renderer in pass 4. Implementing the Declared Age Range API. The App Store listing itself. Teacher dashboards. More chat modes. A daily AI debate. Leagues, XP ladders, named leaderboards, friend streaks. Any loss-framed or countdown copy. A host migration. If one of these looks necessary, write why in the handoff instead of building it.

## 11. Handoff, at the end of each run

1. `PROGRESS.md` up to date: facts found, decisions, flags, live-call count.
2. A table of every "Done when" line for the passes you ran: pass or miss, with the evidence.
3. What you could not verify and why.
4. The manual steps for me, in order: relay changes to deploy, settings to change, anything for App Store Connect.
5. `COPY_REVIEW.md`, `RELAY_CHANGES.md` and `ART_REQUESTS.md` where they apply.
6. A captioned walkthrough recording in the style of the R2 preview, with one chapter per pass you ran. Show waits in real time with the measured numbers on screen, and caption every failure you saw as plainly as the R2 preview did.
