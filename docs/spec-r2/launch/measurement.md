# Measurement for the founder: latency, request counts, server aggregates

Spec §9 ("measure time to first visible answer and time to card readiness separately under
equivalent conditions"; "estimate of model requests per … case") and §10 (approved analytics only).
None of the real-model steps below has been run on this branch; only the mock was used to check that
the tools work.

## 1. Time to first answer vs time to card (local server, real key)

Run on your Mac, never against production (it would spend the shared budget and write usage rows
under fresh sessions). Your key stays in your own shell; do not paste it into a file or a shared
command.

```bash
# terminal 1 — repo root, the spec-r2 branch (or main after merge)
# the key comes from your own .env (server.js loads it) or your shell; never echo it or paste it here
DATABASE_URL= DISCORD_WEBHOOK_URL= COACH_ENABLED=1 NODE_ENV=development PORT=4250 \
SQLITE_PATH=/tmp/merc-latency.db SCHEDULER_ENABLED=0 \
IP_DAILY_NEW_SESSIONS=1000 SESSION_PER_MIN=60 DAILY_BUDGET_USD=3 \
USE_UNIFIED_PROMPT=1 node server.js

# terminal 2 — prints the plan and sends nothing:
node scripts/measure-coach-latency.mjs --base http://localhost:4250 --runs 5
# then for real (40 model calls; add --photo for 50):
node scripts/measure-coach-latency.mjs --base http://localhost:4250 --runs 5 --photo --yes --out /tmp/merc-latency.json
```

`DATABASE_URL=` and `DISCORD_WEBHOOK_URL=` (empty) keep a production value in your `.env` from
being used: the run writes only to the local SQLite file and sends no alerts. Then stop the server (Ctrl-C) and delete `/tmp/merc-latency.db*` and `/tmp/merc-latency.json` when
you are done. Add `TUTOR_MODEL=<the value production uses>` (Railway variables) to the server command: unset means
the code default, which is not the production model, so the numbers would not describe production.
Optional second pass with `USE_UNIFIED_PROMPT=0` (production runs `1`), and with
`HOMEWORK_THINKING=0` if the first answer is too slow (DESIGN decision 7: thinking stays on for
answer-first problem turns).

What it reports per policy (p50 / p90, ms from sending the request, client side):

| Column | Answer first | Guide me first |
|---|---|---|
| first answer | first `delta` with text | first `delta` (a held-back homework reply shows nothing until it is checked) |
| answer_done | the composer is usable again | – |
| card ready | the `coach` frame (open / none) | – |
| card after answer | card ready − answer_done | – |
| complete | the turn is over | the turn is over |

"Equivalent conditions": same server, model, prompt state and questions; fresh session and no history
per request; the two policies interleaved in every run with the order alternating; requests one at a
time. Report the numbers as that run's measurement on that day, with n.

## 2. Model requests per case

The table is in `docs/spec-r2/API.md` → "Request estimate", pinned on the mock server by
`tests/specR2RequestCount.test.js` (model calls and counted turns per case: ordinary question, ignored
card, a second question while a card is open, a two-reply exchange, "Show steps", "Retry question",
"Practice this", grading, a practice miss's question and reply, the worked explanation, a five-question
review). Summary: an ordinary question is 1 call plus 1 for its card (2 when the first card is rejected); an ignored card is 0 more; a two-reply
exchange is +2; a five-question review is 1 (+ ≤ 1 repair); grading is 0. No dollar figure is claimed.

## 3. Server aggregates (all users; admin only; no text, no ids)

```bash
read -rs ADMIN_PASSWORD && export ADMIN_PASSWORD   # typed, not echoed
curl -s -H "x-admin-password: $ADMIN_PASSWORD" https://<server>/metrics | grep -E '^(coach_|practice_total)'
curl -s -H "x-admin-password: $ADMIN_PASSWORD" "https://<server>/api/admin/stats?days=7"
unset ADMIN_PASSWORD
```

- **Card coverage** (spec §10 "Coverage", automatic version):
  `coach_card_total{status="open"} / (open + none{reason="dropped"|"model"|"cut_off"})`.
  `none{reason="not_asked"}` = turns that wanted no card (direct requests, greetings, app questions,
  safety); `none{reason="safety"}` = refusals and crisis hand-offs. Before Pass 4, follow-up and retry
  frames were mixed into this counter; read only data from a server running this code.
- **Replies**: `coach_reply_total{status}` (every reply, not first replies; open = a smaller question
  followed, finished/explained = closed, invalidated = Merc was wrong). Server-side there is no
  per-answer "first reply" count; use the device recorder for participation.
- **Retry question**: `coach_retry_total{status}`.
- **Card readiness on the server**: `coach_card_ready_seconds` histogram by status (from receiving the
  turn to sending the `coach` frame).
- **Time to first token**: admin stats `ttft` (usage `first_token_ms`; `streamed` = not held back,
  which includes answer-first turns and lessons together).
- **Practice volume**: admin stats `topRoutesByCost` (calls on `/api/practice/jobs`,
  `/api/practice/items` from older apps, `/api/practice/feedback`, `/api/coach/retry`) and `practice_total{route,status}` (grades are
  counted as `graded`, never right or wrong: spec §10 keeps grades out of analytics).
- **Retention**: admin stats D1 / D7 / D30 (all users, by product day; true day-N, not "within a
  week").

The counters reset on every deploy (one replica): compare rates over the same window, not totals
across deploys. None of these can be split to pilot participants (no cohort marker is added).
