# Age screen, consent and session ID (spec section 5, items 1, 2, 3 and 7)

DRAFT for the founder and lawyer. `COPY_REVIEW.md` has the summary. When a
student says in a chat that they are under 13, the server says so in its reply
(`safety_v1`) and the app stops: `AgeLock.statedUnder13InChat(needsSupport:)`.

## How it works

**Age screen.** "How old are you?" with an empty number field. Whole numbers
from 1 to 120 count, in any script's digits. Anything else gets "Enter your
age as a number." Nothing on the screen, in VoiceOver or in the button's
state hints at a cutoff. The number lives only in the text field and is
dropped when it becomes a range (`AgeEntry.band`, `AgeStep.submit`).

**What is stored.** One Keychain item (service
`com.mayoailiteracy.mercurius.age`, key `age_band`) holding `child`, `teen`
or `adult`. This device only, never synced, survives a reinstall. It is in no
log, request or event.

**A Keychain that can't be read** (for example before the first unlock) is
tried three times, then shows the start-up failure screen with a retry. It is
never read as "adult", and nothing is made. A refused write is retried when
the app comes forward, and the stop screen then makes no reinstall promise.

**On the web** (the widget and `/app`) the age is typed too, with the same
rules and the same error line (`Core.parseAge`). The rest of the app's age
work is NOT on the web: no stored range, and an under-13 stop still lasts 7
days in that browser, storing only its time (question 8).

**Under 13.** Stop screen with no way on, no ID made, no requests, on every
later launch and after a reinstall. If the app was running, requests in
flight are cancelled, and reminders and the Live Activity (the app's only
widget) are cleared. In a simulator, deleting and reinstalling the app kept
the stop.

**A stopped device that already has an ID** (used before, then reinstalled;
or stopped from chat) keeps it, and it is the only key to what the server
has. Settings is closed, so the stop screen, and the Mac's Settings window,
add a note for a parent: the last 4 characters, "Copy ID" for all of it, and
privacy@trymercurius.com (`StopParentNote`, `AppGate.idKeptBehindStop`). It
sends nothing and makes nothing. A device with no ID has no note and no
button.

**The switch.** `UnderThirteenPolicy.current` in `AgeLock.swift`:

| Case | Stop screen | Next launch | Chats and ID on the device |
|---|---|---|---|
| `endChatOnly` | until the app is closed | opens as before | kept |
| `lockKeepChats` (now) | for good | stopped | kept, out of reach |
| `lockEraseChats` | for good | stopped | erased, ID too |

No case erases the server's copy, because that would be one more request. The
same switch decides what an under-13 answer on the age screen erases.

**The anonymous ID** is made in one place for a new student: "Got it", after
"Agree and continue" (`AppGate.agree`). Before that, after "Not now", after
withdrawing and behind the stop, `SessionIdentity` refuses to give an ID and
`APIClient` refuses to build a request. The lesson-player install ID waits for
consent too.

**Older installs**

- Agreed already, no range stored: not asked, not locked out, ID kept.
- An under-13 stop from 2.3 to 2.3.2 that is still running becomes the new
  stop, so a 7-day stop becomes one with no end. An expired one means the
  student is asked again.
- `consentVersion` stays 1, so nobody is asked to agree again.

**Withdrawing** removes the ID and forgets a 13+ range. "Delete my data &
start over" keeps the range. Neither forgets an under-13 one.

**Session ID on screen** is the last 4 characters ("…7F3A") in Settings (iOS
and Mac), the device-only reset sheet and the web widget. Copy copies all of
it. VoiceOver reads only those 4.

## Changed claims

App wording is in `GateDraftCopy.swift` unless a file is named.

| Where | Old | New | What makes it true |
|---|---|---|---|
| Age screen | "Checked on this device only — your age isn't saved or sent anywhere." | "This device keeps only an age range, never the number you type. Neither is sent to us." | `AgeBand.storedValue`, `AgeStep.submit`; test scans stored values for digits |
| Age screen | wheel, "Select your age", "12 or younger" to "18 or older" | typed field, "Your age", "Type your age to continue", "Enter your age as a number." | `AgeStep` |
| Stop screen | "Come back when you're 13. This device stays blocked for 7 days — your age itself isn't saved. If it's a mistake, ask a teacher or parent." | "Mercurius has stopped on this device and won't send anything from it. It stays stopped if you close or reinstall the app. If that's a mistake, ask a parent or teacher." | `AgeBandStore`, `AppGate.stop`, `APIClient.requirePermission` |
| Stop screen, only with an ID on the device; also Mac Settings (`stopParentTitle`, `stopParentMessage`) | (new) | "For a parent or guardian" / "This device has a Mercurius session ID from before, so chats may still be on our server. To have them deleted, copy the whole ID below and email it to privacy@trymercurius.com. Only its last 4 characters are shown." | `AppGate.idKeptBehindStop`, `SessionIDCopyCard`; runbook sections A and C (a person does the deleting) |
| Stop screen, stop not stored | (new) | "Mercurius has stopped and won't send anything while this screen is up. If that's a mistake, ask a parent or teacher." | `AgeLock.isStopStored` |
| Start-up failure (`AppGate`) | (new) | "Mercurius couldn't read what it saved on this device. Unlock the device and try again." | `AppGate.start` |
| "Not now" | "You can agree any time — nothing is sent until you do." | unchanged, now also true of the ID | `AppGate.notNow` |
| Mac Settings (`MacSettingsView`) | "Settings open once you've finished setting up…" | behind the stop: "Mercurius is for ages 13 and up." | `AgeLock.isStopped` |
| Widget and `/app`, age screen | a list, "Select your age", "12 or younger" to "18 or older" | typed field, "Your age", "Enter your age as a number." The line above it ("your age isn't saved or sent anywhere") is unchanged | `Core.parseAge`, `submitAge` in both; the field has `autocomplete="off"` |
| `PrivacyChoicesView`, no accounts | "The age you pick during setup isn't saved." | "If you typed your age during setup, this device keeps only the age range it falls in, never the number, and neither is sent to us." | `AgeBand` |
| `PrivacyChoicesView`, delete row | deleting or withdrawing "gives you a new ID" | "Deleting gives you a new ID; withdrawing removes it, and a new one is made only if you agree again." | `SettingsViewModel`, `AppGate.withdrawConsent` |
| `PrivacyChoicesView`, withdraw text and alert | "gives you a new anonymous ID" | "removes your anonymous ID"; the alert adds "A new ID is made only if you agree again." | same |
| Device-only reset (`DeviceOnlyResetNotice`) | "with this ID, so copy it first." | "with the whole ID, so copy it first. Only its last 4 characters are shown." | `SessionIDMask` |
| Widget, Privacy & your data | "with this ID" / "these IDs" | "with the whole ID: use Copy, because only its last 4 characters are shown." | `Core.maskSessionId`, `copySessionId` |
| privacy.html, terms.html, support.html | picker, 7-day stop, "your age is never saved" | typed age, range kept on the device, stop with no time limit; the 7-day text now names versions 2.3 to 2.3.2 | as above |
| privacy.html | ID made "when you open the app for the first time" | made when you agree; "Not now" sends nothing | `AppGate.agree` |
| privacy.html | (new) | in a web browser the stop is 7 days and only its time is kept | `Core.ageBlockActive`, `web/app.html` |
| privacy.html (parents), support.html | ask the student to use Settings, or email the ID "copied from Settings" | Settings can't be opened behind the stop; from the new version, copy the ID from the note on the stop screen; older versions: update first; deleted within 7 days | `StopParentNote`, `AgeLock.load` (an old stop carries over), runbook section C |
| privacy.html | withdrawing erases and shows the agreement | also removes the ID, from the new version | `AppGate.withdrawConsent` |
| privacy.html, support.html | email the ID "shown in Settings" | copy the whole ID; the last 4 are not enough | `SessionIDMask`, runbook |

**Before publishing the three pages:** 2.3.3 is a placeholder for the version
that ships this. Publish on its release day and change the Effective dates.
The server branch's page covers "said in chat"; add that the app then stops
on that device too.

## Questions for the lawyer

1. **A mistyped age has no way back.** Typing 1 instead of 16 stops the
   device for good, reinstall included, and support can't lift it. Is that
   right, or should there be a way back (a parent, a time limit)?
2. **Turning 13.** The stop never ends, since we keep no age or date. Same
   question for 17 to 18: the range isn't updated.
3. **Existing students** who agreed before this have no range. Ask them at
   the next update, or leave them?
4. **An ID that already exists when under 13 is entered** (an install from
   before this version that never agreed, or a student who withdrew). It is
   kept on the device, unused, and a parent can copy it from the stop screen
   to ask us to delete the server's data. Is that enough, or should the app
   erase the ID, the server's data, or both, by itself?
5. **"Not now" with an existing ID.** Nothing is sent and the ID is kept.
   Erase it?
6. **`lockEraseChats`** erases the device only. Must the server's copy go
   too? The erased ID was the only key to it, so the parent note goes as
   well and nobody can ask for the deletion any more.
7. **`UnderThirteenPolicy`**: which case for a statement in chat? It can be a
   joke or be misread, and the default can't be undone.
8. **The web** (widget and `/app`) has the typed age, but still a 7-day stop
   that clearing the browser removes, and no parent note on its stop screen.
   Should it match the app?
9. Does the new wording need a new `consentVersion`, so everyone agrees again?

## Before release

**App Review can lock itself out.** The current notes tell the reviewer to
pick an age under 13 and then reinstall to go on. That no longer works. The
notes must say to test 13 or older first, and that an under-13 answer stops
that device for good. The same goes for TestFlight testers and pilots.

## Docs that need edits (not changed here)

- `docs/APP_STORE_LISTING.md`: 148 ("fully visible"), 180-207 (7 days,
  "The picker opens on…", "age itself is never stored"), 285-316 (wheel,
  7 days, "reinstall the app and pick 13 or older", "full session id"),
  571-610 (Mac menu, 7 days, "full session id") and the note after it. Check
  the App Privacy answers against the stored range.
- `ios/docs/APP_STORE.md` 43-47: wheel, `AgeBlock`, 7 days.
- `docs/PILOT_PLAYBOOK.md` 91-100: reinstalling no longer clears a stop, and
  "isn't saved" is wrong. A mis-typed age now loses that phone for good.
- `docs/REVIEW_REHEARSAL.md` 45, 65-72, 168, 184, 255: step 3 relies on a
  reinstall; the ID isn't fully shown.
- `docs/mac-app/FOUNDER_STEPS.md` 158, `03-tests-ci-release.md` 162, and
  `-KeepAgeBlock` in `PR.md`, `VERIFY.md`, `05-review-fixes.md`.
- `docs/lesson-player-pilot/` METRICS, HANDOFF, PROGRESS: `first_open` is now
  logged at consent, not at launch, so the funnel no longer counts people who
  leave during the first-run screens.
- `CLAUDE.md`: `-KeepAgeBlock` is now `-KeepKeychain`; new DEBUG arguments
  `-UITestsLiveFetches`, `-CountRequests`, `-StateUnder13After <s>`;
  `-ResetConsent` clears the age range; `AgeBlock.coolOffDays` is gone; the ID
  is made at consent.

`docs/PRIVACY_DELETION_RUNBOOK.md` is updated: ask for the full copied ID,
never look up by the last 4, compare Discord's first 8 with the start of the
copied ID, and send the ID in the `X-Session-Id` header.
