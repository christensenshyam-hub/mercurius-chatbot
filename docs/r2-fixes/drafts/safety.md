# Safety and privacy wording: drafts for review

Pass 3, server half. None of this wording has had legal review. "Code" is what makes a sentence true on this branch.
Anthropic's pages were read on 2026-12-22:

- Minors: support.claude.com/en/articles/9307344 (dated March 16, 2026)
- Retention: privacy.claude.com/en/articles/7996866 (updated July 1, 2026)
- Models kept at least 30 days: support.claude.com/en/articles/15425695

## Claims that are new or changed

The claims added after the pass 3 review (practice text, saved topics, reports, voice input) are in `COPY_REVIEW.md`, section 2.

| Claim | Where | Code or source |
|---|---|---|
| Chats and lesson messages are kept 30 days (was 90) | `marketing/privacy.html`, `support.html`, `trust.html`, `web/app.html`, `public/widget.js`, `lib/appFacts.js`, `lib/basicsGuide.js`, safety rule 5, `docs/APP_STORE_LISTING.md`, `docs/spec-r2/launch/store-copy.md` | `lib/scheduler.js` `MESSAGE_RETENTION_DAYS`, every 5 minutes |
| A photo is deleted once its reply is finished; after 1 hour if there is none (was 24 hours) | privacy, support, `lib/appFacts.js`, store texts | `settlePhoto` in `server.js`; `IMAGE_RETENTION_HOURS`. A delete that fails is left to the 1-hour purge |
| To ask about a photo again later, send it again | privacy | `PHOTO_REATTACH_TURNS` is 0 |
| A reported reply or question, with the message before it, is kept 180 days, longer than the chat | privacy, support, web gate, widget, app facts, Basics guide, safety rule 5 | `REPORT_RETENTION_DAYS`; `POST /api/report`. A message that says the student is under 13, or that got the stop text, is left out of the report |
| Practice sets are kept, encrypted, for 24 hours; what was asked for only until the set is finished; answered-question marks up to 30 days in memory | privacy | `practice_jobs` in `db.js`, `lib/practice/jobs.js`, `PRACTICE_JOB_RETENTION_HOURS` |
| What a usage row holds: what the call was for, model and settings, instruction version, Anthropic's request number, time, tries, how it ended, what our check found (it can be that the reply pointed to a crisis line), a scrambled copy of the session ID | privacy, "Usage rows" | `lib/callLog.js`, `lib/claudeCall.js`, `docs/r2-fixes/CALL_LOG.md` |
| Anthropic keeps what we send for up to 30 days, or longer if it is flagged for breaking its rules or the law requires it | web gate, widget (already on the privacy page) | Retention page: deleted within 30 days; up to 2 years for usage-policy violations, 7 years for their safety scores; longer where the law requires it. Our models are not on the list with a 30-day minimum |
| A student who writes that they are under 13, where the server recognizes it, gets a fixed answer (crisis lines if the message seems to be about danger); the message is not sent to Anthropic and not saved; its photo is deleted; earlier messages follow the schedule | privacy | `sendFixedReply` in `server.js`, `lib/underThirteen.js`, `lib/dangerWords.js` |
| After a delete, only a dollar total for each day stays, with no ID, for 400 days | privacy, "Your controls" | `deleteSession` and `erasedCosts` in `db.js`; `USAGE_RETENTION_DAYS` |
| "Merc is an AI and can make mistakes" | `web/app.html` | Minors page: say it is an AI |
| "An AI to help you think, not think for you" | `public/widget.js` header | same |

Fixed replies a student can see: `CRISIS_COPY` and `REFUSAL_COPY` (`lib/safetyCore.js`, unchanged) and, new, `UNDER_13_COPY` (`lib/underThirteen.js`):

> Thanks for telling me. Mercurius is made for ages 13 and up, so it isn't the right app for you yet. A parent or teacher can help you find something made for your age.
>
> If something is wrong or someone is hurting you, tell an adult you trust. You can also call or text 988, or text HOME to 741741, any time.

When the message also has a word of danger in it (`lib/dangerWords.js`), the student gets `CRISIS_COPY` instead, and the frame says both.

## Anthropic's guidelines for products used by minors

| Guideline | State | What there is |
|---|---|---|
| Say that it is an AI, not a human (required) | Met on the web and in replies; the app's label is the app's half | Lines above; safety rule 2 |
| Follow child-safety and privacy law such as COPPA (required) | **Open** | Ages 13 and up, an age question, the under-13 stop, short retention, deletion. Whether that is enough is a lawyer's question |
| Say on the website or in public documentation that we comply (required) | **Not met** | No page says so. I did not write that sentence: only a lawyer can tell us it is true |
| Age verification | Partly | The app and web page ask for an age and take the student's word |
| Content moderation and filtering | Partly | Safety rules in every prompt, Claude's own refusals, our crisis and under-13 checks, the safety field. No separate moderation call on what goes in or comes out |
| Monitoring and reporting | Partly | "Report" on replies, practice and cards; a review queue; a notice for each report; counts of crisis replies, refusals and safety turns. Nobody watches live, and no review time is promised |
| Educational resources on safe use | Met | The lessons on AI's limits; `marketing/trust.html` |
| Anthropic's child-safety system prompt, if offered | **Not met** | We have not asked for it. Ours is `lib/safetyCore.js` |

The page also says that these measures can fail and that Anthropic checks products from time to time.

## Questions for the lawyer

1. Is a student's "I'm 11" in a chat actual knowledge under COPPA? What must happen to the chats, photos and rows already stored under that session? Today they stay until their schedule or the delete button ends them.
2. Should that statement lock the app for good, or only end the chat? Today the server closes that thread until the student writes an age of 13 or older ("i meant im 16"), which it takes at their word, and a new chat works.
3. When only the model notices, the message has already gone to Anthropic. We then drop that turn's messages, but the usage row and the session stay. Is that enough?
4. The strict check also counts "I'm in 6th grade" and below as under 13. A few sixth graders are 13. Keep it?
5. What may we say publicly about COPPA, and who signs it off?
6. A usage row can show that a reply pointed to a crisis line. It is kept 400 days beside the session ID. Is that health data about a minor, and should it go sooner?
7. Does the database host keep backups? If so, "deleted" needs a sentence about them (`docs/PRIVACY_DELETION_RUNBOOK.md` has this open too).
8. The web page's consent version stays at 1, because data is kept for a shorter time. Do people who already agreed need to be asked again?
9. The web gate says "Your age isn't saved", and it remembers a stop for 7 days. Is that sentence precise enough?
10. Is there any duty to act on a crisis message beyond showing the hotlines? Nobody is told today.
11. After a delete we keep what the requests cost, added to one total for the day with no ID. On a day with one delete that is one student's total. Is "erases everything tied to your session ID" still right?
12. The Discord notices hold the first eight characters of a session ID and are never deleted. Is that acceptable?
13. Do state rules for AI chat with minors (for example, reminders that it is an AI) apply to a tutor?
