# Content-free usage events: the wire shape

App side: `ios/Packages/NetworkingKit/Sources/UsageEvent.swift` (what can be said), `APIClient+Events.swift` (the
request) and `ios/Packages/AppFeature/Sources/UsageEventReporter.swift` (the one place that sends). Server side:
`lib/usageEvents.js`. `UsageEventTests` and `tests/usageEvents.test.js` both check the vocabulary block below against
the code.

**No event belongs to a student.** The request carries no session id and the server keeps a count per day, not a row
per event. The cohort table comes from the app saying how many weeks it has been since its first open.

## Request

`POST /api/events`, `Content-Type: application/json`. No `X-Session-Id` header, no cookie.

```
{"events":[{"e":"question_sent","input":"typed","mode":"ask"},{"e":"answer_shown","latency":"2_5s"}],"v":1}
```

- `v` is 1. `events` holds 1 to 50 objects, in the order they happened.
- Each object has `e` and exactly the fields listed for that event, each with one of its listed values.
- No time, id, version, device, subject, skill, grade or text of any kind. The body is always under 5 KB.

## Vocabulary

```json
{
  "first_open": {},
  "active_week": {"since": ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "over_12", "before_events"]},
  "onboarding_step": {"step": ["agreed", "finished"]},
  "question_sent": {"input": ["typed", "photo"], "mode": ["ask", "guide", "debate", "discussion"]},
  "answer_shown": {"latency": ["under_2s", "2_5s", "5_10s", "10_20s", "20_45s", "over_45s"]},
  "card_shown": {},
  "card_answered": {"result": ["right", "wrong", "not_sure"]},
  "card_failed": {},
  "commit": {"choice": ["shown", "have_answer", "quick_guess", "no_idea", "abandoned"]},
  "practice_started": {},
  "practice_finished": {},
  "practice_failed": {},
  "skill_saved": {},
  "test_date_set": {},
  "review_shown": {},
  "review_done": {},
  "reminder": {"choice": ["allowed", "declined"]}
}
```

`latency` runs from tapping send to the first words. Behind the commit line that is when they were ready, not when the
student tapped. Each bucket includes its lower end and not its upper one.
`card_answered` is the student's first reply to a card. For a tap the server says what it was (`coach_state.pick`). A
typed reply, or one to an older server, is read from the state it left the card in: that is approximate, and with no
skill on the card it isn't counted, because a right reply can't be told from an unjudged one and only the misses would
show. A card that Merc's help answered, or that Merc took back, isn't counted.
`commit` is the line over a new problem's answer: `shown`, then one button or `abandoned` (another message or another
chat instead of a tap). Pressing Stop or leaving before the reply is in counts nothing, not even `shown`.
`first_open` is sent once per install, when consent is given on an install that had never agreed before.
`active_week` goes with the first `question_sent`, `practice_finished` or `review_done` of a week (Monday to Sunday,
UTC). `since` is the number of whole weeks since the week of `first_open`; `before_events` is an install that agreed
before this version, which has no `first_open`.

On the device the app keeps two dates for this (the first week and the last week it counted), nothing else. "Delete my
data" removes both; the next active week then says `before_events`.

## What the server does

- **Checks strictly.** An unknown event, field or value, or a missing or extra field: that event is dropped and never
  stored or logged. A body that isn't this shape, has over 50 events or is over 8 KB: 400, without echoing it.
- **Counts per day.** Table `usage_event_counts (day, event, detail, n)`. The day is the server's calendar day (UTC) of
  arrival. No key, hash, address or time, so there is nothing to erase with a session and nothing to look up.
- **Switch.** `USAGE_EVENTS_ENABLED`, off by default: the app gets 204 whatever it sent, and the body is not parsed,
  logged or kept. It stays off until an adult has approved the privacy wording.
- **Limits.** Its own bucket per network (`EVENTS_IP_PER_MIN`, 240), ahead of the shared one, so events never use up a
  student's chat allowance. No model call. The address is used for that bucket in memory, as on every route, and is
  not stored with the counts.
- **Answers.** 204 when handled, dropped events included. 429 or 503 only when nothing was stored: the app then sends
  the batch again. The app does not retry after a timeout, a 400 or any other status, so nothing is counted twice.
- **Retention.** `USAGE_EVENTS_RETENTION_DAYS`, 90. Undecided by the founder; the daily sweep deletes older days.
- **Ages.** The server keeps no ages and can't tell which app sent a batch, so it can't refuse one from a student under
  13. The app is what holds those back (below).

## The weekly table

`npm run events:cohorts` (`--postgres` for `DATABASE_URL`, `--json`). One row per week of first opens; `w1` is the
week after, and so on. An `active_week` that arrived in week W with `since` n belongs to the installs of week W - n.
`over_12` and `before_events` are listed under the table.

It undercounts a little: a batch lost to a timeout, or waiting when the app is closed, is not sent again. A batch
that arrives just after midnight on Sunday counts in the wrong week. Deleting data and reinstalling both look like a
different install.

## When the app sends nothing

`UsageEventPolicy.allows` needs all four: the `usageEvents` flag, consent, an age band of 13 to 17 or 18 and over
(under 13 and unknown are refused), and the student's own switch. If any is missing, the queue is emptied and nothing
is recorded for later. So the age step and the consent screen themselves can't be measured.
What a chat turn records waits for its reply (`TurnCredit`), and a crisis, refusal or under-13 turn records nothing.
The queue is in memory, 200 events at most, oldest dropped first.
