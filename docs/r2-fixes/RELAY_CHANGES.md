# Relay changes (R2 fixes)

What changed on the server that whoever runs it needs to know. The wire is in `docs/spec-r2/API.md`,
every variable in `docs/DEPLOY.md`.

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
