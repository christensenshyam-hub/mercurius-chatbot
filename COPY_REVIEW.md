# Copy review: what the app and the site tell students

**DRAFT. Nothing here has been approved.** An adult who is responsible for
Mercurius and a lawyer need to read it before any of it ships. It says what
the code does; it does not say that the law is met.

It covers passes 1 to 3, and what pass 7 adds (section 9).

Where things are: the app under `ios/Packages`, the server in `server.js` and
`lib`, the site in `marketing`, the web app in `web` and `public`. Two longer
lists, with the old and new wording: `docs/r2-fixes/drafts/gate.md` (age, stop
screen, ID) and `docs/r2-fixes/drafts/safety.md` (server and site).

**Order matters.** The app's sentences about 30 days, photos and practice
sets are true only once this version's server is live. If the app ships
first, they are false (today's server keeps chats 90 days and photos 24
hours). Publish the site pages on the same day.

## 1. Claims in the app

"File" is where the sentence lives. Read the exact words there; they are
short and may still change. App paths are under `ios/Packages`.

### Age, stop screen and agreement

All in `AppFeature/Sources/GateDraftCopy.swift` unless a file is named.

| Claim | String | What makes it true |
|---|---|---|
| The device keeps only an age range, never the number; neither is sent to us | `ageSubtitle` | `AgeEntry.band`, `AgeBand.storedValue`; `AgeLockAndGateTests` looks for digits in what is stored |
| Under 13: Mercurius has stopped on this device, sends nothing, and stays stopped after closing or reinstalling | `stopMessage` | `AgeLock`, `AgeBandStore`, `AppGate.stop`, `APIClient.requirePermission`. Zero-request tests in `AgeLockAndGateTests` |
| Stop that could not be stored: only "while this screen is up" | `stopMessageThisLaunch` | `AgeLock.isStopStored` |
| For a parent: this device has an ID, chats may still be on our server, copy the ID and email it | `stopParentMessage` | `AppGate.idKeptBehindStop`. A person does the deleting: `docs/PRIVACY_DELETION_RUNBOOK.md` |
| "Not now": nothing is sent until you agree | `pausedMessage` | `AppGate.notNow`; no ID is made and no request can be built |
| Messages kept 30 days, 180 for one you report; photos deleted once Merc has replied; Anthropic's copy within 30 days, later if flagged or required by law | `disclosureRetention` | Server: `lib/scheduler.js` (`MESSAGE_RETENTION_DAYS`, `REPORT_RETENTION_DAYS`), `settlePhoto` in `server.js`. Anthropic: section 3 |
| Messages and photos go through our server to Anthropic's Claude | `OnboardingSteps.swift`, `PrivacyDraftCopy.whereMessagesGo` | `lib/claudeCall.js` is the only path to the model |

Changed in this pass: "Checked on this device only — your age isn't saved or
sent anywhere" is gone, because a range is now kept. The full old and new
list for the age work is in `docs/r2-fixes/drafts/gate.md`.

### Settings and Privacy choices

All in `SettingsFeature/Sources/PrivacyDraftCopy.swift`.

| Claim | String | What makes it true |
|---|---|---|
| Delete erases chats, lessons, streak and progress on the device and our server, and gives a new ID. "Right away" is gone | `deleteAlert`, `deleteFooter` | `SettingsViewModel`; `deleteSession` in `db.js`. If the server can't be reached the app says so and offers a device-only reset |
| Anthropic's copy follows its own schedule; deleting here does not shorten it | `deleteFooter`, `anthropic` | Section 3. We have no call that deletes it |
| Chats and Daily Debate messages 30 days; a debate's side, tiles and score 400 days; its time zone sent, not stored; a photo until its reply is done, or an hour with no reply; reports 180 days; deleting the app deletes none of it | `howLong` | `RETENTIONS` in `lib/scheduler.js`; `zoneFor` in `lib/dailyDebateRoutes.js` |
| No sign-up, and no name or email needed; a name typed on a certificate stays on the device; a random ID on the device | `noAccounts` | `SessionIdentity`; `CertificateStore` (`EngagementFeature`) keeps the name in this device's settings and sends nothing |
| Withdrawing removes the ID; a daily count for your network, without the ID, stays 2 days | `deleteEverything` | `AppGate.withdrawConsent`; server draft |
| Saved topics are on the device. When you practice, the topic, some earlier practice questions and (from a chat) your question are sent; for a photo, Merc's answer to it too | `studyFooter` | `StudyBank`; `PracticeItemsRequest` (`skill`, `avoid`: up to 5 earlier questions, `source.q`: up to 600 characters); `ChatViewModel.practiceSourceQuestion` adds Merc's answer for a photo |
| To write practice, the same things go to Claude; answers go to our server; sets are kept, encrypted, up to 24 hours; answered marks up to 30 days | `studyDisclosure` | `lib/practice/jobs.js`, `PRACTICE_JOB_RETENTION_HOURS` |

"They stay on this device" was false for topic labels and is gone here and in
two more places: `SaveTopicsInvitationCard.body`
(`ChatFeature/Sources/Coach/StudyTopicSaving.swift`) and
`StudyCopy.savingExplainer` (`StudyFeature/Sources/StudyCopy.swift`). Both also
say what is sent for practice, a photo's answer included.

**Left out of the app on purpose, and on the privacy page only:** what a usage
row holds (400 days), the daily cost total after a delete, and the first eight
characters of an ID in our Discord notices.

### In a chat

| Claim | String | What makes it true |
|---|---|---|
| "Merc is an AI" | `AILabel.copy` (`ChatFeature`) | It is one. Shown above the message box in every chat and chat lesson |
| 988 by call or text, HOME to 741741, 911, a trusted adult; "US, 24/7" | `CrisisCardCopy`, `CrisisResourceLinks` (`DesignSystem`) | The services' own numbers, already in the app. Not rung or texted for this review: **someone should check them** |
| "People who can help right now" | `CrisisCardCopy.heading` | Same. It must not be read as "we told someone": nobody is told |
| "Report this answer", a flag beside every reply | `ReportFlag.label` (`ChatFeature`) | `ChatViewModel.reportMessage`, `POST /api/report`. The long-press menu stays |
| "Report this question" on Merc's question card | `reportLabel` (`ChatFeature`) | `ChatViewModel.reportCard`, `POST /api/report`. No review time is promised |
| "Thanks. Your report was sent." after a report, in the app, the web app (`web/app.html`) and the widget. Was "we'll review this response" and "A person will review this reply" | `ReportFeedback` (`ChatFeature`) | The request succeeded. No promise that a person reads it, because the server answers the same when it **drops** a report: past 20 a day for one session or 200 for one network (`lib/quotas.js`), or from a session it has never seen (`POST /api/report`) |
| "Checked", or "AI-written, not checked", under an explanation | `ExplanationLabel` in `ExplanationFooter.swift` | "Checked" only when the server's own code worked out the answer and the explanation agrees. Anything else, older items included, says not checked. **A student may read "Checked" as "a person checked it"** |
| "Report a problem" | `ExplanationLabel.report` | `ReportProblemMenu` |

The app gives no badge, streak, progress, saved topic or usage event for a
crisis turn. That is behavior, not a claim; no screen mentions it.

The practice message and written answers in the lesson player follow the same
rule: no line in the device log.

**When the card does not show.** It needs the server's safety signal, or a
reply that gave both hotlines and was then stopped or cut off. With the older
server a whole reply still has the hotlines in Merc's words, but no card. A
reply stopped before both has no card, unless the server's signal came first.
The server sends it before the first word when its own check reads the message
as danger, or as soon as the model's safety field says so, which is before the
first word too when the model puts it first, as it is told to.
If a flagged reply is cut off before its first word, the app shows
`CrisisCardCopy.line` in its place. No filter catches every message, and
nothing in the app says ours does.

## 2. Claims on the site and the web app

`marketing/privacy.html`, `support.html`, `trust.html`, `terms.html`,
`web/app.html`, `public/widget.js`. The table of changes and the code behind
each is in `docs/r2-fixes/drafts/safety.md`; the age and ID
changes to `privacy.html`, `terms.html` and `support.html` are in
`docs/r2-fixes/drafts/gate.md`.

Added after the pass 3 review:

| Claim | Where | What makes it true |
|---|---|---|
| Practice sends the topic, some earlier practice questions, your question from a chat (for a photo, Merc's answer too) and some answers to Claude | `privacy.html` (Practice sets, Anthropic), `support.html` | `lib/practice/prompt.js`, `lib/practice/author.js`, `practice_feedback` in `lib/practice/routes.js`, `ChatViewModel.practiceSourceQuestion` |
| Saved topics, results and unfinished practice are on the device; parts are sent when you practice | `privacy.html` | `StudyBank` (`PersistenceKit`); as above |
| A practice report holds the question, choices, right answer and the answer given | `privacy.html` | `PracticeSession.reportContent`, `reportUserMessage` |
| Reports have a daily limit, and those past it are not saved. "We read every report ourselves" is gone | `privacy.html`, `terms.html` | `noteReport` in `lib/quotas.js`, `POST /api/report`. **The code can't show that a person reads the ones that are saved** |
| If only the AI notices that a student is under 13, the message has already gone to Anthropic; we then delete our copy | `privacy.html` | `forgetUnder13` in `server.js`. The usage row stays (question 13) |
| From the new version, the app also stops on that device | `privacy.html` | `AgeLock.statedUnder13InChat` |
| The website's microphone button may send speech to the browser's maker; the app has no voice input | `privacy.html` | `toggleVoiceInput` in `public/widget.js` (`webkitSpeechRecognition`); its own notice says the same |

**Store text.** `docs/spec-r2/launch/store-copy.md` (description, review notes)
is now in line with this version: **update it again if anything here changes,
and before submission**. `docs/APP_STORE_LISTING.md` is the record of what was
submitted for 2.3.0 and is not this version's text. Until the new server is
live, the store page's "90 days" and "24 hours" are right; after that they are
out of date.

To settle before publishing:

1. The pages name 2.3.3 as the version with the new age screen. That is a
   placeholder. Set the real version and the Effective dates on release day.
2. `privacy.html` now says that the app stops when a student writes that they
   are under 13. Publish that sentence only with the version that does it.
3. The web app still says "your age isn't saved", and its stop lasts 7 days in
   that browser. The app and the web differ (question 10).
4. No page says that we follow child-safety and privacy law. Anthropic asks
   for that statement (section 3). It is left out because only a lawyer can
   say it is true.

## 3. Pages outside our control

All read on 2026-12-22. Read them again before publishing.

| Page | What we rely on |
|---|---|
| [Anthropic: how long API data is kept](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data) (dated July 1, 2026) | Inputs and outputs are deleted within 30 days. Longer for some services such as file storage, for terms agreed separately, to enforce its usage policy, or where the law requires it. Flagged content: up to 2 years; the safety scores for it: up to 7 |
| [Anthropic: products used by minors](https://support.claude.com/en/articles/9307344-responsible-use-of-anthropic-s-models-guidelines-for-organizations-serving-minors) | Required: say it is an AI; follow laws such as COPPA and say so publicly. Recommended: age checks, moderation, monitoring and reporting, teaching safe use |
| [Anthropic: commercial terms](https://www.anthropic.com/legal/commercial-terms) | The customer answers for everything under its account and must tell users to check facts for themselves. The person accepting must have the authority to do so. It gives no minimum age |
| [Apple: age rating values](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions) | Section 5 |
| [Apple: app privacy details](https://developer.apple.com/app-store/app-privacy-details/) | Section 6. Data that never leaves the device is not "collected" |

Our app copy says "up to 2 years" for flagged messages and does not mention
the 7 years for safety scores. An adult should decide whether it must.

## 4. How the age range is kept

- One Keychain item: service `com.mayoailiteracy.mercurius.age`, key
  `age_band`, value `child`, `teen` or `adult`. Never the number.
- It can be read after the first unlock, is for this device only, is never
  synced to iCloud, and is in no log, request or event
  (`AppFeature/Sources/AgeBand.swift`, `NetworkingKit/Sources/Keychain.swift`).
- **Closing the app** keeps it. **Deleting and reinstalling** keeps it too: iOS
  leaves Keychain items behind. This was seen in a simulator. Apple does not
  promise it, so a future iOS could change it.
- **"Delete my data"** keeps the range. **Withdrawing** forgets a 13+ range.
  Neither forgets an under-13 one.
- If the Keychain can't be read, the app shows an error and a retry. It never
  assumes the student is 13 or older.
- A new phone, or a phone that has been erased, asks again.

**An under-13 answer, typed or written in a chat**, goes through one switch,
`UnderThirteenPolicy.current` in `AppFeature/Sources/AgeLock.swift`:

| Case | Stop | Chats and ID on the device |
|---|---|---|
| `endChatOnly` | until the app is closed | kept |
| `lockKeepChats` (**set now**) | for good, reinstall included | kept, out of reach |
| `lockEraseChats` | for good | erased |

None of them erases what is on our server. When it was said in a chat, the
app removes that message from the device (also what a "Merc asks" card kept of
it), cancels everything in flight and sends nothing more. If the message was also about danger, the help card is at
the top of the stop screen until the app is closed; after that, and on every
other stop, one line with the same numbers stays.

## 5. Draft: App Store age rating answers

Current answers and reasons: `docs/APP_STORE_LISTING.md`, section 2. Changes
are in bold.

| Question | Draft answer | Reason |
|---|---|---|
| Violence (cartoon, realistic, graphic) | None | Not depicted |
| Guns or other weapons | Infrequent | Lessons discuss autonomous weapons as a topic |
| Profanity or crude humor | None | The tutor is told to avoid it |
| Mature or suggestive themes | Infrequent | Lessons on deepfakes, scams, consent and bias |
| Horror or fear | None | |
| Medical or treatment information | Infrequent | One lesson on AI in health care. **The help card shows crisis lines, not treatment** |
| Health or wellness topics | No, **adult to confirm** | The app is not about health. **It now has a card for a student in crisis**, which is a safety feature |
| Alcohol, tobacco, drugs | None | A student can ask in a history or biology question. See the note below |
| Sexual content | None | Merc declines it |
| **Dating and relationships** (new) | No | Students can't meet each other in the app, and Merc is told to decline romantic and companion role-play |
| Gambling, contests, loot boxes, purchases, advertising | None / No | The app has none |
| Unrestricted web access | No | No browser in the app; links open in Safari |
| Messaging and chat; user-generated content | No | Apple's definition is about users reaching each other. Students can only write to Merc |
| Social media | No | No profiles, feeds or followers |
| **Shared location** (new) | No | The app never asks for location |
| Parental controls | No | There are none |
| Age assurance | No | **The student types an age and we take their word. Apple's examples confirm an age (its Declared Age Range API, estimation, an ID). The stop no longer ends after 7 days, but it is still self-declared** |
| Minimum age | **13+** (set by hand) | Matches the stop screen. Keep it whatever the answers add up to |

**Note on AI.** Merc writes its own answers, so several rows above rest on what
it is told to do, not on fixed content. The adult who submits should read them
with that in mind. Apple's pages that we read give no rule for AI tutors; the
closest is "virtual companion" under Dating and Relationships, which means one
that engages in sexual or romantic content.

**Deadline.** Two questions are new since November 16, 2026: Shared Location,
and Dating and Relationships (an app with the second is rated 18+). Every app
must answer both by **January 12, 2027**, or with its next update if that is
sooner ([Apple, November 2, 2026](https://developer.apple.com/news/?id=yxkh08us)).

**Before submitting:** the review notes tell the reviewer to pick an age under
13 and then reinstall. That now locks the reviewer's device for good. They
must say: test 13 or older first.

## 6. Draft: App Store privacy label answers

Four data types, the same as today. All: linked to the user, **not** used for
tracking. **One purpose is new: Analytics for User ID.** App Store Connect and
`ios/Mercurius/Resources/PrivacyInfo.xcprivacy` must say the same thing, and
the file still has App Functionality only for User ID: once an adult agrees,
change both together (`docs/APP_STORE_LISTING.md` section 3 explains how).

| Data type | Purpose | Reason |
|---|---|---|
| User ID | App functionality, **analytics** | The random session ID that chats are kept under. **We also use it to count active students and how many come back after 1, 7 and 30 days** (`activityByDay` in `db.js`, for the admin page and the daily Discord summary) |
| Other user content | App functionality | Messages, captions, reports, **and what is sent to write practice: the topic, your question (for a photo, Merc's answer too) and earlier practice questions** |
| Photos or videos | App functionality | Attached photos. They are now kept for a much shorter time, but they still reach Anthropic, whose copy lasts longer, so they stay declared |
| Product interaction | App functionality, analytics | Lesson progress, lesson events, and a usage row for every request (which feature, model, tokens, cost, time, result), kept 400 days. **A crisis turn gives no lesson event, streak, progress or app event, but it does write a usage row, which can say that the reply pointed to a crisis line** |

Not declared, with the reason:

- **The age range and the typed age.** They never leave the device, so by
  Apple's definition they are not collected. If an age, or anything worked out
  from one, is ever sent, this answer changes.
- **Name on a certificate.** Stays on the device.
- **Health; sensitive info.** We don't ask for either. But a usage row can
  record that a reply pointed to a crisis line, beside the session ID, for 400
  days. **An adult and a lawyer should decide whether that must be declared**
  (question 6).
- **Contact info, location, contacts, purchases, diagnostics.** Not
  collected by the app. An email to support is outside the app.

## 7. Note: adopting Apple's Declared Age Range API

Not built. From [Apple's documentation](https://developer.apple.com/documentation/declaredagerange)
and [age assurance page](https://developer.apple.com/support/age-assurance), read 2026-12-22.

**What it does.** The app asks the system for an age range at up to three
cutoffs (ours: 13 and 18). The person, or a guardian through Family Sharing,
decides whether to share. The app gets a range, never a birthday, and how it
was declared: by the person, by a guardian, or, on newer systems, confirmed.

**What it would take**

1. The entitlement `com.apple.developer.declared-age-range`, on the App ID and
   in `ios/project.yml`.
2. iOS, iPadOS or macOS 26. We support iOS 17 and macOS 14, so **our own age
   screen stays** for everyone else, for "declined to share" and for "not
   available". The new symbols need both a compiler and a system check, or CI
   stops building.
3. One call before our age screen, mapped to `AgeBand`: below 13 is `child`,
   13 to 17 `teen`, 18 and up `adult`. `AgeLock` and the stop screen stay.
4. A rule for conflicts. Suggested: the younger answer wins, and a range from
   Apple never lifts a stop.
5. A rule for updates. Apple remembers the answer and refreshes it about once a
   year, so a 12-year-old who turns 13 could be let in. Our stop has no such
   way back today.
6. In regions with app-store age laws there is more: asking which duties
   apply, telling a guardian about significant updates, and acting when a
   guardian withdraws consent (Apple sends that to a server). Which regions
   count is a lawyer's question; Apple's page names none and leaves the legal
   duty with the developer.
7. Tests with Apple's sandbox accounts, a new age assurance answer in section
   5, and new sentences on the age screen and the privacy page.

**Size.** Items 1 to 4 fit in one file beside `AgeBand.swift`, plus tests. Item
6 is a project of its own because it needs a server endpoint.

**For:** a guardian's word is better than a typed number. **Against:** it covers
only newer systems, and holding an age signal may bring duties that a typed
answer does not. Ask the lawyer before turning it on.

## 8. Open questions

### For a lawyer

1. Is "I'm 11" in a chat actual knowledge under COPPA? What must happen to
   what is already stored under that ID? Today it stays until its schedule or
   the delete button ends it.
2. Should that sentence stop the app for good? It does now, it can be a joke
   or be misread, and it can't be undone, not even by support. The server is
   softer: it takes a later "I meant I'm 16" at its word, but the app has
   already stopped. Pick one case in section 4. **A student who typed 13 or
   older on the age screen is stopped too.** For that student, should the app
   only end the chat (`endChatOnly`), or ask once ("Did you mean that you are
   under 13?"), before a stop with no way back? The server's check now leaves
   anything that looks like reading, writing, language or game homework to the
   model ("I am twelve years old" can be a book's line, `HOMEWORK` in
   `lib/underThirteen.js`), but the model can misread such a line as well.
3. A mistyped age has the same effect. Should a parent, or time, be able to
   lift it? What about a student who turns 13?
4. When a stopped device has an ID, a parent can copy it and ask us to
   delete. Is that enough, or must we delete without being asked?
5. Must students who agreed before this version agree again? The wording on
   the agreement screen changed and `consentVersion` did not.
6. Is a record that a reply pointed to a crisis line health data about a
   minor? Should it go sooner than 400 days?
7. Is there a duty to act on a message about self-harm or abuse beyond showing
   the numbers? Nobody is told today, and the app doesn't say so.
8. What may we say in public about COPPA, and who signs it off?
9. Do state laws on AI chat with minors, or on app stores and age, apply to a
   tutor? Is one steady "Merc is an AI" line enough?
10. Must the web app match the app's age range and lasting stop?
11. Is "erases your chats, lessons, streak and progress on our server" right,
    given the daily cost total, the Discord notices, the network counts and
    any database backups?
12. Can a person under 18 agree to this at all, or is a parent's consent
    needed for ages 13 to 17?
13. When only the AI notices that a student is under 13, the message has
    already gone to Anthropic. We drop that turn's messages, but the usage row
    and the session stay. Is that enough?
14. The same check now also reads typed practice topics, practice answers and
    lesson-player answers. It counts only a full sentence there ("im 11 years
    old", "I'm in 5th grade"), and not where the question is about ages. Is an
    answer to an exercise a statement about the student at all? Not covered:
    unit-check answers, the fact-check box and "Merc asks" help.

More detail behind these: "Questions for the lawyer" in both drafts files.

### For a parent or guardian, or another responsible adult

1. **Which adult holds the Apple developer account?** The account holder signs
   contracts with Apple in their legal name. Posts on Apple's forums say that
   person must be old enough to sign contracts where they live; read the
   agreement itself. Is the name on the account that person's?
2. **Which adult holds the Anthropic API account**, and has that person read
   the commercial terms? They answer for all use of it.
3. Who holds the accounts for hosting, the database, the domain, email and
   Discord? Who pays if there is a large bill?
4. Who reads privacy@ and support@ email, and who does it when they are away?
   The site promises deletion within 7 days of a parent's request.
5. Who reads reports, and how soon? No screen promises it any more. They
   hold what students wrote, sometimes about something serious. Who should not have to read that alone?
6. Which adult answers if a school, a parent, a reporter or the police writes?
7. Would you be comfortable with your own 13-year-old reading the crisis card
   and the stop screen? What would you change?
8. Who approves this file, and where is that written down?

## 9. Pass 7: the two-screen first run and what comes after it

The longer list, with every claim about test dates, reminders, usage counts
and Basics, is `docs/r2-fixes/drafts/return.md`. All of it is a draft.

### Identity strings: yours to edit

One file, `ChatFeature/Sources/IdentityCopy.swift`.

| String | Shows |
|---|---|
| "Get the answer. Check it. Prove you know it." | Onboarding screen 2 on iPhone and iPad, and an empty Ask chat |
| "Bring a question. Understand the answer." | Onboarding screen 2 when the server has said answer first is off |
| "Guided, not given" | Onboarding screen 2 on the Mac, and an empty Guide me first chat |
| "Merc is an AI study tutor. Bring your homework, or a question about AI." | Under each on screen 2, where there is room |
| "Type a question or snap a photo." ("or attach a photo." with no camera button) | Before the next two |
| "You get the answer, then one quick question about how it works." | Ask |
| "Merc helps you work it out before showing the answer." | Guide me first |
| "Start with one problem you're working on." | An empty Ask chat with nothing ready, after "Good morning!" and so on (`AppFeature/AskNext.swift`) |
| "Ready now: …" with "Practice …"; or the next lesson with "Continue · Lesson …" | The same place, when a topic is ready or a course has been started. The words are Progress's (`LoopCopy.ready`) and the old Home's (`HomeState`) |

"Get the answer" is only true with answer first on (`COACH_ENABLED=1`), so it
must be on in production before this ships.

### The agreement, on screen 2 (`GateDraftCopy.welcome*`)

An age is still asked first. Under 13 and "Not now" still send nothing and
make no ID. One button, "Agree and continue", is now the agreement; there is no
switch beside it. **For the lawyer: is that a clear enough act?**

| Row | Words | What makes it true |
|---|---|---|
| Title and lead | "Meet Merc", "What you agree to" | |
| Messages | "Your messages and any photos are sent through our server to Anthropic's Claude to generate replies." | `lib/claudeCall.js` is the only path to the model |
| How long | "Our server deletes messages after 30 days (180 if you report one), or any time from Settings. Deleting the app doesn't. Anthropic keeps its copy up to 30 days, longer if flagged or required by law." | `lib/scheduler.js`; `DELETE /api/session`; Anthropic: section 3 |
| ID | "No account. An anonymous ID on this device keeps your chats together." | `SessionIdentity`, made in `AppGate.agree()` and nowhere earlier |
| Counts, only where the app will send them | "The app also sends usage counts without the ID. You can turn those off in Settings." | `UsageEventReporter`, `APIClient+Events.swift`. The server keeps nothing while `USAGE_EVENTS_ENABLED` is off. **Not covered by the switch:** lesson starts and completions, the request ledger and the return counts are kept 400 days under the anonymous ID (`db.js` `recordLessonEvent`, `usage`). The policy has to say so; the lawyer should decide whether the agreement does too. Daily Debate's daily totals follow the switch too, and are kept 400 days |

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
defaults or `.env.example` differ. It can't see Railway.

**Left out of the short rows**, and still in Settings, Privacy choices and the
policy: photos are deleted once Merc has replied. The rows about what Merc
can't do, 988 among them, are no longer a screen every student passes: they
are a card under the first answer and a page in Settings.

### Words that are new claims elsewhere

- Privacy choices, `PrivacyDraftCopy.review`, `usage` and `studyDaysDisclosure`:
  test dates, reminder time, study days and achievements stay on the device;
  the counts carry no ID, are kept 90 days and can't be taken back out. The
  90 days are not decided by you yet.
- The privacy policy and the App Store privacy answers (section 6) don't
  mention the counts yet. They have to before `USAGE_EVENTS_ENABLED` goes on.
- "This is cramming: it can help for the test, but it fades fast." is a
  teaching claim for you to confirm.

### The names of the cast

Shown beside each character, and read by VoiceOver (`CastMember.name`):
"Mina", "Mars", "Sol". Your decision, December 24: the name and nothing after it.

Where Mars is on the page the waiting line says "Mars is thinking…"; VoiceOver
says the same, and "Mars replied." after it. An empty Debate chat shows the mode's own title and line
("Debate", "Mercurius argues back. You take a side, it pushes the other.")
instead of Merc's hello.

- In a debate the replies carry "Mars" instead of "Merc", and in Daily Debate
  on iPhone and iPad so do the app's own lines ("Mars argues the other side.",
  "You: For · Mars: Against"). Your decision, December 24. The Mac and the
  website, where he isn't drawn, still say Merc. So do the reminder ("Merc is
  ready to argue the other side.", with Merc's picture) and one coaching line
  the server sends ("answer Merc's last point head-on").
- On a "Merc asks" card, "Sol" replaces "Merc asks" while the clue is
  the newest thing on it.
