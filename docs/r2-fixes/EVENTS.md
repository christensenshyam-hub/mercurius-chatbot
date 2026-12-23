# Content-free usage events: the wire shape

App side: `ios/Packages/NetworkingKit/Sources/UsageEvent.swift`. This file is for the server route and the weekly
cohort query. `UsageEventTests` checks the vocabulary block below against the app's code.
No route and no network call exist yet.

## Request

`POST /api/events`, `Content-Type: application/json`, header `X-Session-Id: <anonymous session id>` (as every other
route). The session id is never in the body.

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

`latency` runs from tapping send to the first visible words. Each bucket includes its lower end and not its upper one.
`first_open` is sent once per install, when consent is given.

## What the server must do

- **Check strictly.** An unknown event, field or value, or a missing field: drop that event and never store or log it.
  A body that isn't this shape, has over 50 events or is over 8 KB: 400, without echoing it.
- **Day only.** Store the server's calendar day (UTC) of arrival, not a time. The app sends no time, so an event that
  waited offline counts on the day it arrived.
- **Key.** Store the same keyed hash of the session id as the usage ledger (decision D6), not the id. Erasing a session
  erases its events.
- **Refuse** a session the server knows is locked or under 13: 204, nothing stored.
- **Switch and limits.** Behind a server flag; when off, 204 and nothing stored. Use the route's own rate limit so
  events never use up a student's chat allowance. No model call.
- **Answers.** 204 when handled, dropped events included. 429 or 503 only when nothing was stored: the app then sends
  the batch again. The app does not retry after a timeout, a 400 or any other status, so nothing is counted twice.
- **Retention.** Same period as the usage ledger. Not decided here.

Weekly cohort table: the cohort is the week of a key's `first_open`; each later week counts the distinct keys with at
least one `question_sent`, `practice_finished` or `review_done`. A key with no `first_open` (an install from before
events) goes in its own row. Deleting data or reinstalling makes a new key.

## When the app sends nothing

`UsageEventPolicy.allows` needs all four: the `usageEvents` flag, consent, an age band of 13 to 17 or 18 and over
(under 13 and unknown are refused), and the student's own switch. If any is missing, the queue is emptied and nothing
is recorded for later. So the age step and the consent screen themselves can't be measured.
The queue is in memory, 200 events at most, oldest dropped first.
