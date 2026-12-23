# Spec R2 follow-ups (deferred until the first release has evidence)

Spec §12: keep this list short and build none of it in this release. If scope pressure returns,
the order of priority stays: correct answers, automatic adaptive coaching with an always-usable
composer, one-question practice, saved skills, a five-question review, trustworthy progress,
deletion.

## Product (spec §12)

1. **Optional exam dates and user-scheduled reminders** for review (none today; Study never invents an
   exam date, and no presumptive notifications were added).
2. **More detailed spaced repetition** than the current deterministic 3 · 1 · 1 selection
   (`StudyFeature/Sources/Scoring/SelectionPolicy.swift`).
3. **Expanded original AP practice packs** beyond the 12 starter topics
   (`docs/spec-r2/starter-topics.json`), after the trademark/legal line is settled.
4. **Teacher-managed experiences** where appropriate (no teacher controls exist beyond today's).
5. **Privacy-preserving progress sharing** (results stay on the device today).

Not to be built in this line of work: a classroom platform, a social feed, a general flashcard
editor, an account system, a full redesign, a paid subscription.

## Found while building R2 (smaller, evidence-driven)

- **Comparison prototype B** for the pilot (`launch/pilot-plan.md` §5): the same answer-first replies
  with the card folded behind one button, as a DEBUG-only launch argument on moderator devices. Never
  a production toggle.
- **Mac**: render the "Merc asks" card and send `coach_v1`; Study and Progress on the Mac (decision 15,
  I-P3-11). Until then the Mac keeps question-first chat.
- **iPad**: `.sidebarAdaptable` tab style (DESIGN §8; the shared `TabView` was kept, I-P3-11).
- **Typed "save this for review"** in chat (the "Save for review" chip is the only path); a navigable
  source link from a saved skill back to its answer.
- **Short-answer / rubric practice items** (spec §7 starts with single choice and numbers only).
- **Server practice memory across restarts** (`lib/practice/memory.js`, in process, 24 h): the device
  record is the source of truth today; a restart can only make `firstAttempt` more generous.
- **Per-minute limit shared by chat and every practice route** (`SESSION_PER_MIN`, default 10): a fast
  student can meet a 429 inside a minute (Pass 2 I5). Revisit with pilot data.
- **Card readiness on the usage row** (DESIGN §10 `timing.cardReadyMs`): Pass 4 added a histogram
  instead (`coach_card_ready_seconds`); add the column only if the histogram is not enough.
- **Final review deferrals** (PROGRESS "Final review (whole branch)"): a composer reply typed between a card
  reply's `answer_done` and its `coach_state` (composer F2); "Retry question" after a client-side drop after
  `answer_done` (needs a retry token on `answer_done`, composer F8); durable per-card turn high-water so an
  old card token can't fork a card after a restart (server F8; since the R2 fixes it is remembered for 7 days, and an older card is never a first try).
- **Guide-me-first prefix for `coach_v1` clients** still names a "Socratic" button in the app facts
  (Pass 1 S4, kept byte-identical for the golden test).
- **Long threads**: "Jump to latest" sometimes needed a second tap after sending under a very tall
  message (Pass 2 finisher, not investigated).
- **Daily Debate** (#151–#157, merged into `merc-motion-overhaul`, ships off): expected conflict files are in DESIGN §12; its entry
  button goes in Ask's `askHeaderAccessory` slot.
- **Site conversion brief** (14 parts, deferred by the founder) and the R2 site copy
  (`launch/website-copy.md`) once the release is live.
- **Pilot on real devices with pilot-only counters** (Pass 4 finisher F6): a DEBUG-only launch argument that
  points a DEBUG build at the Mac's LAN address (today `-UseLocalServer` is `http://localhost:3000` only).
  Until then: Option P (production, all-user counters) or Option L (simulators) in `launch/pilot-plan.md` §6.
- **Settings footer copy**: "built to help you think critically about AI, not think for you" is a mission
  line from the question-first era; review it with the store and site copy (founder decision).
- **Device checks not run in R2**: iPad (`.sidebarAdaptable` follow-up above), iPhone SE size, VoiceOver
  (incl. the onboarding "Opening" state), keyboard navigation, reduce motion, the camera UI on a device.
