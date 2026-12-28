# trymercurius.com copy draft (standalone; no site source edited)

## 0. Why this is standalone copy, not site edits on this branch

The site deploys from `main` on Netlify (`marketing/`, memory/DESIGN decision 17). Spec R2 code ships
dark in production (`COACH_ENABLED` unset = off under `NODE_ENV=production`) and its app needs an App
Store release, but the site has no switch: merging `marketing/` edits with this branch would publish
"answer first" copy before any student can get it. Spec §10: prepare source edits "behind the
appropriate release path", otherwise "provide standalone copy". So this file is the copy plus a
line-by-line map; apply it in a separate site PR, merged only after the R2 build is live AND
`COACH_ENABLED=1` is set. The deferred 14-part site brief (`mercurius-site-conversion-brief`, founder:
"don't build yet") is not built here.

Line numbers are of `marketing/` at `398206b` (unchanged on `spec-r2`).

## 1. Hero (`marketing/index.html`)

| Element | Today | Draft |
|---|---|---|
| `<h1>` (:128) | Learn how AI *really works.* | Get the answer. *Understand the why.* Master the concept. |
| deck (:129) | AI sounds sure. That doesn't mean it's right. | Snap a problem. Merc gives you the answer, then asks one quick question about how it works. |
| lede (:130-133) | A free tutor for iPhone. Merc asks instead of telling, so you learn to check what AI says. | Save your topics and turn tonight's homework into tomorrow's practice test. Free on iPhone and iPad, no account. |
| primary CTA | App Store badge | **Try a question** (button to `/get`, which redirects to the App Store; keep the badge beside it) |
| secondary CTA (:138) | Try part of a lesson (`#demo`) | **Explore AI literacy** (to the lessons section / `#demo`, which stays the AI literacy demo) |
| fineprint (:140) | Free on the App Store. For iPhone and iPad, iOS 17 or later. | unchanged |
| `<meta name="description">` (:12) | …Merc asks questions instead of handing you answers… | Mercurius is a free study tutor for iPhone and iPad. Get the answer first, then one quick question about how it works, then practice on your own. Plus a course on how AI really works. |
| `og:description` (:17) | AI sounds sure… The free AI literacy tutor that asks instead of tells. | Get the answer. Understand the why. Master the concept. Free, no account. |

Supporting copy (spec, verbatim): "Snap a problem. Merc gives you the answer, then asks one quick
question about how it works. Save your topics and turn tonight's homework into tomorrow's practice
test."

## 2. Sections that describe the old default

| File:line | Today (summary) | Draft |
|---|---|---|
| `index.html:306` | "So Merc asks instead of telling. Here's a piece of a real lesson." | "In lessons, Merc still asks first. Here's a piece of a real lesson." (lessons keep their pedagogy) |
| `index.html:446`, `:495-535` (mode pills, mode cards) | Socratic (default) · Debate · Discussion; "asks questions back instead of handing you the answer" | Four pills: **Ask** (default: answer first, then one question), **Guide me first** (asks first; you work it out), Debate, Discussion. The Guide me first card keeps today's Socratic thread as its example |
| `index.html:615` | "Socratic asks you questions. Debate argues back. Discussion scores your reasoning." | "Ask answers first, then checks the why. Guide me first asks first. Debate argues back. Discussion scores your reasoning." |
| `features.html:11` (meta), `:101-104` card "Questions, not answers" | "Merc asks you questions instead of handing you the answer." | Card "Answer, then understand": "You get the answer and the reason first. Then Merc asks one question about the idea that makes it work. Answer it, or move on." |
| `features.html:150-159` "Fast answers don't stick." … *Guided, not given.* | argues against fast answers | "Answers stick when you use them. After the answer, one quick question, then a fresh problem on your own: tonight's homework becomes tomorrow's practice." |
| `features.html` (new card) | – | "Practice tests from your own topics": "Save topics on your phone. Take a five-question review or build a test of 5 or 10 questions. Only your own tries count." |
| `how-it-works.html:80-137` (Ask → Explore → Understand) | "Merc walks you through it with questions" | Ask → **Understand** ("one quick question about how it works; a hint if you miss, never a grade") → **Practice** ("a fresh problem, answer hidden till you try") → **Review** ("saved topics become a practice test") |
| `trust.html:93-108` "Learning comes first… won't write your homework… No ghostwriting" | | Keep "No ghostwriting" (essays) and "Says when it's not sure". Replace "Merc won't write your homework" with "Answers come with the why: one question about the key idea, and practice you do on your own." |
| `audience.html:83-104` (teachers/parents) | "An AI that makes students do the thinking instead of skipping it." | "It answers, then checks the thinking: one reasoning question after every answer, practice with the answer hidden, and results that count only a student's own tries. Lessons and unit checks still ask first." Keep school-facing claims to what exists (no classroom dashboard, no teacher controls beyond today's). |
| `modes.html:83-189` | Socratic "The default…" | Ask (default) and Guide me first sections; Debate/Discussion unchanged. Note: the **Mac app** still uses Socratic as its default (say "on iPhone and iPad") |
| `reels.html:217-219`, `:390-399` | "Stuck? Merc gives hints, never answers." / "Merc stays in Socratic mode and answers with a question…" | Founder decision (below) |
| `support.html:114-125` reminders "under Progress (tap the flame in the chat header)" | | "under Learn AI → Progress (AI literacy progress)" — re-check the final path in the build |
| `support.html:128-154` "What does Mercurius send to the AI?" | chat + photos | add: "When you practice, the topic (and for 'Practice this', your question) goes to our server and Claude to write the question. Saved study topics and practice results stay on your phone." |
| `privacy.html:128-145` | messages / session id | add a paragraph **Saved study topics**: device-only store, opt-in ("Save topics" / "Not now"), turn off in Settings or Study, "Clear saved topics", erased by "Delete my data & start over" |
| `privacy.html:405-416` "Delete everything from inside the app" | lists server data | add "and, on the device, saved study topics, practice results and sessions" |
| `scripts/build-site-chrome.mjs:228` + every page's footer | *Guided, not given.* | Founder decision (below); candidate: "Get the answer. Understand the why." |

## 3. Founder decisions

1. **Footer tagline "Guided, not given."** It reads as "we won't give you the answer", which is no
   longer the default. Options: keep (it still describes lessons and Guide me first), or switch to
   "Get the answer. Understand the why."
2. **"Never answers" reels** (`docs/marketing-reels/ads.json` n = 0, 2, 3, 4, 9, 30;
   `marketing/reels.html:217-219, :390-399`). They are true of lessons and Guide me first only.
   Options: retire, recaption ("In lessons, Merc makes you work it out"), or keep as AI-literacy reels.
3. **"AP" on the site** (AP review campaign, starter topics): add "AP is a trademark registered by
   College Board, which is not affiliated with, and does not endorse, Mercurius." Legal review.

## 4. Never on the site

Grades or score improvements, "instant", "always right", "official AP questions", predicted exam
scores, "replaces tutors", a teacher dashboard or classroom platform (none exists), or "never gives
answers" for Ask.
