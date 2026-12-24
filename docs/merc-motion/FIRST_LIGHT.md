# First Light

The opening of a new install: 5.8 seconds, once, over the first screen of the first run. Merc chases a spark up from the sunrise, lands, winks, and flicks it into place as the dot of the i in "Mercurius". Then he goes up to the head of the age screen, and that is the same Merc the student sees there. iPhone and iPad only; the Mac opens as it did.

It is the only opening in the app. The usual launch screen (`MercLaunchScreen`) is unchanged for every other launch, and so is Meet Merc's greeting.

| File | What it holds |
|---|---|
| `DesignSystem/Sources/FirstLight/FirstLightScene.swift` | Every frame as a pure function of the time and the places on the screen (`FirstLight.frame`) |
| `FirstLightWordmark.swift` | "Mercurius" as outlines, with the dot of its i apart, so the spark lands on the measured dot |
| `FirstLightRun.swift` | One clock, one end |
| `FirstLightView.swift` | Lays out once, then changes only transforms and opacities; Skip |
| `AppFeature/Sources/FirstLightOpening.swift` | Who sees it (`FirstLightLaunch`), how the app was opened (`LaunchRoute`), and Merc at the head of the age screen (`AgeHeaderMerc`) |
| `AppFeature/Sources/RootView.swift` | Starts it, puts it over the first screen, and ends it |

## Who sees it

All of these have to be true (`FirstLightLaunch.plays`):

- The first run was never shown on this device (`hasPresentedFirstRun`), finished, or agreed to; there is no age range, no session ID and no finished lesson. An ID that can't be read counts as one that exists.
- The age stop is not set.
- No link, reminder, shortcut or handoff opened the app.
- The two-screen first run is on (`R2Flag.shortOnboarding`). With the longer one the app opens on Meet Merc, who says hello himself.
- Neither Reduce Motion nor VoiceOver is on. They go straight to the age question.

`hasPresentedFirstRun` is written the moment the app first gets that far, played or not, and for people who are past the first run too. It is a separate, local key: it says nothing about age or consent, and leaving or skipping never brings the opening back. The session ID and the age range are in the Keychain, which outlives the app, so someone who deletes the app and installs it again doesn't see it either.

## How it ends

`FirstLightRun.finish` works once. After it the overlay is gone in the same update, with no fade of its own, and the age screen takes the keyboard.

| End | When |
|---|---|
| `played` | 5.8 s. The question comes up in the last 0.18 s, once his feet are over its heading. Where there is no room for Merc over the question it is 5.4 s: he fades with the lettering, and then the night |
| `skipped` | Skip: there from the first frame, at least 44 by 44 points |
| `interrupted` | The app is left, or covered by a call or the app switcher; a link arrives, the age stop is set, or Reduce Motion or VoiceOver is turned on |

The link is heard in `RootView` and nowhere else. A link that starts the app goes to the first listener only and isn't sent again, and iOS 18 sends it before `AppEntryView` exists. So `RootView` ends First Light and keeps the link in `AppEnvironment.pendingLink`; `AppEntryView` follows it, and clears it, once it is there. Don't add a second `.onOpenURL`.

Until then the screen under it takes no touches, isn't read by VoiceOver and has no keyboard. Nothing is typed, chosen or sent for the student.

## Merc on the age screen

His size is chosen once, from 114, 96, 80 and 64 points, as the tallest that leaves room for the heading, the field, the button and the number pad. At the accessibility text sizes there is no room, and he isn't there. His last frame in the scene equals his first on the screen; `FirstLightTests` compares them joint by joint.

## Watching it again (DEBUG)

Nothing stored is read or changed by either of the first two:

- `-FirstLight YES -GateStep age -hasSeenOnboarding NO -consentVersion 0`: the scene and the real handoff.
- `-MercGallery YES`, then **First Light**: the scene alone, fading at the end.
- `-FirstLight auto` with `-UITests YES -ResetConsent`: decided as a release build decides it, in the UI tests' own storage. This one forgets the stored consent of a debug build.

Add `-MercTimeScale 0.5` for half speed. The decision is logged in debug builds (OSLog, category `firstLight`): which conditions held, and nothing about the student.

Film it with `xcrun simctl io <device> recordVideo` and `simctl launch`, not from a UI test: with the test runner attached the recording of the largest iPhone loses 130 ms stretches. Timed inside the app, the scene itself never lost more than one frame of 60, recorded or not.

On a landscape iPad the planet's edge stays inside the screen, so the sun has something to rise over.
