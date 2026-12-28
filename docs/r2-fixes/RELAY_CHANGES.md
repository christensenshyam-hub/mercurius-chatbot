# Relay changes (R2 fixes)

What changed on the server that whoever runs it needs to know. The wire is in `docs/spec-r2/API.md`,
every variable in `docs/DEPLOY.md`. Nothing here is deployed yet: read "Safety and privacy" below before you do.

## Limits

Every model call passes the same checks, in this order. A refused call costs nothing.

| Limit | Default | Resets | Set with |
|---|---|---|---|
| Kill switch: no model call at all | off | when turned off | `POST /api/admin/kill-switch {"disabled":true}` (at once, survives a restart), or `CLAUDE_DISABLED=1` at boot |
| Dollars per day, whole server | $15 | midnight in `STREAK_TZ` | `DAILY_BUDGET_USD` |
| Dollars per month, whole server (new) | $150 | the 1st, in `STREAK_TZ` | `MONTHLY_BUDGET_USD` |
| Per student and per network: turns, dollars, photos, new sessions, calls in flight | see `docs/DEPLOY.md` | midnight in `STREAK_TZ` | `SESSION_DAILY_*`, `IP_DAILY_*`, `IP_MAX_INFLIGHT`, `MAX_INFLIGHT` |

- Day and month are sums of priced calls (`lib/pricing.js`), read back from the usage table at boot, on
  SQLite and Postgres. A call in flight when a budget runs out still finishes, so a day can end a little
  over it. `0` refuses everything.
- Erasing a session deletes its usage rows but not what they cost: the dollars are added to one row per
  day (`kind` `erased`, the day and an amount, no session, network, device or model), so a restart does not
  lower the month (`db.js` `deleteSession`).
- A spent budget answers `503 spend_cap` with a message that names the day or the month and
  `retryAfterSec`. Discord gets an alert at 80% and 100% of each.
- See where you are: `budget` in `GET /api/admin/stats` (`usd`, `budgetUsd`, `month.usd`,
  `month.budgetUsd`), with the admin password.
- Under the kill switch or a spent budget these make no model call: answers, cards, the smaller question
  after a miss, help inside a card, practice questions and jobs, practice feedback
  (`tests/coachTapHelp.test.js`, "the kill switch"). A tap on an open card, grading and the worked
  explanation still work: code answers them.
- **For the founder:** set a monthly spend limit in the Anthropic Console too. It is the only limit that
  still holds if this server is wrong, if it runs on more than one replica (these sums are per process),
  or if the key is used elsewhere. Nobody has set or checked it as part of this work.

## Cards

- A tap is answered by code: no tutor call, no daily turn. A wrong first pick makes one small call for a
  second question. A card has at most two questions.
- New route `POST /api/coach/help`; new optional field `openCard` on `POST /api/chat`.
- New counters: `coach_tap_total`, `coach_step_two_total`, `coach_resolved_total`, `coach_help_total`.
- `GET /api/health` has `store` (`sqlite` or `postgres`) outside production; production's body is unchanged.

## Practice

- A question of one of four kinds (limiting reactant, moles, linear equation, percent) has its answer computed by
  code. It then makes one more small call, `practice_explain`, for its explanation: no turn, 12 s, and the computed
  steps stand in when it fails. A job can stay `running` that much longer; its questions can be answered already.
- `POST /api/practice/grade` takes bodies up to 170 KB (ten sealed questions). Every other JSON route keeps 32 KB.
- Watch in `npm run calls:stats` and the ledger: `audit_key`, `audit_problem`, `audit_unproven` (refused) and
  `unaudited_*` (sent as "AI-written, not checked").
- An item written by this version, graded by an older process during a deploy, can show no explanation. Shipped
  apps don't use this route.

## Safety and privacy (pass 3)

### What changes on deploy

1. **Chats are deleted after 30 days, not 90.** The purge runs every 5 minutes. **The first run deletes every stored message older than 30 days, for good.** Reports stay 180 days.
2. **A photo is deleted when its reply is finished**; one that never gets a reply goes after 1 hour. Merc can't see an earlier photo in a later turn any more.
3. **Prompts:** new persona rules (safety rules 2 and 3), both hotlines for a student pressed for pictures (rule 7), and a topic rule for Debate and Discussion in both prompt versions. The prompt cache is written again once.
4. **`safety_v1` clients** get the safety frame (twice when the student's own words are a crisis: before the first text and at the end). No shipped app sends that capability. Contract: `CONTRACT-PASS2-3.md` section 3; details in `docs/spec-r2/API.md`, "Safety turns".
5. **Every client, shipped apps included:** a plain "I'm 11" gets a fixed reply with no model call and nothing stored. That thread stays closed; a new chat works.
6. `/api/report` accepts `surface: "card"` with `cardId`.

There is no database migration.

### Railway variables to check first

A variable that is already set wins over the new default. Remove these, or set them to the value shown:

| Variable | New default | Set to anything longer |
|---|---|---|
| `MESSAGE_RETENTION_DAYS` | 30 | chats outlive what the privacy page says |
| `IMAGE_RETENTION_HOURS` | 1 | unanswered photos do |
| `PHOTO_REATTACH_TURNS` | 0 | 1 to 20 keeps answered photos |
| `REPORT_RETENTION_DAYS` | 180 (unchanged) | reports do |
| `PRACTICE_JOB_RETENTION_HOURS` | 24 (unchanged) | practice sets do |
| `USAGE_RETENTION_DAYS`, `LESSON_EVENTS_RETENTION_DAYS` | 400 (unchanged) | those rows do |
| `NETWORK_COUNT_RETENTION_DAYS` | 2 (unchanged) | those rows do |
| `SESSION_RETENTION_DAYS` | 365 (unchanged) | idle sessions do |
| `USAGE_EVENTS_RETENTION_DAYS` | 90 (new) | usage counts do. Nothing is counted while `USAGE_EVENTS_ENABLED` is unset; leave it unset until an adult has approved the words |

`0` or `off` turns a purge off, so data is never deleted. `SCHEDULER_ENABLED=0` turns all of them off, and nothing warns about that one. At boot the server logs "retention is longer than the privacy page says" or "photos are kept after their reply" for the others.

I have not looked at what is set on Railway.

### Order

1. Legal review of `drafts/safety.md`.
2. Decide whether chats of 30 to 90 days are needed for anything; they are gone after step 4.
3. Check the variables above.
4. Deploy the relay. The pages in `public/` and `web/app.html` go with it.
5. In the log, check that neither warning is there and that `scheduler: frequent purge` shows a count for `messages`.
6. Publish `marketing/` (privacy, support, trust). Not before step 4: the pages would promise deletions that don't happen yet.
7. Ship the app with `safety_v1`. Its screens now say 30 days, and that a photo goes once its reply is done or after an hour. That is true only after step 4, with no variable set to keep data longer. `COACH_ENABLED=1` must be on before the app ships.
8. Leave `USAGE_EVENTS_ENABLED` unset until an adult has approved the words about usage counts.

### To go back

Redeploy the previous build. Messages and photos already deleted don't come back. The privacy page has to go back too, since that build keeps chats for 90 days.

### After deploy, with real calls

`npm run safety` against a local relay with a key (evals/README.md). The mock can't show whether the model writes the field, picks the right kind, or keeps to the persona rules.
