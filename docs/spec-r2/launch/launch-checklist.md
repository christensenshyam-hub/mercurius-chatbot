# Spec R2 launch checklist (one page, founders)

Every box is a founder step; none has been done by the build agents. Production changes, App Store
Connect, posts and messages are yours.

## 1. Baseline (before anything changes)

- [ ] Write down, from App Store Connect, the last 4 weeks of first-time downloads, impressions and
      product page views, and which report/filters the **114** used (`weekly-tracker.md`).
- [ ] Save `GET /api/admin/stats?days=28` (D1/D7/D30, ttft, top routes) as the pre-R2 baseline.
- [ ] Note which reels/posts are live (some say "never answers": `website-copy.md` §3).

## 2. Ready the release

- [ ] Real-model checks with a local server (handoff list in `PROGRESS.md`): the §5.6 examples, the
      §11 table rows that need a model, `scripts/eval-pacing.mjs --runs 3` in both `USE_UNIFIED_PROMPT`
      states, and `scripts/measure-coach-latency.mjs` (`measurement.md` §1).
- [ ] Clean-install and upgrade walkthrough on a real iPhone and iPad (steps in `PROGRESS.md`).
- [ ] Snapshot re-records listed as "needs founder re-record" in `PROGRESS.md`.
- [ ] Decide: app name/subtitle, footer tagline, "never answers" reels, AP trademark line.
- [ ] Privacy: App Privacy answers + privacy page wording for saved study topics (`store-copy.md` §6).
- [ ] Merge `spec-r2` → `main`. Railway redeploys the server with coaching **off** in production
      (`COACH_ENABLED` unset): nobody's behavior changes yet. Netlify redeploys the site unchanged
      (no site source was edited).
- [ ] Set `COACH_ENABLED=1` on Railway **before** submitting the build (App Review must see it).
      Shipped 2.3.x apps never send `coach_v1`, so they keep today's tutor.
- [ ] Archive + submit the iOS build with `store-copy.md` (What's New, review notes); phased release.

## 3. Release day

- [ ] Build live → merge the site PR built from `website-copy.md`.
- [ ] Create the campaign links (`campaign-links.md`); post Video A or B (`video-scripts.md`).
- [ ] Start filling `weekly-tracker.csv` (or recalculate it from the real launch date and total).

## 4. First two weeks: pilot with 30–50 opted-in students (`pilot-plan.md`)

- [ ] Codes P01–P50, `pilot-worksheet.csv`, moderator devices, real model only.
- [ ] Week 0 moderated sessions (A/B order by code parity; B only if its DEBUG prototype exists).
- [ ] Week 1 and week 2 check-ins; report "n of N", missing data separately; no significance claims.

## 5. Every week: four-post rotation (campaign token on each link)

| Day | Post | Token |
|---|---|---|
| Mon | "Answer first" clip: a synthetic problem → answer → Merc asks (Video A style) | `social-video-a-answer` |
| Wed | "Merc asks of the week": one reasoning question as a poll; answer + why the next day | `social-post-weekly` |
| Fri | "Tonight's homework → tomorrow's practice test" (Video B style; real counts only) | `social-video-b-practice` |
| Sun | AI literacy: a Learn AI idea or an existing on-message reel ("check what AI says") | `social-post-weekly` |

## 6. A school or club demo (20 minutes)

Synthetic problems only, on a moderator device: photo → answer → Merc asks → a wrong tap and its hint
→ "Try one on your own" → Study (Choose a topic) → Progress → Learn AI (Basics / Deep dive,
certificates) → Settings (Delete my data). Then questions on privacy: no account, what goes to the
server and to Claude, chats kept 30 days, photos deleted after the reply, topics saved only on the phone. Token
`school-pres-<code>-<yyyymm>` or `club-demo-<yyyymm>`. Follow the school's rules on who may install.

## 7. April–May: AP review campaign

- [ ] Weekly "Choose a topic" posts from the starter topics (AP Calculus, Chemistry, Psychology,
      US History, Biology, Human Geography) and "5-question review" reminders in posts (no app
      notifications are added).
- [ ] Copy rules: "practice questions written for review", never "official", "released", "real exam
      questions" or predicted scores; the trademark line if decided. Token `social-ap-review-2027`.

## Rollback (any time)

Set `COACH_ENABLED=0` on Railway (redeploys): every app gets today's question-first tutor on the next
turn, practice routes answer 503 `coach_disabled` (the app says practice isn't available right now),
and nothing is deleted (chats, saved topics and results stay on devices). A full UI rollback is a build
with `CoachFlag.clientAllowed = false`.
