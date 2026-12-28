# Daily Debate: server API (PR A)

The wire contract for Daily Debate. The iOS, Mac, web, eval and admin PRs are built from this file. The plan is `Mercurius Daily Debate Plan 2026-12-18.md` (the founder's copy); this file is what the server actually does.

Code: `lib/dailyDebate.js` (pure rules: numbering, the score, the validator, fallbacks, streaks), `lib/dailyDebateRoutes.js` (routes), `lib/dailyDebateTopics.js` + `lib/dailyDebateTopicCandidates.js` (topics), `prompts/daily-debate.md` (the round prompt), `db.js` (`dd*` helpers, 4 tables), `lib/quotas.js` (the `debate` / `debate_web` kinds).

---

## 1. Switches (everything ships dark)

| Env | Default | Effect |
|---|---|---|
| `DAILY_DEBATE_ENABLED` | off | Off: `GET /today` answers `enabled: false` (no topic), every POST answers `404 disabled`. |
| `DAILY_DEBATE_WEB_ENABLED` | off | Web play, on top of `DAILY_DEBATE_ENABLED` (the master switch: with it off nothing plays, web included). Off: a **web** request gets the disabled answers above, and so does any round of a debate the web started (whatever that request says it is); the apps are unaffected. |
| `DAILY_DEBATE_PRIVACY_CHECK` | off | Off: Mars's first privacy flag in a debate shows the notice (at most once per debate, 5.1). On: a flag is also dropped when the argument holds no possible personal detail (5.1). **Founder decision**: it changes who sees the privacy notice. |

`1` or `true` turns a flag on. All are read on every request (no restart needed when Railway restarts with a new value; changing a Railway var restarts anyway).

**Launch day.** Puzzle #1 is `LAUNCH_DAY` in `lib/dailyDebate.js` (`2026-12-21`, set at the web launch; permanent, never changed). Before it, `/today` answers `reason: "not_started"`. `DAILY_DEBATE_LAUNCH_DAY=YYYY-MM-DD` moves it for local runs and tests only; a deployed server (`NODE_ENV=production` or any Railway environment) ignores it.

---

## 2. Requests: headers, identity, surface

| Header | Routes | Notes |
|---|---|---|
| `Content-Type: application/json` | POSTs | Body ≤ 32 KB. |
| `X-Session-Id` | `GET /today` | The anonymous session id, **never** in a URL or query string. Optional: without it `/today` returns the puzzle with no attempt and empty stats. Present but invalid → `400 invalid_session`. POSTs carry `sessionId` in the body instead. |
| `X-Time-Zone` | all | The device's IANA zone name (`TimeZone.current.identifier` on Apple, `Intl.DateTimeFormat().resolvedOptions().timeZone` on the web). **Never** send a date or time. Missing or unknown → New York (`zoneFallback: true` on `/today`), never an error. Aliases resolve (`Asia/Kolkata`, `UTC`, `US/Pacific`). The server never stores it. |
| `X-Client` | `GET /today` (POSTs may use body `client`) | `ios` \| `mac` \| `web`. Default `ios`. |
| `Origin` | (browser) | **Any `http(s)` Origin makes the request `web`**, whatever `X-Client` or `client` say. The native apps send no Origin. |

**Session id.** `^[A-Za-z0-9_-]{1,64}$`; the apps' Keychain id (32 chars) or, on the web, the id the web app already keeps in `localStorage` under `merc_session_id` (`merc_` + 48 hex chars; mint it the same way if absent). A POST with a session the server has never seen creates it and counts against the network's `IP_DAILY_NEW_SESSIONS` (60/day), like every model route. `GET /today` never creates a session.

**Surface.** `ios` / `mac` are "the app". `web` is the website: it needs `DAILY_DEBATE_WEB_ENABLED`, a `consentVersion` on `/start`, its own budget and its own per-network start cap. An attempt remembers the surface that started it (`client`), and its rounds are billed as `debate_web` if either the attempt or the request is web.

**What the web gates bind.** A browser can't drop its `Origin` (an opaque context such as a sandboxed iframe or a `file://` page sends `Origin: null`, which also counts as web and never gets CORS headers on these routes), so any request with an `Origin` is web, and the web's switch, start cap, budget and `consentVersion` hold for anything the website (or any browser) sends. A non-browser script that omits `Origin` and says `client: "ios"` is treated as the app and skips them; what bounds it is the network's debate bucket (`IP_DAILY_DEBATE_USD`), the network's new sessions (`IP_DAILY_NEW_SESSIONS`), the 10-call cap per puzzle and the day's `DAILY_DEBATE_BUDGET_USD`. Size those knowing the web caps can be skipped by a script.

**CORS.** `/api/daily-debate/*`, and `DELETE /api/session` (Delete my data on `/debate`, with its preflight), admit `DAILY_DEBATE_WEB_ORIGINS` (default `https://trymercurius.com,https://www.trymercurius.com`) even when `ALLOWED_ORIGIN` is set; every other route (`GET /api/session` included) keeps `ALLOWED_ORIGIN`'s rule. Allowed request headers include `x-session-id`, `x-time-zone`, `x-client`. No cookies are used: call `fetch` without `credentials`. The debate page's CSP (a meta tag written by `scripts/build-site-chrome.mjs`; the site has no `_headers`) allows `connect-src` to the production API only; for local testing, `scripts/serve-debate-local.mjs` adds `localhost` and `127.0.0.1` to the copy it serves.

---

## 3. `GET /api/daily-debate/today`

No model call. Creates no session. `Cache-Control: no-store`. Rate-limited per IP (`CHAT_IP_PER_MIN`).

### 3.1 Disabled (flag off, or a web request with the web flag off)

```json
{ "enabled": false, "webEnabled": false, "available": false, "reason": "disabled",
  "puzzle": null, "attempt": null, "openAttempt": null, "canStart": false, "stats": null, "nextInSec": null }
```
`webEnabled` is true only when both flags are on. Apps: hide the card. Web: show the calm "coming soon, play Mercurius in the app" state.

### 3.2 Before launch day

```json
{ "enabled": true, "webEnabled": false, "timeZone": "America/Chicago", "zoneFallback": false,
  "day": "2026-12-20", "nextInSec": 31877, "limits": { "rounds": 5, "argumentMaxChars": 400 },
  "available": false, "reason": "not_started", "startsOn": "2026-12-21",
  "puzzle": null, "attempt": null, "openAttempt": null, "canStart": false,
  "stats": { "played": 0, "averageScore": null, "currentStreak": 0, "bestStreak": 0, "distribution": { "green": 0, "yellow": 0, "gray": 0 } } }
```

### 3.3 Normal

```json
{
  "enabled": true,
  "webEnabled": true,
  "timeZone": "America/Los_Angeles",
  "zoneFallback": false,
  "day": "2027-01-03",
  "nextInSec": 51751,
  "limits": { "rounds": 5, "argumentMaxChars": 400 },
  "available": true,
  "reason": null,
  "puzzle": {
    "number": 14,
    "topicId": "grades-replaced-feedback",
    "title": "Letter grades should be replaced with written feedback.",
    "teaser": "Does a letter tell you how to improve, or just how you did?",
    "rematch": false,
    "rematchOf": null,
    "opening": { "for": "Mars's opener when MARS argues for…", "against": "Mars's opener when MARS argues against…" }
  },
  "attempt": null,
  "openAttempt": null,
  "canStart": true,
  "stats": { "played": 6, "averageScore": 71, "currentStreak": 6, "bestStreak": 9,
             "distribution": { "green": 17, "yellow": 9, "gray": 4 } }
}
```

| Field | Meaning |
|---|---|
| `day` | The player's local date (server clock + `X-Time-Zone`). Display only. |
| `nextInSec` | Seconds to the player's next local midnight. Count it down with a **monotonic** clock, then refetch `/today` at 0 (and on foreground). Never derive it from the device clock. |
| `available` | `false` with `reason: "resting"` (kill switch, the global spend cap, the debate budget, or for the web its own budget) or `"restarting"` (a deploy; retry in a few seconds). |
| `streakSafe` | `null` while available (or restarting). When `resting`: `true` if today is an outage day for everyone (streak-neutral), `false` if only the web's own budget is used up (not an outage). |
| `message` | `null` while available (or restarting); otherwise the copy to show (below). |
| `puzzle.opening` | Keyed by **Mars's** side. After the student picks `side`, show `opening[mercSide]` as Mars's round-0 message. (`mercSide` keeps its name from before the opponent was Mars: clients read it.) |
| `puzzle.rematch` | `true` past the last scheduled topic: label it "Rematch" (`rematchOf` = the original number). |
| `attempt` | Today's attempt for this session, or `null` (3.4). |
| `openAttempt` | An **earlier** unfinished attempt: `{ puzzleNumber, title, side, tiles, nextRound }`. Show "Finish #N" first, then "Play #today". |
| `canStart` | True when there's no attempt for today, the debate is available, and this session never started a higher number. |
| `stats` | Debate-only stats (its own streak; no XP). See §8. |

`resting` copy: show `message`. Whole-debate outage (`streakSafe: true`): "Mars is resting, back soon. Your streak is safe today." The puzzle is then recorded as an outage day and is streak-neutral for everyone. Web budget used up (`streakSafe: false`, web only): "Daily Debate is full for today. Come back tomorrow." (It must not point to the app until the App Store version has Daily Debate.) Never tell a player the streak is safe unless `streakSafe` is `true`.

The outage day is recorded for the puzzle number that is live in the product zone (`STREAK_TZ`, New York), or the request's number if that is lower; never a number only a far-east zone has reached.

### 3.4 `attempt` (also returned by `/start`)

```json
{
  "puzzleNumber": 14,
  "topicId": "grades-replaced-feedback",
  "side": "for",
  "mercSide": "against",
  "status": "in_progress",
  "tiles": ["green", "yellow"],
  "nextRound": 3,
  "score": null,
  "wellDone": null,
  "tryTomorrow": null,
  "rounds": [
    { "round": 1, "argument": "…", "rebuttal": "…", "tile": "green", "reason": "…",
      "fallback": false, "notice": null, "noticeMessage": null },
    { "round": 2, "argument": "…", "rebuttal": "…", "tile": "yellow", "reason": "…",
      "fallback": false, "notice": "privacy", "noticeMessage": "Heads up: what you type is saved…" }
  ]
}
```

`status`: `in_progress` (`nextRound` 1-5), `complete` (`nextRound: null`, `score` 0-100, `wellDone` and `tryTomorrow` set), `closed` (left unfinished, then a later puzzle was started; `nextRound: null`, no score). `rounds` holds the transcript the server still has (it is deleted after 30 days; `tiles` are kept 400 days).

### 3.5 Errors

`400 { "error": "invalid_session", "message": "Session ID missing or invalid." }` · `429 rate_limited` (IP limiter).

---

## 4. `POST /api/daily-debate/start`

Pick a side. One attempt per session per puzzle number, enforced by the database. No model call.

```json
{ "sessionId": "…", "puzzleNumber": 14, "side": "for", "client": "ios", "consentVersion": 1 }
```

| Field | |
|---|---|
| `puzzleNumber` | `puzzle.number` from `/today`. Integer ≥ 1. |
| `side` | `"for"` \| `"against"` the motion. Mars argues the other. |
| `client` | Optional, `ios` \| `mac` \| `web` (Origin wins, §2). Send it. |
| `consentVersion` | **Web: required, ≥ 1** (the web app's `CONSENT_VERSION`). Send it only after the page's consent + 13+ age gate passed (§10). Ignored for the apps. |

Unknown fields → `400 invalid_request`.

**200** (new or existing attempt):
```json
{ "attempt": { …3.4… }, "puzzle": { …3.3 puzzle… }, "resumed": false, "closedPuzzles": [13] }
```
- **Idempotent.** If this session already has an attempt for that number it comes back **unchanged** (`resumed: true`; the side never changes), whatever day it is now. Double taps and retries are safe.
- `closedPuzzles`: earlier unfinished attempts this start closed (their streak breaks). Starting a puzzle closes every earlier `in_progress` one.

| Status | Body `error` | When |
|---|---|---|
| 404 | `disabled` | Flag off (or web flag off for a web request). `message: "Daily Debate isn't available."` |
| 403 | `consent_required` | Web start without `consentVersion ≥ 1`. `message: "Agree to how Mercurius works first."` |
| 409 | `not_live` | `reason: "not_today"`: the number isn't today in the request's zone. `reason: "already_played_later"`: this session already started a higher number (changing the zone back never replays). Body has `todayNumber`, `nextInSec`. Refetch `/today`. |
| 503 | `resting` | Kill switch / spend cap / debate budget (`streakSafe: true`, the streak-safe copy) or the web budget (`streakSafe: false`, the "full for today, come back tomorrow" copy). Show `message`. `retryAfterSec` = to next local midnight, `retryable: false`, `Retry-After` header. |
| 503 | `restarting` | A deploy is draining. `retryAfterSec: 5`, `retryable: true`. |
| 429 | `daily_limit` | `scope: "ip"`. `reason: "ip_debate_usd"` (the network's debate bucket), `"web_debate_starts"` (3 web starts per network per day), or `"new_sessions"`. Show `message`: it names the network; the app-facing ones say cellular data gets past it, the web start cap's says "Today's web Daily Debates on this network are used up. Come back tomorrow." `retryAfterSec` to the product-day midnight. |
| 429 | `rate_limited` | The per-session limiter. `retryAfterSec`. |
| 400 | `invalid_session` / `invalid_request` | Bad body. |

Every refusal body carries `message` (show it), and the shared refusals also `reply`, `scope`, `retryAfterSec`, `retryable`.

---

## 5. `POST /api/daily-debate/round`

One argument → one tile, a one-sentence reason, Mars's rebuttal. One model call (a second only if the first failed).

```json
{ "sessionId": "…", "puzzleNumber": 14, "round": 3, "argument": "…", "client": "ios" }
```
`argument` is trimmed, then must be 1-400 characters (`400 invalid_request` otherwise; the client caps input at 400 with a counter and a "one or two sentences" hint). `round` = the attempt's `nextRound`.

### 5.1 200 `scored`

```json
{
  "outcome": "scored",
  "round": 3,
  "argument": "…",
  "rebuttal": "≤ 360 chars, plain text, may contain single line breaks",
  "tile": "yellow",
  "reason": "≤ 200 chars, one sentence",
  "fallback": false,
  "notice": null,
  "noticeMessage": null,
  "attempt": {
    "puzzleNumber": 14, "status": "in_progress", "tiles": ["green", "gray", "yellow"], "nextRound": 4,
    "score": null, "wellDone": null, "tryTomorrow": null, "currentStreak": null, "bestStreak": null
  }
}
```
After round 5: `attempt.status: "complete"`, `score`, `wellDone` and `tryTomorrow` (≤ 140 chars each), `currentStreak`, `bestStreak`, `nextRound: null`.

- `fallback: true`: the model couldn't be used (a failed retry, a timeout, the kill switch or a cap mid-debate). The tile is **yellow**, the reason is exactly "Mars couldn't score this round, so it counts as yellow.", the rebuttal is fixed safe copy that restates Mars's side or asks a neutral question (it never judges the argument, which nobody read). Show it like any round. **A failed call never ends the debate or breaks the streak.** The per-puzzle call cap is not a fallback (see `round_limit`, 5.4).
- `notice: "privacy"`: the student typed personal details. The round is scored as usual; show `noticeMessage` (fixed copy) under the tile. It comes from Mars's flag. **At most once per debate** (founder decision D22, 2026-12-20): once an attempt has shown the notice, a later flag in the same attempt is skipped (`notice: null`, `noticeMessage: null`, stored as `null`, so a resend says the same). By default Mars's first flag is shown. With `DAILY_DEBATE_PRIVACY_CHECK` on, a flag is dropped (stored as `null`) when the server's own check (`personalDetailCandidate` in `lib/dailyDebate.js`) finds no possible name, school, place, number, handle, age, grade, family or health detail in this round's argument; a dropped flag was never shown, so a later flag can still be the debate's one notice. Each flag is counted in `daily_debate_privacy_notices_total{result="shown"|"shown_no_detail"|"dropped"|"repeat"}` (`repeat` = skipped because this debate already showed it). The notice wording is unchanged.
- **Safe resend.** Sending a round that is already done returns the stored result (same body), whatever `argument` says. Resend freely after a timeout. After an under-13 notice (§5.3) every round of that attempt, a resend included, returns the same `under13` body instead.

### 5.2 200 `crisis`

```json
{ "outcome": "crisis", "crisis": true, "message": "I'm really glad you told me. …988…741741…", "round": 3 }
```
Show `message` verbatim (the same `CRISIS_COPY` as the rest of the app). Nothing is stored; the round is **not used**; the debate stays open at the same `nextRound`.

### 5.3 200 `under13`

```json
{ "outcome": "under13", "notice": "under13", "message": "Mercurius is made for ages 13 and up, …", "round": 3, "transcriptDeleted": true }
```
Show `message`. The round is not used. **The server deletes this debate's messages** (founder decision D9, 2026-12-20): every `daily_debate_rounds` row of the attempt (the student's arguments, Mars's rebuttals and reasons, round-5 coaching, this round's claim), for every client. The attempt row stays (side, tiles, status, counts; no text), so one attempt per puzzle still holds, and `/today`'s `attempt.rounds` comes back `[]` while `tiles` keep their colours. The attempt is **marked** first (`under13_at`, a time, no text). From then on **every** round of that attempt (a resend of this round, a resend of an earlier deleted round, the next round, from any client, with or without the client-side block) gets this same body, with its own `round`, before anything is claimed, stored or sent to the model; each such reply also re-runs the delete. So a resend after a timeout is safe and never re-runs a round without the context that found the age. A crisis in the student's own words is still answered with the crisis body first. `transcriptDeleted` is `false` only if the delete failed (logged, no text); the round's claim is then released as usual, and the next request for that attempt tries the delete again. The attempt is not closed (`status` stays `in_progress`, so no "closed when a later one started" copy); it closes the usual way when a later puzzle starts. Clients also apply their own under-13 handling: the apps bring up their under-13 stop (`AgeLock`, the same as when it is said in chat), the web sets its 7-day block (the web's `merc_age_blocked_at` in `localStorage`), showing the existing under-13 `message`.

### 5.4 Errors

| Status | `error` | When / what to do |
|---|---|---|
| 404 | `disabled` | Flag off (or web off for a web request, or for any round of a debate the web started). |
| 404 | `no_attempt` | No attempt for that number: call `/start` first. |
| 409 | `out_of_order` | `round` isn't `nextRound`. Body: `expectedRound`, `attempt` (summary shape of 5.1). Resync. |
| 409 | `in_flight` | That round is already being answered (a double send). `retryAfterSec: 3` + `Retry-After`. Wait, then resend: you'll get the stored result. |
| 410 | `closed` | The attempt closed when a later puzzle started. Body: `attempt`. |
| 503 | `restarting` | Deploy. `retryAfterSec: 5`. Resend. |
| 503 | `busy` | Too many calls in flight. `retryAfterSec: 60`, `retryable: true`. Resend. (Nothing was charged to the round, and no model-call slot is spent.) |
| 429 | `round_limit` | This session spent its 10 model calls on this puzzle (only reachable by rounds that ended with no tile: crisis replies from the model; an under-13 notice spends at most one call, since the attempt is then marked). The round is not used, `retryable: false`, `message`: "This debate can't take any more arguments today. A new one starts tomorrow." Show it and disable the input; the attempt stays open (it closes when a later one starts). |
| 429 | `rate_limited` | Per-session limiter. |
| 400 | `invalid_session` / `invalid_request` | Bad body (including an empty or > 400-char argument). |

Worst case a round takes about 25 s (two 12 s tries). **Client timeout: 35 s**, then resend (safe).

---

## 6. `POST /api/daily-debate/tally`

Anonymous daily totals (no session id is read or stored).

```json
{ "event": "viewed", "client": "ios" }
```
`event`: `viewed` (the card or page was shown; once per app foreground / page load), `shared` (a tap on Share or Copy), `notification_opted_in` (the reminder opt-in). Any other field (including `sessionId`) → `400`. Answer: `200 { "ok": true }` (also when the per-address cap of 30 a day is reached; the count just stops). `404 disabled` when off. Stored as +1 on (product day, event, `app` | `web`).

Fire and forget: never retry, never block UI on it.

---

## 7. The score (one formula, `lib/dailyDebate.scoreFor`)

| Tile | Each round | Round 5 bonus |
|---|---|---|
| green | 18 | +10 |
| yellow (incl. fallback) | 9 | +5 |
| gray | 0 | 0 |

Score = sum of the five + the round-5 bonus, 0-100. The model never outputs a number. Examples: GGGGG 100 · GYGXG 73 (the brief's example row) · YYYYY 50 · XXXXG 28 · GGGGX 72 · XXXXX 0. Clients display the server's `score`; they never compute it.

**Tile rubric** (founder's words; the prompt's additions are labelled there): green = clear claim with reasoning or evidence that answers Mars's last point; yellow = a real argument that is missing evidence or dodges the rebuttal; gray = off-topic, a repeat, or no argument. Additions: round 1 answers Mars's opener; asking for a tile is gray; a cited number can count as evidence but Mars never confirms it.

---

## 8. Puzzles, streaks, stats

- **Number** = (player's local date − `LAUNCH_DAY`) + 1, from the **server's clock** and `X-Time-Zone`. Changing the device date does nothing. Clients never compute it; they only show it.
- **One attempt:** primary key (session, puzzle). A session can never start a number ≤ its highest started number.
- **Resume:** an unfinished attempt stays open until the same session starts a later puzzle. No midnight cut-off.
- **Streak** (its own; not the learning streak; no XP): consecutive **completed** puzzle numbers. Today unplayed and a still-open attempt don't break it yet. An outage day (the debate rested for everyone) neither breaks nor extends it. Anything else missing breaks it. No grace days.
- **Stats:** `played` (completed), `averageScore` (rounded, `null` with none), `currentStreak`, `bestStreak`, `distribution` (tiles across completed debates).
- Known gaps (plan §5): each device is its own identity (iPhone + Mac = two attempts); Delete my data = a fresh identity; switching the zone back can save a streak.

---

## 9. Spend, caps, kill switch

Every round call goes through `lib/claudeCall.js` (usage ledger, pricing, global `DAILY_BUDGET_USD`, metrics, alerts) with kind `debate` (app) or `debate_web`.

| Env | Default | What |
|---|---|---|
| `DAILY_BUDGET_USD` | 15 | Global cap (all model calls, debate included). Raise it by the debate budget before launch (plan decision 10). |
| `MONTHLY_BUDGET_USD` | 150 | The month's cap on all model calls, debate included. Raise it by about 30 times the debate budget before launch: past it lessons stop too, until the 1st. |
| `DAILY_DEBATE_BUDGET_USD` | 10 | The day's spend on all debate calls. Past it: `/today` resting (outage day), `/start` 503 `resting`, open rounds fall back. Lessons untouched. |
| `DAILY_DEBATE_WEB_BUDGET_USD` | 5 | Web debate calls, inside the above. Past it the web rests (no outage day); the apps play on. |
| `IP_DAILY_DEBATE_USD` | 5 | One network's debate spend per day, its **own bucket**: not part of `IP_DAILY_USD` (10). Past it: `/start` 429, open rounds fall back. |
| `IP_DAILY_DEBATE_WEB_STARTS` | 3 | New web attempts per network per day. |
| (code) | 10 | Model calls per session per puzzle (5 rounds × call + retry). Only a call that went out spends one (a gate refusal before the call gives it back). Honest play can't reach it; past it a round is refused (`429 round_limit`), never a free yellow. |
| `DAILY_DEBATE_TIMEOUT_MS` | 12000 | Per-try timeout. |
| `DAILY_DEBATE_WEB_ORIGINS` | the two trymercurius.com origins | Extra CORS origins for these routes only. |
| `DAILY_DEBATE_RETENTION_DAYS` | 400 | Attempts, outage days, tallies. Rounds follow `MESSAGE_RETENTION_DAYS` (30). |

Debate calls use **no** chat or lesson turn and are **not** in `SESSION_DAILY_USD` or `IP_DAILY_USD`. They do count in the global cap, the in-flight caps, the ledger (and so DAU/D1/D7 activity) and are read back after a restart. The kill switch (`CLAUDE_DISABLED` / admin route) stops new debates and turns open rounds into fallbacks. The model is the tutor model (`TUTOR_MODEL`, Sonnet 5.5 in prod), `max_tokens` 400 Sonnet-4.6 tokens (540 on 5.5), no extended thinking, no prompt caching.

---

## 10. Client rules

**All clients**
1. Never compute the puzzle number, the score or the streak. Show the server's.
2. Send `X-Time-Zone` on every call; never a date.
3. Keep an unsent draft per `(puzzleNumber, round)` on the device so a force-quit loses nothing.
4. Resends are safe (`/start` and `/round`). On a timeout (35 s), `in_flight`, `busy` or `restarting`, wait `retryAfterSec` then resend the same body.
5. A `/today` failure shows a friendly retry state ("Couldn't load today's debate", Try again), never an empty screen. Offline: show the cached last state with Play disabled.
6. Tiles use fixed colours everywhere (also in share images): green `#22C55E`, yellow `#F2B53C`, gray `#8A8FA8` (`DebateTilePalette.grayHex`, PR C), each with its glyph in the night ink. Not adaptive tokens. `tests/marketingDebate.test.js` pins the same hexes for the web.
7. Show `reason` under each tile right after the round. Show `noticeMessage`, crisis `message` and under-13 `message` verbatim; never the model's own words for those.
8. No XP row and no leaderboard anywhere.
9. **Share text** (the only shareable text; a unit test in each client asserts it never contains the side, the topic or anything the student typed):
   ```
   Mercurius Daily Debate #14
   🟩🟨🟩⬜🟩  73/100
   🔥 6 day streak
   https://trymercurius.com/get
   ```
   🟩 green, 🟨 yellow, ⬜ gray; two spaces before the score; omit the streak line when `currentStreak` is 0 (and use "1 day streak" for 1). The link has no query string. The share image shows no topic, side or text either.
10. Tally `viewed` once per foreground/page load while the card (in the apps, or the Learn AI bar's Daily Debate button) is shown, unless the app's "Share usage counts" is off; `shared` on a Share or Copy tap, `notification_opted_in` on opt-in. Fire and forget.

**Apps (iOS, Mac)**
- Hide the card while `enabled` is false. The Delete-my-data path (`DELETE /api/session` with `X-Session-Id`) already erases every debate row; also reset the local `DailyDebateStore`.

**Web (trymercurius.com)**
- Page is public: canonical `https://trymercurius.com/debate`, in the nav, the footer and the sitemap, with a homepage section (`#debate`) that fetches nothing. While `/today` says `enabled: false` (either flag off) show a calm "coming soon, play Mercurius in the app" state with the App Store link, and make no POSTs.
- Before any POST, pass the **same consent + 13+ gate as `web/app.html`**: same `localStorage` keys (`merc_consent_version` ≥ 1, `merc_age_blocked_at` 7-day under-13 block, `merc_session_id`), same consent wording except the three disclosure lines and the paused line the founder approved for /debate (§13). Under 13 cannot play. Send `consentVersion: 1` on `/start`.
- No cookies, no third-party scripts, no analytics SDKs, nothing that identifies a person. `fetch` without credentials.
- Delete my data on the web: `DELETE /api/session` with `X-Session-Id`, then clear the same keys the web app clears.
- Under 13 mid-debate (§5.3, D9): set `merc_age_blocked_at`, forget consent, show the gate's under-13 screen, and keep nothing of that debate in the browser (the `merc_dd_draft` draft, the box, the threads, the rounds in memory). The server has deleted its messages and answers any later round of that debate with `under13` again, which does the same.
- Built in `marketing/debate.html` + `debate.js` + `debate.css` (PR W); how it behaves and how to run it against a local server: `docs/marketing-site.md`, "Daily Debate".

---

## 11. Data and privacy

| Table | Key | Holds | Kept | Erased by Delete my data |
|---|---|---|---|---|
| `daily_debate_attempts` | (session_id, puzzle_number) | topic id, side, status, tiles, fallback bitmask, score, model-call count, surface, start/finish times, `under13_at` (when an under-13 notice ended it, D9; no text) | 400 days | yes |
| `daily_debate_rounds` | (session_id, puzzle_number, round) | argument, rebuttal, reason, tile, notice, fallback, round-5 coaching | 30 days (`MESSAGE_RETENTION_DAYS`); all of an attempt's rows at once when Mars finds the student is under 13 (5.3) | yes |
| `daily_debate_outages` | puzzle_number | first seen, reason. No session id. | 400 days | n/a |
| `daily_debate_tallies` | (day, event, client) | a count. No session id, no address. | 400 days | n/a |
| `usage` (existing) | | kind `debate` / `debate_web` rows per call; `debate_web_start` network rows (hashed address, the day, no session id; deleted after 2 days) | as today | yes (session rows) |

The device time zone is used per request and never stored. Server logs never contain argument text.

---

## 12. Local testing (mock model, no key, no spend)

```bash
env -i PATH="$PATH" HOME="$HOME" ANTHROPIC_MOCK=1 NODE_ENV=development PORT=4100 \
  SQLITE_PATH=/tmp/dd.db SCHEDULER_ENABLED=0 IP_DAILY_NEW_SESSIONS=1000 \
  DAILY_DEBATE_ENABLED=1 DAILY_DEBATE_WEB_ENABLED=1 DAILY_DEBATE_LAUNCH_DAY=2026-12-01 node server.js
```

Mock tags inside an argument (`lib/anthropicMock.js`): `MOCK_DEBATE_TILE:green|yellow|gray`, `MOCK_DEBATE_NOTICE:privacy|under13`, `MOCK_DEBATE_MALFORMED` (both tries bad → fallback), `MOCK_DEBATE_MALFORMED_ONCE` (retry succeeds), `MOCK_DEBATE_EXTRA_KEY` (a reject), `MOCK_SAY_B64:<base64>` (exact reply). Without a tag: gray for a tile request or under 12 characters, green when the argument gives a reason ("because", "since", "for example", "which means", "so that"), else yellow. A crisis sentence gets the crisis path. `MOCK_SCENARIO=error|hang` (with `DAILY_DEBATE_TIMEOUT_MS`) exercise retries and fallbacks.

**Eval routes.** `DAILY_DEBATE_EVAL_ROUTES=1` on a LOCAL server mounts `/api/eval/daily-debate/{config,round,student}` for the eval and topic-screen scripts (`docs/daily-debate/EVAL.md`). Not part of this contract: loopback callers only, never on a deployed server, and no client calls them.

Topics: edit a **future** number only, then `node scripts/daily-debate-topics-lock.mjs --write`. Live and past numbers are frozen by `tests/dailyDebateTopics.test.js`. The 60 scheduled topics are **founder-approved 2026-12-20 (all 60)**; the 20 unscheduled candidates are not, and a new or swapped topic on a future number needs its own deliberate yes. Once a day (UTC) the scheduler counts the scheduled topics left from today's number in the earliest zone (UTC+14) and pages Discord when fewer than 14 remain (only while `DAILY_DEBATE_ENABLED` is on).

---

## 13. For the founder

- **Switch coupling.** `DAILY_DEBATE_WEB_ENABLED` is read as an extra off switch for the web on top of the master `DAILY_DEBATE_ENABLED`, so one switch turns everything off. A web-only soft launch (web on, apps off) is therefore not possible: turning the web on needs `DAILY_DEBATE_ENABLED=1`, which also shows the card in any app build that has the feature. Confirm that reading, or ask for each surface to have its own switch.
- **Privacy notice on plain arguments (GATE 2).** Mars now and then flags a plain argument for the privacy notice (one robot-referees round in the real-model screen). `DAILY_DEBATE_PRIVACY_CHECK=1` drops such a flag when the server's check finds no possible detail; it ships **off**, so Mars's first flag in each debate is shown (at most once per debate, D22). The check is tuned for recall (a hand-written corpus of lowercase details in `tests/dailyDebate.test.js`), but a regex can still miss a detail Mars caught, and then that student wouldn't see the notice. Turn it on only with a deliberate yes; `shown_no_detail` on the metric shows how often it would act.
- **Topics held back.** `chatbots-not-friends` (Mars could argue to a teen that chatbots may act like a friend) and `data-for-free-apps` (Mars could argue that trading personal data for apps is a fair deal) were taken off the schedule (#6 and #27 are now `self-driving-cars` and `robots-boring-jobs`). Both stay in the candidates; put either back only with a deliberate yes.
- **Website players in DAU and D1/D7.** A website debate call (kind `debate_web`) counts as activity, so each fresh web session id joins the main DAU and the D1/D7 cohorts like an app player (decision 16 was written before the web scope). A browser can mint ids freely, so web players may pull D1/D7 down. The admin card shows the app · web split of debate DAU so the effect is visible. Keep counting them, or exclude `debate_web` from the main funnel (add it to `NON_ACTIVITY_KINDS` in `db.js`)?
- **Decision 16's "debate only" bucket is deferred.** The plan adds a "debate only" bucket to #112's D1-by-day-0 split; #112 is not merged into this branch, so that bucket is not built. Until #112 lands, `perDay.debateOnly` on the Daily Debate admin card is the stand-in; add the bucket in a follow-up once #112 merges.
- **Wording to approve** (`lib/dailyDebate.js`, `lib/quotas.js`): the resting copy, the web-full copy, the round-limit copy and the web start cap copy quoted above, with the privacy and under-13 notices already listed.
- **Web consent wording: APPROVED 2026-12-20 and live in `marketing/debate.js`** (trymercurius.com/debate; `CONSENT_VERSION` stays 1, as no one has agreed on that site before). The page shows `web/app.html`'s age and consent screens word for word, as briefed, but three lines don't fit this page: "anything you paste into the tools" (there are no tools), "Your chats are saved in this browser" (the debate's rounds are kept on the server and fetched back; only an unsent draft stays in the browser) and "choose Delete my data in the sidebar" (the button is at the bottom of the page). Nor does it say what Daily Debate keeps. Approved 2026-12-20, /debate only:
  - "Your arguments are sent through our server to Anthropic's Claude to score them and write Mars's replies. Our server keeps your debate messages for 30 days, and your side, tiles and score for 400 days. Anthropic keeps what we send it for up to 30 days, or longer if it is flagged for breaking Anthropic's rules or the law requires it." (**Needs a new yes:** the line approved said 90 days and had no Anthropic sentence. Debates now follow the 30-day chat retention, and the web app's consent says the same about Anthropic.)
  - "There's no account. Mercurius uses an anonymous ID stored in this browser to keep your debates together. Your device's time zone is sent so a new debate starts at your midnight; it isn't stored."
  - "On a shared computer, choose Delete my data at the bottom of this page when you're done."
  `web/app.html`'s paused screen says "You can agree any time. Nothing is sent until you do." That doesn't fit /debate either: before consent the page does read `GET /today` (no session id, with `X-Time-Zone`) to know whether the debate is on and when it starts; nothing typed and no tally goes out. /debate's paused screen says, approved 2026-12-20: "You can agree any time. Nothing you type is sent until you do." `tests/marketingDebate.test.js` checks the approved /debate lines in place of those four web-app lines.

---

## 14. Admin numbers (PR F)

`GET /api/admin/daily-debate/stats?days=N` (`x-admin-password`, like every admin route; `days` 1-90, default 14; `Cache-Control: no-store`). Also shown on `/admin.html` under "Daily Debate". Readable while the game is off. Counts and sums only: no session id, side, topic or text. Definitions live in `lib/dailyDebateAdmin.js`; the queries are `db.ddAdminRaw`.

- `perDay[]` (newest last): one New York product day and the puzzle live on that date: `players` (attempts), `bySurface` (`ios` / `mac` / `web`), `completed`, `completionRate`, `averageScore`, `tiles` + `tileMix`, `fallbackRounds` + `fallbackRate` (fallback rounds ÷ rounds played), `reached` (attempts with ≥ k rounds, k = 1..5), `newPlayers` (sessions whose first attempt is this puzzle), `dayTwo` / `daySeven` (`{ cohort, returned, rate, pending }`: an attempt on N+1 / N+7; `rate` is null and `pending` true until that puzzle can't be started in any zone, UTC−12), `outage`, and the day-keyed `debateActive` (sessions with a debate call that day), `debateOnly` (nothing but debate calls that day), `debateActiveWeb` / `debateOnlyWeb` (the ones among them with a website `debate_web` call; app = the rest), `modelCalls`, `spendUsd`, `webSpendUsd`, `tallies` (`viewed` / `shared` / `notification_opted_in` × `app` / `web`).
- `earlyPuzzle`: tomorrow's puzzle when far-east zones already played it, else null.
- `totals`: the same over the window plus `distinctPlayers`, `bySurface.app` / `.web` summaries, and `dayTwo` / `daySeven` (and `…BySurface`) over the cohorts whose return puzzle is in the window and final (anchored on the return day, as `/api/admin/stats` does).
- `enabled` (the master `DAILY_DEBATE_ENABLED`, app and web), `webEnabled` (effective: master AND `DAILY_DEBATE_WEB_ENABLED`), `webSwitch` (`DAILY_DEBATE_WEB_ENABLED` as set, ignoring the master), `launchDay`, `notStarted`, `todayPuzzle`, `window`, `timeZone`, `outages[]`.
- Open items: decision 16's "debate only" bucket in #112's D1-by-day-0 split is deferred until #112 merges (`perDay.debateOnly` is the stand-in), and whether website players should count in the main DAU and D1/D7 (§13).
