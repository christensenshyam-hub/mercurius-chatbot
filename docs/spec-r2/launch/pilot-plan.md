# Pilot plan, metrics and the automatic-question comparison (not run)

Spec §10. Nothing here has been run; no participant has been contacted. The targets are
**hypotheses**, never results and never a reason to hold back a build that works.

## 1. The question

Does an automatic "Merc asks" question after every answer get more students reasoning, **without**
discouraging the next homework question? Secondary: do students go on to practice on their own, and
come back?

## 2. Who and how long

- **30–50 opted-in students, 13 and up**, recruited through the club and one or two partner
  teachers (campaign token `school-pilot-2027`). Follow each school's rules for permission; the app's
  own age and consent screens still apply on every device. No incentives tied to usage.
- **Two weeks.** Week 0: one 25-minute moderated session per small group (the comparison, §5). Weeks
  1–2: students use the app on their own as they normally would.
- **Anonymous by design.** Each student gets a code (P01…P50) on a paper slip; the worksheet holds
  codes only. No names, emails, schools, grades, photos or chats are collected by us. If a teacher
  keeps a code↔name list for logistics, it stays with the teacher and is destroyed after the pilot.
- **Synthetic tasks** in moderated sessions (§5); students may also bring their own homework, but
  nothing they type is copied into the worksheet.

## 3. What we can and cannot count

Approved sources only: no new network telemetry, no fingerprinting, no cross-session identifiers,
no third-party tracking. Never logged anywhere: prompts, subjects, skill names, answers, photos,
grades, student identities.

| Spec event | Definition | Source | Pilot-level? |
|---|---|---|---|
| first question submitted | first free-chat question on the device | device recorder `first_question` (once per install) | on moderator devices; worksheet otherwise |
| useful answer rendered | the answer to a counted free-chat question finished streaming, non-empty (never a card reply, "Show steps"/"Explain simply"/"Just the answer"/"Explain more", or a [Q] pick) | device `answer_rendered` | moderator devices |
| eligible answer | the server routed the answer to coaching (a card was due) | server `coach_card_total` open + `none{reason="dropped"|"model"|"cut_off"}` (all users of that server); device `eligible_answer` counts only open, unavailable (older servers) and a card that never came (see the note below) | aggregate; device undercounts |
| card displayed | a valid card arrived (NOT participation) | device `card_displayed` (`retried=yes` = a card fetched by "Retry question"); server `coach_card_total{status="open"}` + `coach_retry_total{status="open"}` (or compare device rows with `retried=no` to `coach_card_total{open}` alone) | yes / aggregate |
| first student coaching reply | first tap/typed reply to a card | device `first_coach_reply`; server `coach_reply_total` (all users, every reply) | yes / aggregate |
| exchange finished | the card closed `finished`/`explained` | device `exchange_finished` (`invalidated=yes` = closed by "Merc was wrong"; `by=merc` = help gave the answer away, not a finished exchange of the student's); server `coach_reply_total{status="finished"\|"explained"\|"invalidated"}` (the server files a "Merc was wrong" close under `invalidated`) | yes / aggregate |
| explicit dismissal | "Move on" | device `dismissed` | moderator devices |
| new question asked | any free-chat question | device `new_question` | moderator devices |
| independent practice started | a practice sheet or Study session opened | device `practice_started`, counting rows with `resumed=no` only (Study rows with `resumed=yes` are the same session reopened in a later run; practice-sheet rows carry no `resumed`); server usage rows for `/api/practice/jobs` and `/api/practice/items` (one row per question and try, so count rows with `answered = 1`; admin stats "top routes") | yes / aggregate |
| independent submission | a graded first attempt the server marks eligible | device `independent_submission` | moderator devices |
| quiz completed | a Study session reached its results | device `quiz_completed` | moderator devices |
| return session | the app opened on a later calendar day after a first question | device `return_session`; server admin stats D1/D7/D30 (all users) | worksheet for the pilot |

- **Device recorder** = `CoachTelemetry` (Pass 4 iOS: `ChatFeature/Sources/Coach/CoachTelemetry.swift`):
  event names and fields from a fixed allowlist of keys and values (enums and small counts) only,
  written to the device log (Console.app, subsystem
  `com.mayoailiteracy.mercurius`, category `coachPilot`) and an in-memory list; nothing leaves the
  device. Readable only on a device connected to the moderator's Mac, so it covers the **moderated
  sessions on moderator-provided devices**, not students' own phones. Simulator:
  `xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "com.mayoailiteracy.mercurius" AND category == "coachPilot"'`.
  The recorder writes at the **info** level, which `log stream` and Console.app hide by default:
  keep `--level info`, and in Console.app turn on Action → Include Info Messages.
  It deduplicates retries, replayed frames and repeated taps; an ignored card records nothing (never a
  failure).
- **Coverage needs the server.** When the model chooses no card for an eligible answer, the app gets a
  plain `coach{status:"none"}` with no reason (the wire does not say why), so the device records no
  `eligible_answer` for it and `card_displayed / eligible_answer` reads too high. The server labels that
  case `none{reason="model"}`. For a pilot-only coverage number, run the moderated sessions on
  **iOS simulators on the moderator's Mac** against a local server there (§6, option L) and read
  `coach_card_total` there. A physical iPhone/iPad cannot reach that server: the app's only local
  address is the DEBUG-only `-UseLocalServer` = `http://localhost:3000`, which on a phone is the phone
  itself, and a release/TestFlight build cannot use it at all (pointing a DEBUG build at the Mac's LAN
  address would need a new DEBUG-only argument: follow-up). On devices against production (§6, option
  P) the counter mixes every user: report it as "all users in the window", not as pilot coverage. Participation (`first_coach_reply / eligible_answer`) has the same, usually
  small, denominator gap: report it as "of the answers that showed or promised a card".
  (Checked end to end in `ios/Packages/ChatFeature/Tests/DemoWireReplayTests.swift` against the server
  deltas in `tests/fixtures/spec-r2/wire/pass4-transcript.json`.)
- **Server aggregates** (`measurement.md` §3): counts across ALL users of that server, never per
  student and never pilot-only. Useful for coverage and volume; not for pilot rates.
- **Worksheet** (`pilot-worksheet.csv`): what the moderator observes or the student self-reports.

**Unmeasurable under these privacy rules** (report as such, don't estimate):
- Per-student day-7 retention or "returned within 7 days" on students' own phones (no identifier
  joins sessions to a student). Use the worksheet self-report at the end of week 1 and week 2, and keep
  "true day-7" (opened on day 7) separate from "any return within the week".
- Whether a student read the answer or the card (rendering is never participation).
- Learning gains. A finished exchange, a correct tap or a completed course view is never proof of
  understanding; the only learning signal is the first independent result on a NEW problem (§5).
- Recommendations to friends (self-report only).
- Pilot vs non-pilot on the server (no cohort marker exists or is added).

## 4. Pilot hypotheses (suggested initial targets; spec §10)

| Metric | Hypothesis | How it is counted |
|---|---|---|
| New pilot participants asking a question | 75% | worksheet: asked ≥ 1 question in week 0–2 / participants |
| …asking at least three questions | 50% | worksheet self-report + moderated-session count |
| …starting a personalized quiz | 30% | worksheet: started a Quick review or Build a test |
| …returning on a different day within seven days | 30% | worksheet self-report (week 1); true day-7 reported separately |
| …who say they recommended it to someone | 20% | end-of-pilot question |

Also report: **answer → independent attempt** = participants who received a useful answer and then
submitted a fresh, unassisted problem on that skill in the same session, divided by participants who
received a useful answer. If it is low, record where they stopped (never saw "Try one on your own"?
tapped it but left the item? got `unclear`?), from the moderator's notes.

Report every figure as "n of N" with N, plus missing data separately. No significance claims from a
pilot of this size.

## 5. The comparison: automatic question (A) vs optional coaching button (B)

No answer-first prototype with an optional button exists in this repository (Pass 1 went straight to
the automatic card). So the comparison uses **two local builds in a moderated pilot**:

- **A (this release):** answer first, the card appears automatically under every eligible answer.
- **B (prototype, NOT built yet):** identical answer-first replies (same server, same prompt, same
  model), but the card starts folded behind one quiet button ("Check my understanding") under the
  answer. Build it as a DEBUG-only launch argument on moderator devices (follow-up list); never a
  production toggle, never shipped, never deployed. Without B, run A alone and report it descriptively.

Design (within-subject, counterbalanced):
- Each participant does **two task sets** of 6 synthetic problems (chemistry stoichiometry, linear
  algebra with a planted distribution error, a derivative, a biology concept, a history/literature
  interpretation, one multiple-choice), matched in difficulty. Set 1 with one version, set 2 with the
  other. **Odd codes: A then B; even codes: B then A**; task sets swap halves so each set meets each
  version equally often.
- Same device, same server, same answer content per problem (the real model; reshoot nothing).
- The moderator only says: "Use it the way you would for homework. Ask whatever you need." No
  mention of the question or the button.
- After each set: one practice item per participant on one skill from that set, chosen before the
  session (the **learning check**: first independent result on a new problem).
- At the end, ask exactly: **"What did you think you had to do before asking your next question?"**
  Write the answer verbatim (no name). Then: "Did anything feel like it was in your way?"

| Measure | Definition (spec §10) | Count from |
|---|---|---|
| Coverage | eligible answers showing a valid card / all eligible answers (A) | server `coach_card_total{status="open"}` / (open + `none{reason="dropped"|"model"|"cut_off"}`), read on a pilot-only local server (§6 option L; on production it is all users in the window); the device ratio `card_displayed` / `eligible_answer` overstates it (note in §3) |
| Coaching participation | eligible answers with a first coaching reply / eligible answers, skips included (A and B) | device `first_coach_reply` / `eligible_answer` |
| Independent follow-through | recipients of a useful answer who then submit a fresh, unassisted problem on that skill in the same session / recipients | device `independent_submission` + worksheet |
| Friction | share who successfully ask a second intended homework question; time to the first useful answer; "it felt blocking" reports | worksheet (second question yes/no, stopwatch or screen recording time), interview |
| Learning check | first independent result on the post-set item, and how many attempted it; missing data reported separately | worksheet |

Decision rules (observations, not proof):
- If students say they had to finish the card before asking again, move the card lower / fold it
  sooner and make the composer more prominent; re-test.
- If taps rise in A but independent practice falls, look at the transition into practice ("Try one
  on your own" placement, the practice sheet) before changing the card.
- If A and B look the same on participation, keep A only if friction is no worse.

## 6. Running it (moderator checklist)

1. Pick one setup per pilot and write it on the worksheet header:
   - **Option P (production, devices):** moderator-owned iPhones/iPads with the released (or
     TestFlight) build, production with `COACH_ENABLED=1`. Console.app attached for the device
     recorder, Action → Include Info Messages on. Server counters are "all users in the window".
   - **Option L (local, simulators):** a DEBUG build on iOS simulators on the moderator's Mac, launched
     with `-UseLocalServer YES`, against a local server on port 3000 with the real key
     (the `measurement.md` §1 server command with `PORT=3000`, never the mock: students must see real answers). Gives pilot-only
     server counters. Simulators have no camera: photo tasks use a synthetic image added with
     `xcrun simctl addmedia booted <file>` and the photo library. Recorder:
     `xcrun simctl spawn booted log stream --level info --predicate 'subsystem == "com.mayoailiteracy.mercurius" AND category == "coachPilot"'`.
   Either way: fresh install, `Delete my data & start over` before each participant.
2. Server: never the mock in a pilot. Option L only: the local server's database
   (`SQLITE_PATH`) holds what students typed, including any homework they brought (§2).
3. Hand the participant their code slip; start the first set; take notes in the worksheet row only.
4. After the session: export nothing but the worksheet. Delete device data. Keep no screenshots with
   student input. Option L: stop the local server and delete its database files
   (`rm -f "$SQLITE_PATH" "$SQLITE_PATH"-wal "$SQLITE_PATH"-shm`), and erase the simulators
   (`xcrun simctl erase <udid>`) after each session.
5. Week 1 and week 2 check-ins: the self-report questions in the worksheet (returned on another day?
   how many questions? started a quiz? recommended it?).
