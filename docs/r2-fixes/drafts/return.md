# Test dates, reminders, two-screen onboarding, identity, usage counts (spec section 9)

DRAFT for the founder and an adult or lawyer to check. Every behavior here is
behind an `R2Flag` (`-Flag_<name> YES|NO`, all on by default).

## Strings that are yours to edit

One file, `ChatFeature/Sources/IdentityCopy.swift`.

| String | Shows |
|---|---|
| "Get the answer. Check it. Prove you know it." | Onboarding screen 2 on iPhone and iPad, and an empty Ask chat |
| "Bring a question. Understand the answer." | Onboarding screen 2 on an iPhone or iPad whose server has said answer first is off (someone agreeing again) |
| "Guided, not given" | Onboarding screen 2 on the Mac, and an empty Guide me first chat |
| "Merc is an AI study tutor. Bring your homework, or a question about AI." | Under each of them on screen 2, where there is room |
| "Type a question or snap a photo." | Before the next two, where the message box has a camera button. "Type a question or attach a photo." where it doesn't (the Mac, a device with no camera, answer first off) |
| "You get the answer, then one quick question about how it works." | In Ask |
| "Merc helps you work it out before showing the answer." | In Guide me first |

"Get the answer. Check it. Prove you know it." is true **on iPhone and iPad
with answer first on** (`COACH_ENABLED=1`): the card, practice and reviews are
only there. The Mac has none of them, so it never shows the line. On a first
run the app can't know what the server says, because nothing is asked before
the agreement, and shows the line anyway, as the spec asks. **So answer first
must be on in production before this ships**, or a new student reads "Get the
answer" and lands in a guided chat. It is not a promise about grades, and
nothing in the app says it is.

## The agreement (onboarding screen 2)

`GateDraftCopy.welcome*`, drawn by `WelcomeStep`. One button is the agreement.
It replaces the four-screen flow's switch plus button; `shortOnboarding` off
brings those back.

| Row | Words | What makes it true |
|---|---|---|
| Messages | "Your messages and any photos are sent through our server to Anthropic's Claude to generate replies." | `server.js` relays every chat turn; there is no other provider (`lib/claudeCall.js`) |
| How long | "Our server deletes messages after 30 days (180 if you report one), or any time from Settings. Deleting the app doesn't. Anthropic keeps its copy up to 30 days, longer if flagged or required by law." | **True once this server is live: see below.** The sweep in `lib/scheduler.js`; `DELETE /api/session`; Anthropic's part is its published policy, which an adult should check again |
| ID | "No account. An anonymous ID on this device keeps your chats together." | `SessionIdentity`, made in `AppGate.agree()` and nowhere earlier |
| Counts, added to the ID row only when this app will send them | "The app also sends usage counts without the ID. You can turn those off in Settings." | `UsageEventReporter`, `APIClient+Events.swift`, `UsageEventTests`, `UsageEventReporterTests.wire` |

**The 30 days are true only once this version's server is live.** Production
still deletes messages after 90 days and an unanswered photo after 24 hours.
On this branch the server's defaults are 30 days (`MESSAGE_RETENTION_DAYS` in
`lib/scheduler.js`) and one hour (`IMAGE_RETENTION_HOURS`), the same as in
`GateDraftCopy.disclosureRetention` and `PrivacyDraftCopy.howLong`. Before any
build with these words ships:

1. that server is deployed, and
2. Railway has no `MESSAGE_RETENTION_DAYS` or `IMAGE_RETENTION_HOURS`, or has
   30 and 1. A value set there wins, and could keep chats longer than the app
   says.

`tests/appRetentionCopy.test.js` fails when the app's numbers, the server's
defaults or `.env.example` differ. It can't see Railway. The paragraph is in
`COPY_REVIEW.md` too (section 9).

**Left out of the short rows** and still in Settings → Privacy choices and the
policy: photos are deleted once Merc has replied. Check that you are happy
with that.

`ConsentGate.currentVersion` is still 1, so nobody who agreed before is asked
again. They were never asked an age either, so their app sends no usage counts.

## "What Merc can't do"

The same four rows (`DesignSystem/MercLimits.swift`), now a card under the
first answer, once, for a student who agreed on the short flow. It never shows
where the crisis card is. Always in Settings → About. The 988 line is
therefore no longer on a screen every student passes before chatting; the
crisis card itself does not depend on it.

## Test dates and reminders

`StudyFeature/Sources/Loop/LoopCopy.swift` ("In Study").

| Claim | What makes it true |
|---|---|
| "One new question each. Answer it on your own and it counts as the review." | `StudyLauncher.review` starts one generated question; `SkillEvidence` counts only a first answer without a hint or a shown solution |
| "At most one a day, and only when a review is ready." | `ReviewReminderPlanner`, `ReviewReminderLog`; `ReviewPlanModelTests.neverQuiet` runs weeks of random use against a fake notification center |
| "Never between 9 PM and 7 AM, or from 8 AM to 3 PM on weekdays." | `ReviewReminder.init` refuses such a time. Every weekday counts as a school day: the app knows no holidays |
| "Ready now: …", "Next up: …" and "Check due" in Progress | `LoopProgress` reads the saved dates (`ReviewPlanModel.tests`), the same as Study's list and the reminders. "Review done" does too (`StudyLoopStore.tests`) |
| "The reminder doesn't name your topics." | `ReviewReminder.title` and `.body` are fixed: "Merc", "A short review is ready whenever you'd like it." |
| "A test date you set, and the time you pick for reminders, are kept on this device and never sent to us." (Privacy choices) | `ReviewPlanFile`, a file on the device; no request carries it. A count, "a test date was set", goes out without the date or subject, if counts are on |
| "Deleting your data removes the dates and any reminder still to come." | `LocalDataEraser` → `ReviewPlanModel.eraseAll`; `ReturnDataErasureTests` |
| "This is cramming: it can help for the test, but it fades fast." | A teaching claim, shown for a test in two days or fewer. For you to confirm |

iOS's own question never comes without a test date
(`ReviewPlanModel.turnOnReminders`): not from "Remind me" on the date's sheet,
nor from the switch in Study or Privacy choices. That switch shows once a date
is set, and stays while reminders are on so they can be turned off. "Clear
saved topics" keeps the dates.

**The older reminders stop on iPhone and iPad.** With `testDates` and
`reviewReminders` both on, the daily streak reminder and the Sunday and
Wednesday lesson nudges schedule nothing, their switches and offers are
hidden, and pending ones are removed. With either flag off they work as
before, and any review reminder still pending is removed.

**The Mac keeps the older reminders** exactly as they are today, streak wording
and all, for a student who turned them on. It has no Study, so review
reminders and their quiet hours don't exist there. To stop them too, change
`AppEnvironment.retiresOlderReminders`.

## Usage counts (Settings → Privacy choices)

`PrivacyDraftCopy.usage`: "Counts of what gets used, such as a question sent or
a review done, so we can tell whether the app helps. They carry no ID, message
text, photo, subject or topic. Our server adds them to a daily total, kept for
90 days, and can't tell whose they were. That also means a count already sent
can't be taken back out."

| Claim | What makes it true |
|---|---|
| No ID, text, photo, subject or topic | A closed list of events with fixed values (`UsageEvent`); the request has no session header or cookie; `lib/usageEvents.js` drops anything else |
| Added to a daily total | `usage_event_counts (day, event, detail, n)`; there is no row per event |
| Can't tell whose | No key is sent or made. Like any request, it shows our server the network address, used in memory for the rate limit and not stored with the counts. **The policy should say that; the line in the app doesn't** |
| 90 days | `USAGE_EVENTS_RETENTION_DAYS`, swept daily. Not decided by you yet |
| The off switch | `UsageEventReporter.setOn(false)` also drops what waits; "Delete my data" leaves the switch as the student set it |

**The server collects nothing until you turn it on.** `USAGE_EVENTS_ENABLED`
is off by default: `/api/events` then answers 204 without parsing what was
sent. Leave it
off until an adult has approved the words above and the privacy policy
mentions the counts. App Store privacy answers and `PrivacyInfo.xcprivacy`
need the same check first ("Product Interaction", not linked to identity).

## Basics

`basicsForAdultsOnly`: hidden for 13 to 17 (the Learn AI switch, Ask's next step, the Mac
sidebar, links and its certificate unless already earned), kept for adults. An
install that was never asked an age is treated as a teen's, except when Basics
is already the course that learner chose or started. Progress is never erased.
The website and store text still offer Basics to everyone.

## Docs that need edits (not changed here)

- App Review notes: the first run is now two screens, and Basics needs an age
  of 18 or over.
- `docs/APP_STORE_LISTING.md` and screenshots that show Meet Merc, the
  disclosure switch, Your path or "Remind me to practice".
- `CLAUDE.md`: new DEBUG arguments `-GateStep welcome`, `-GateSize 375x647`,
  `-SeedReviews YES`, and the `-Flag_<name>` switches.
