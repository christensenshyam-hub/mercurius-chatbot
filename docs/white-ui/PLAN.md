# White UI: the plan (Phase 0)

For the founder and for the engineers who build it. The design is `PROMPT.md` and `SPEC.md` in the kit (`~/Downloads/white-ui-kit`). `CLAUDE.md` wins on builds, tests and generated files. `mercurius-spec-r2.md` wins on behaviour.

**Status.** Phases 1 to 7 are done, on this branch only. The founder said yes to Phase 3 on 2026-12-28, and to the rest that night. What is left is the founder's: see "Only the founder can do" under Phase 7. The plan itself was made by reading. "Before" photos of the main iPhone screens are in `shots/before/`, taken from a build of the base code. Daily Debate's old look is in `shots/debate-rounds-night.jpg` and `shots/debate-score-night.jpg`. Contrast numbers were worked out from the hex values with the WCAG formula. "Guess" marks what needs a simulator to confirm. Line numbers are from commit `e88af178` and will drift as work lands.

**Short names.** `DS` = `ios/Packages/DesignSystem/Sources`. `CF`, `AF`, `CU`, `DD`, `EF`, `SF`, `ST`, `LP`, `LI`, `AR` = the `Sources` folders of ChatFeature, AppFeature, CurriculumFeature, DailyDebateFeature, EngagementFeature, SettingsFeature, StudyFeature, LessonPlayer, LessonInteractives and Arcade. HC = Increase Contrast.

Contents: [1 Base](#1-base-branch) · [2 Decisions](#2-decisions) · [3 Phases](#3-phases) · [4 Dark views](#4-every-view-that-assumes-a-dark-background) · [5 Risks](#5-risks) · [6 Not as drawn](#6-what-cannot-work-as-drawn) · [7 Snapshots](#7-snapshots-the-founder-must-re-record) · [8 Questions](#8-questions)

## 1. Base branch

- Base: `feat/luna-themes-daily-debate` at `e88af178` (2026-12-28). Work branch: `feat/white-ui`, in `~/Developer/merc-white`.
- Why: it is the newest branch. It is the only one that has Spec R2, the Arcade, all five characters (Merc, Mina, Mars, Sol, Luna) and Daily Debate together.
- It already contains `origin/main` (`89cfbd7c`). Checked with git.
- Luna is built, in `DS/Cast/LunaArt.swift`. The `LunaKit` folder is not needed.
- The base is pushed but not merged. If it changes in review, merge it into this branch between phases, not in the middle of one.

## 2. Decisions

Engineers can rely on these. Those marked (Q) are also in section 8. Build the recommended answer until the founder says otherwise.

### 2.1 How the look is chosen

1. **One switch.** `DS/BrandAppearance.swift` gets `enum BrandLook { case white, night }` and `static let iPhoneLook: BrandLook = .white`. A platform-neutral function returns the look for a platform, so macOS tests can check it. The Mac is always `.night`.
2. **How the founder uses it.**
   - From Xcode: add the launch argument `-BrandLook night` to the scheme. DEBUG builds only.
   - From Terminal: `xcrun simctl launch booted com.mayoailiteracy.mercurius.native -BrandLook night`.
   - For a whole build, or a build on a phone: set `iPhoneLook = .night` and build.
   - The look is read once, at launch. Close and reopen the app after a change.
3. **What the switch cannot change at launch.** The launch screen colour and the plist style are fixed when the app is built. With `-BrandLook night` the first moment is white, then the app turns dark. Some system screens may stay light (guess). For an exact old build, change three things: the constant, and in `ios/project.yml` set `UIUserInterfaceStyle` to Dark and put `UIColorName: LaunchBackground` back.
4. **Colours follow a trait.** Add `BrandLookTrait` beside `BrandThemeTrait` (`DS/BrandTheme.swift:91`). Its default is the switch. A view can ask for `.brandLook(.night)`, so night scenes keep their own light text. On the Mac this does nothing.
5. **Layouts branch at run time.** Shared views keep their present body, because the Mac needs it. The new body goes inside `#if os(iOS)` and runs only when the look is white. So one switch brings back old layouts as well as old colours. When the founder is happy, one commit can delete the old iPhone paths.

### 2.2 Where the colours live

1. **New file `DS/White/WhitePalette.swift`.** It has no `#if os(iOS)`, because package tests run on the Mac. It holds each value as normal and HC, for five hosts keyed by `CastMember`.
2. **Do not touch `NightPalette` or `NightTheme`.** They have light values, but `NightContrastTests` pins those for the Mac.
3. **`BrandTheme` keeps three cases** (merc, luna, mars). Mac tests draw one column per case (`BrandThemeContrastTests:234`, `:267`), and `:184` pins Mina and Sol to Merc's theme. Mina and Sol get a small iPhone-only trait instead, `.brandHelper(.mina)` or `.brandHelper(.sol)`. Only the white table reads it.
4. **`BrandColor` keeps its names.** Only the iPhone branch of `DS/Color+Brand.swift` changes. New tokens return today's exact colour on the Mac and in the night look.

### 2.3 Token table, iPhone and iPad

White surfaces and text, for every host:

| Token | Used for | Normal | HC | Mac and night look |
|---|---|---|---|---|
| `background`, `surface` | Page and cards | `FFFFFF` | `FFFFFF` | as today |
| `surfaceElevated` | Quiet fill: tracks, chips, code blocks, empty tiles | `F1F1F4` | `E4E4EA` | as today |
| `text` | Main text | `000000` | `000000` | as today |
| `textSecondary` | Second text | `555555` | `333333` | as today |
| `label` (new) | Labels, on white only | `666666` | `333333` | `textSecondary` |
| `placeholder` | Example text in a field | `6B6B6B` | `444444` | as today |
| `border` | Hairline on cards that are not controls | `E0E0E0` (black 12% on white, drawn opaque) | `8F8F8F` | as today |
| `accentLight`, `spark` | Old gradient, glow and small-mark colours | the host's `accent` | same | as today |
| `userBubbleTop`, `userBubbleBottom` | The student's bubble | the host's `accentSoft` | same | as today |
| `controlEdge` (new) | Fields, answer rows, white buttons, empty debate tiles | `8F8F8F` | `555555` | `border` |
| `userBubbleText` | The student's words | `000000` | `000000` | white |
| `successText`, `success` | Correct: text, icon, button | `127A43` | `0A552D` | as today |
| `successSoft` (new) | Correct panel | `DDF5E6` | `DDF5E6` | today's green tint |
| `errorText` | Error text | `B91C1C` | `911A1A` | as today |
| `error` | Error fill and stroke | `DC2626` | `B91C1C` | as today |
| `errorSoft` (new) | Error panel | `FDECEC` | `FDECEC` | today's red tint |
| `rewardInk` (new) | Streak and XP icons and counts | `8A5200` | `633A00` | flame and gold as today |

Host colours:

| Token | Merc | Mars | Luna | Mina | Sol |
|---|---|---|---|---|---|
| `accentText` | `6D3BE8` | `CF1F43` | `4F63CC` | `067A74` | `8A5200` |
| `accentText` HC | `4F22BD` | `94102B` | `324294` | `04534D` | `633A00` |
| `accent` (button) | same as text | same | same | same | `FFC83D`, edge `8A5200` |
| `accentDark` (pressed) | `4F22BD` | `A3122F` | `36479F` | `04554F` | `F0B52A` |
| `accentDark` (pressed) HC | `3B1894` | `7D0C23` | `28367C` | `033F3B` | `F0B52A` |
| `onAccent` (new) | white | white | white | white | `2E1C00` |
| `accentSoft` (new), and the student's bubble | `F1ECFE` | `FDECEE` | `EDF1FF` | `E3F6F3` | `FFF3D1` |
| Text on white | 6.10 | 5.34 | 5.26 | 5.19 | 6.39 |
| Text on own soft fill | 5.28 | 4.68 | 4.67 | 4.63 | 5.78 |
| Text on quiet fill | 5.41 | 4.74 | 4.67 | 4.61 | 5.67 |

Notes:

- **HC values differ from the kit for Mars, Luna, Mina, success and error (Q1).** Our tests need 7:1 under HC. On the kit's own HC quiet fill, the kit's values give Mars 6.18, Luna 6.48, Mina 6.86, success 6.58 and error 6.56. The values above give 7.0 to 7.1.
- **`errorSoft`, `rewardInk` and the pressed HC colours are ours.** The kit does not list them.
- **`border` is opaque on purpose.** `BrandContrastTests` and `NightOnlyAppearanceTests` treat every token as opaque. The second one drops alpha, so black at 12% would read as solid black there.
- **Margins are small.** Never put opacity on text that sits on a soft fill. Never put one host's accent on another host's soft fill: Mina's teal on Merc's violet fill is 4.49:1.
- **Sol's `accent` is a button fill only.** Yellow is 1.55:1 on white, so his strokes, selected edges, focus rings, icons and `spark` use `accentText`.
- **Floods under HC are one flat colour,** the gradient's edge. White on it is 11.18 (Merc), 7.68 (Mars), 14.65 (Luna) and 8.39 (Mina); Sol's brown is 7.81. On the gradient itself, white reaches 7:1 only past 92% of the radius for Mars and 87% for Mina.
- **Arcade game names need HC values too.** The kit's are 4.80 to 5.79:1 on their own backgrounds. That is fine normally, but under 7:1. Darker values that reach 7.08 to 7.14, in the kit's order: `764600`, `095A57`, `853213`, `31489B`, `095B40`, `74420F`, `8B2157`, `5B32A2`.
- **Tints made with `accent.opacity(x)` go away on white.** Use helpers `accentWash(x)`, `successWash(x)` and `errorWash(x)`. On white they give the solid soft fill. On the Mac and in the night look they give today's drawing.
- **Gradients go flat on white**, apart from floods, night cards and share pictures. Add a fixed `BrandGradient.art` with the old stops for the lesson share picture.
- **Unchanged:** `mercViolet` `7C3AED`, and Daily Debate's green, yellow and gray tiles. On white the tiles always show their dark edge, because the fills alone are 2.28, 1.83 and 3.19:1.

### 2.4 Shapes and type

- `8F8F8F` is 3.23:1 on white but only 2.80 to 2.92:1 on soft and quiet fills. So fields and other controls sit on white.
- Main button: pill, 50 to 52 tall, scale 0.96 when pressed, with no press scale under Reduce Motion. Disabled is quiet fill with `555555` text (6.61:1), not a 50% fade.
- Sizes come from text styles with a cap, not fixed points. The kit's sizes describe the default text size. `largerText()` (Home, Study, Progress, Settings) raises text on top of that.
- System font, default design, on every restyled iPhone screen. Certificates and share pictures keep their own fonts.
- No new shadows, except a soft oval under a standing mascot and one under a game card. `brandShadow` stays off on iPhone.
- All text is held to 4.5:1. We do not use the 3:1 allowance for large text, except for big flood titles.

### 2.5 Behaviour

- **Every control stays**, also when a picture leaves it out. That covers History, New chat, More, the report flag, the AI label, camera, "I'm not sure" and "More help".
- **Mode sheet:** rows are exactly `ModeSelectorView.offered` (Q3). The line under each name is wording the app already has.
- **Handoffs only run between hosts.** Moving between Answer first and Guide me first plays none (Q5).
- **Crisis, under-13, age gate, consent, privacy and report screens** change colour only. No handoff, celebration or game shows after a crisis line. A chat with a crisis line drops to the plain layout, in Merc's colours.
- **Safety screens also keep their button shapes.** The kit allows them "the white colors only", so the crisis, age, consent, privacy, under-13 and report screens do not get the pill.
- **Outputs stay as they are** (Q9): the two share pictures, certificates, notification art, widgets and the Live Activity.
- **The Mac proof has three parts:** a test with today's literal values, a source comparison with the conditions resolved for macOS, and before and after photos. The mechanical swaps in Phase 1 change source lines the Mac also compiles, so the comparison will list them. Check each one by hand: the new token must return the same colour on the Mac.

## 3. Phases

### Every phase

Order: change, build, test, look at the result beside the kit's picture, fix, commit locally. No push, merge, pull request or deploy.

1. `swift test --no-parallel` in `ios/Packages`.
2. `ios/scripts/ci-compat-lint.py`. CI's older Swift is slow on large `#expect` lines, so keep test tables small.
3. `xcodegen generate`, then the iPhone build and simulator tests, without `ViewSnapshotTests`.
4. The Mac build and the Mac source comparison.
5. `npm test`, to prove nothing on the server or website moved. If `ModeDescription.swift`, `ChatMode.swift`, `Curriculum.swift` or `TokenizerInteractive.swift` changed, also run `build-home.mjs --check` and `build-tokenizer.mjs --check`.
6. Screenshots go to `docs/white-ui/shots/`, one per kit picture where one can exist.

House rules: at most two simulators at once. Never kill a process you did not start. The Mac had 36 GB free when this was written, so delete your own build folder after each phase. Use the mock relay (`-StubRelay`), never real model calls. Never record snapshots. Change a UI test in the same commit as its screen, and list each changed check, old and new.

### Before Phase 1: safety nets

Do these on the base code, before any look changes.

- [x] New `DesignSystem/Tests/MacTokensUnchangedTests.swift` (macOS only). Literal copies of every token the Mac draws today, dark and HC, in three themes. Include `HelpColor`, the Mac type sizes and the tile colours.
- [x] New `DailyDebateFeature/Tests/MacFaceOffColoursTests.swift`. Today's `FaceOff` values.
- [x] New pixel tests for the two share pictures and the certificate. Each compares with a hash or sample made from the base.
- [x] A macOS mode for `ios/scripts/ios-source-diff.py` (`--mac`). Do not use `ios-unchanged-check.sh` as proof: its baseline is old.
- [x] Mac photos with `ios/scripts/mac-copy-snapshots.sh`, which works on a copy and leaves the founder's app alone. Taken twice on the base, to learn which differences are only motion or the date. The set to compare with them is Phase 7's.
- [x] "Before" photos of the main iPhone screens, in the dark look (`shots/before/`). Daily Debate still to do.

### Phase 1. White foundation

**Built.** All eight steps. Different from the text below:

- **Launch:** no `UIColorName` and no new colour in the catalogue. In the Light style the system draws white by itself, so the Mac's asset file is untouched.
- **Two more shared parts, in `DS/White/`:** `.brandPrompts` (alerts and dialogs in the page's text colour) and `.brandSwitch` (a switch whose track has a 3:1 edge when it is off). Use them for every new alert and switch.

**Order**

1. `WhitePalette` and `WhiteContrastTests`, green before anything uses them.
2. Switch, look trait and helper trait, with `iPhoneLook = .night`. The app must look the same.
3. Point the iPhone branch of `Color+Brand` at both tables. Add the new tokens and wash helpers.
4. The mechanical swaps below. The app must still look the same.
5. Pin the dark islands: Daily Debate, the Arcade, First Light's sky, night cards, and any sheet they open.
6. Buttons and type for the white look.
7. `project.yml`, `xcodegen generate`.
8. Set `iPhoneLook = .white`. Update the tests in the same commit.

**Files**

| File | Change |
|---|---|
| `DS/White/WhitePalette.swift` (new) | Section 2.3, plus the five flood gradients |
| `DS/BrandAppearance.swift` | Switch and scheme (`:20`). `tint` stays `accentText` |
| `DS/BrandTheme.swift` | `BrandLookTrait`, `.brandLook`, helper trait. The three cases stay |
| `DS/Color+Brand.swift` | iPhone branch, new tokens. Split `userBubbleText` (`:119`) |
| `DS/BrandTypography.swift`, `BrandFont+Rounded.swift` | Display and title styles. Rounded becomes default on white |
| `DS/BrandButton.swift`, `DuoButton.swift`, `EarnedRow.swift` | Pill, `onAccent`, new disabled look |
| `DS/RewardTokens.swift`, `PracticeGameButton.swift`, `DebateTileTokens.swift` | `rewardInk`; empty tile edge (`:114`) |
| `DS/MercMascot.swift`, `MercMotion/MercHero.swift` | Glow becomes a floor shadow. This one place covers every glow in section 4. The Merc drawing itself stays, because the Live Activity uses it |
| `DS/Cast/CastMember.swift`, `CastView.swift` | `nameColor` for text on white. Keep `tint` |
| `FirstLight/FirstLightView.swift` | Pin night inside. `NightSkyCard` needs no edit: it is a set of fixed dark colours, not a view |
| `ios/project.yml` | `UIUserInterfaceStyle: Light` (`:117`). No launch colour (`:110`) |
| `ios/Mercurius/Resources/Info.plist` | Written by xcodegen only. Expect two changed lines |
| `ios/Mercurius/App/MercuriusApp.swift` | Set the window's style from the switch too, so alerts and the keyboard match |
| `AF/RootView.swift` | `:73` and `:184` read the old stored choice. Use `BrandAppearance` |
| `AR/ArcadeScreen.swift`, `DD/DailyDebateView.swift` | `.brandLook(.night)` until Phases 5 and 6. Daily Debate also needs `.preferredColorScheme(.dark)`: it has none today, so its status bar, bar title and keyboard would turn light. The Arcade has it (`:54`) |
| `CF/LessonShareCard.swift` | `BrandGradient.art` (`:45`), so the shared picture does not change |
| Tokenizer and interactive cards | Pin night inside the card views, so tests that draw a card alone get it too. Fix the shadow and the violet (section 4) |

**Mechanical swaps**

- White on accent becomes `onAccent`: `BrandButton:168`, `DuoButton:140`, `EarnedRow:22`, `CF/ChatInputBar:616`, `CF/CurriculumLessonView:884`, `CF/Tools/QuizView:188`, `CF/Coach/StudyTopicSaving:94`, `CU/CurriculumView:209`, `CU/UnitTestView:441`, `CU/LessonNode:235, 239, 419`, `CU/UnitCheckpointHeader:19-36`.
- `accent`, `success` and `error` with opacity become wash helpers. The list is in section 4.
- Field edges become `controlEdge`.

**Tests**

- New `WhiteContrastTests` (runs on macOS): every text token on every surface it sits on, 4.5:1, and 7:1 under HC. Control edges 3:1. White buttons in both states. Same minimums as `BrandContrastTests:68-71`.
- New `AppFeature/Tests/PhoneLaunchConfigTests`: the plist is Light and names no launch colour, the Mac and widget plists have no style key.
- `NightOnlyAppearanceTests`: run each check for white and again for the night look. The dark numbers stay as the night case. Give the sheet test (`:114`) a coloured pixel to find, or white on white proves nothing.
- `BrandAppearanceTests`, `BrandContrastTests`, `BrandThemeContrastTests`: keep the night checks. "The accent fails as text" is true only on night.
- `NightContrastTests:370`: rename it to say the iPhone's night look shares the Mac's mapping.
- `BrandContrastTests:242-262` checks the selected tab against highlights measured from dark screenshots. Measure the light ones in a simulator and add them. The system draws them, so they cannot be worked out.
- `MercChatMotionUITests:178` looks for white pixels to find Merc's toga. On a white page it always passes. Count his violet pixels instead, and show once that the test can fail.

**Checks:** launch, Ask, Settings, privacy, age gate, crisis, an alert, the share screen and the keyboard. Repeat with HC and with large text. Then a short pass with `-BrandLook night`.

After Phase 1 the app is a mix: white colours on old layouts, with Daily Debate and the Arcade still dark. It is not a build to ship.

### Phase 2. Ask (screens 03, 04, 05, 12, 14)

**Built.** All seven steps. Different from the text below:

- **Pills** (jump, retry, follow-ups) are one shared part, `CF/ThreadChrome.swift` (new).
- **`BlockCards`, `AILabel`, `ExplanationFooter`, `ChatHistoryView` and `ModeDescription` have no edit.** Phase 1's colours were enough there. The lesson cards in `BlockCards` get their layout in Phase 4, History in Phase 6.
- **Reading about a mode from its small button never switches to it,** and "Got it" leads back to the mode sheet.
- **The explanation sheet is as tall as its words,** not half the screen. At the accessibility sizes it is full height.
- **Scrolling to a "Merc asks" card shows the whole card when it fits,** down to "I'm not sure" and "More help" (`CF/AskScrollPolicy.swift`). The night look and the Mac scroll as before.
- **Merc near the top of the list:** where he would be under 44 points tall, his face shows instead (`CF/MercPipeline.swift`, white only).
- **The line under the header** is hidden only on an empty chat that has not been scrolled.
- **The figures keep their present sizes.** Mars and Luna are about 45 points beside a reply; the kit draws about 70. Phase 3 made them larger.
- **UI tests:** edited for the sheet, with one new (`testModeSheetExplainsWithoutSwitching`), but not run on this Mac: its test runner hangs. They need a run in CI. The unit tests in `MercuriusTests` were run inside the app.

**Order**

1. The mode sheet's rows as plain data, with tests: coaching on, coaching off, `identityCopy` off, an open Debate, an open Discussion.
2. The header pill and the sheet.
3. Bubbles, host line, replies, code, tables, links.
4. "Merc asks" card, commit prompt, footers.
5. Composer, photo previews, hint, AI label.
6. Empty states for Merc, Mars and Luna.
7. Errors, retry, offline, limits. Crisis and age-closed chats last, on their own.

**Files**

| File | Change |
|---|---|
| `CF/ModeSheet.swift` (new) | Title "How should this chat go?". Host, name, one line and a checkmark per row, plus a small button that opens the full explanation. Scrolls at large text |
| `CF/ModeSelectorView.swift` | Pill in place of the menu. Keep id `chat.modeMenu` (`:24`), the "Mode: X" label (`:70`), the disabled rule (`:132`) and `offered` (`:57`) |
| `CF/ModeDescriptionSheet.swift` | Restyle. It stays as the explanation. The wording stays |
| `CF/ChatView.swift` | Header (`:657-695`), jump pill, retry, follow-up chips, divider |
| `CF/ChatViewModel.swift` | In a crisis or age-closed thread, use Merc's colours |
| `CF/MessageBubbleView.swift` | Flat soft bubble with black text (`:519-538`). Host name in the host's accent (`:790`). Code on quiet fill (`:399`, `:551`). Keep the report flag and the long-press report |
| `CF/ChatInputBar.swift` | White field, `controlEdge`, solid send button. Keep camera, photo library and limits |
| `CF/EmptyChatView.swift` | No glow and no night lake on white. With coaching on, this is where Home's greeting and next step live |
| `CF/Coach/*`, `BlockCards.swift`, `ReplyMarkdownTheme.swift`, `AILabel.swift`, `ChatInputHint.swift`, `ExplanationFooter.swift`, `AskNextStep.swift` | Restyle. Set link, table and rule colours on iPhone |
| `CF/ChatHistoryView.swift` | Readable now. Full restyle in Phase 6 |
| `DS/MercLimits.swift`, `CrisisResourcesCard.swift` | A visible edge on white. No word changes |
| `AF/AppShellView.swift` | A tapped reminder must also close the mode sheet. Check the "Ask Merc" sheet in the lesson player (`:1355`) |

**Rules**

- The pill is a button, not a menu. The first tap on Debate must close the sheet before the explanation opens. Use one `.sheet(item:)`.
- Each row's VoiceOver label is exactly the mode's name. Tapping the current row closes the sheet.
- With coaching on, an ordinary chat must not show "Debate" in this sheet (`ToolbarAndHistoryUITests`, "Debate is in New chat").
- The "Merc asks" card stays at or under 340 points tall, with 44 point rows (`CardFitsUITests`). Shrink padding before anything else.
- Keep the gap between header menus (`ChatView.swift:700-703`). It works around an iOS 18 fault.

**Tests:** new `ModeSheetTests` and `ChatThemeTests`, and `WhiteAskTests`, `WhiteThreadTests` and `WhiteModeSheetTests` in the app. Then `MercuriusUITests`, `ToolbarAndHistoryUITests`, `CastUITests`, `ReturnUITests`, `CardFitsUITests`.

> **Stop here.** Show the founder Phases 1 and 2 beside the kit's pictures and wait for the OK.

### Phase 3. Mascots and handoffs (screens 06 to 13, 17, 20)

**Built.** All eight steps. How the figures and scenes work is in `docs/merc-motion/HANDOFFS.md`. Different from the text below, or from the kit:

- **Spoken lines stay readable.** The kit takes a line away as its last word lands. Ours is whole for at least 0.4 seconds, and nobody winds up until it has gone. For that the words come a little closer together, and three scenes are longer: Luna's by 0.26 seconds, Mina's by 0.25, Merc's return by 0.1.
- **Leaps are lower**, so no head goes behind the Dynamic Island or off the top.
- **A thin light edge** goes round whoever stands in a flood of their own colour. Without it Merc's, Luna's and Mina's hands disappeared.
- **Skip is in every full scene**, a white pill at the top right. The kit draws none. It stays until the scene leaves, so for its last moment it lies over the page's own buttons.
- **The star that becomes the moon** turns yellow and shrinks into it, so the two are never seen one over the other.
- **Beside a reply** on the white iPhone page Mars and Luna are 68 points tall and Merc 48. The kit has 69 and 35, but under 44 points only his face shows.
- **Words.** Mina's line is Q6's. The title for Merc's return is the mode's own name, "Guide me first" or "Answer first", not "Socratic".
- **Start before the server has answered** shows a small spinner in the button, and the chat opens when the answer is there.
- **Help lines win.** If a crisis reply comes in while a switch waits for the server, the scene ends, the lines show, and the student stays in that chat.
- **Words typed while a switch waits** go along to the new chat. Before, they were deleted.
- These last two changes are for the white iPhone page only. The night look and the Mac still do as before. The same repair there needs the founder's yes.
- **UI tests:** edited, with one new file (`HandoffUITests`). They compile but have not been run on this Mac. They need a run in CI.

**What exists.** The jointed Merc is `DS/MercMotion/MercRig.swift`. First Light already has what we need: one clock, one end, and a pure function that draws any moment. Copy its shape.

**Order**

1. Curves (ease, spring, wobble, keys, blink, talk) with tests.
2. Take the clock and single end out of `FirstLightRun`. `FirstLightTests` must pass unedited.
3. Character poses and anchor points: Merc's hand, Mars's shield, Mina's lens, Luna's star.
4. Merc to Mars, full and short, in the DEBUG gallery only. Get this right first.
5. Connect it to the chat, with every failure case.
6. Luna, and the return to Merc.
7. Mina and Sol in the lesson player.
8. Hand checks, then the documents.

**Files**

| File | Change |
|---|---|
| `DS/Handoff/` (new) | Curves, script and words, policy, stage, frame, scenes, view. It lives in DesignSystem because LessonPlayer may depend on nothing else |
| `DS/FirstLight/FirstLightRun.swift` | Shared clock |
| `DS/MercMotion/MercRig.swift` | A public hand point. Leave `maxStretch` at 0.1 (`:134`). Squash the whole figure from outside |
| `DS/Cast/CastPose.swift`, `MarsArt`, `MinaArt`, `LunaArt`, `SolArt` | New fields whose defaults draw exactly as today. Prove it by comparing pictures |
| `DS/MercMotion/MercGallery.swift` | Handoff section, time scrubber, white page. The forced dark is at `:27` |
| `CF/HandoffController.swift` (new) | One owner for every way in: the mode sheet and New chat |
| `CF/ChatView.swift`, `ModeSelectorView.swift` | Overlay and triggers |
| `CF/ModeDescription.swift` | Seen flags for Mina and Sol, and for Merc if Q4 is yes. Mars and Luna keep today's `debate` and `discussion` keys. The bypass key covers all |
| `CF/ChatViewModel.swift` | Remember the open thread, iPhone only (see below) |
| `LP/Player/LessonPlayerView.swift`, `ActivityViews.swift`, `PlayerCast.swift`, `LessonPlayerModel.swift` | Triggers and seats for Mina and Sol. The seen flags come in from AppFeature |
| `ART_REQUESTS.md`, `docs/merc-motion/CAST.md`, `HANDOFFS.md` (new) | `CAST.md` says one performer at a time and that the cast do not fly. Record the exception |

**Rules**

- The mode request and the scene start together. The scene never holds up the request, the reply or saving.
- If the switch fails, end the scene at once, stay in the old mode, show the app's present alert, and do not mark the scene as seen.
- Put the words from SPEC section 6 in a new file. Do not add them to `ModeDescription.swift`: the website build reads that file.
- Floods start and end on the character. White words sit on the outer part: past about 40% of the radius for Merc and Luna, and past about 54% for Mars and Mina.
- Skip is at the top right, at least 44 points, for the whole full scene. It is the way to start typing at once.
- The short scene covers only the message area. The header and composer stay free.
- Reduce Motion: a 0.2 second crossfade. VoiceOver: no scene, one sentence ("Debate, with Mars"), then focus on the chat's title.
- No new haptics. A test allows only the present ones.

**Reopening after a kill.** The app reopens the thread with the newest `updatedAt` (`SwiftDataChatStore.swift:53`). Switching to an older Debate does not change that date, so today a relaunch can open the old mode. Save the id of the open thread and prefer it. Do not touch `updatedAt`, which would reorder History. Clear the id wherever local data is deleted. If the app is killed before the server agrees to the switch, it reopens in the old mode. That is correct.

**Tests:** new `HandoffTests` (every frame from the time alone, one flood, one end, text contrast where words land) and `HandoffPolicyTests` (crisis, age stop, seen, failed, Reduce Motion, VoiceOver). A new UI test covers Skip and a kill at 1, 4 and 7 seconds. `testFirstModeTapShowsDescriptionSheet` and `CastUITests:81` tap "Got it" today: move them to the handoff, and add a check that the explanation still opens from the mode sheet. `NightCrisisViewTests` also forbids the new type names in crisis files.

### Phase 4. Learn AI (screens 15 to 22)

**Built.** The path, the chat lesson, the complete page, the unit check and the lesson player. The pictures are in `shots/`; `compare-phase4.jpg` sets them beside the kit. Different from the text below, or from the kit:

- **The app's words stay:** "UNIT 01", "2 / 4 lessons", "Nailed it!", "Check answer", "Finish".
- **Path.** Finished stops have a dark violet check. Edges are heavier where something can be tapped. With Increase Contrast the finished line is dark violet too, so it is never paler than the grey one ahead. A tap on START opens the lesson, as a tap on the disc does.
- **Path motion.** It plays once for each track in an app run, and only where the student can see it: under a lesson it waits for the way back. After a lesson the new stop stays a grey lock until the violet line reaches it. Its spring takes 0.45 seconds.
- **The violet circle** grows to the farthest corner from the tapped stop. The lesson is live under it from the first frame. Until it is gone (0.62 seconds) it takes any second tap, so a double tap can't start the lesson.
- **Results are green, not teal**, as SPEC says, and "Not quite" is grey. The last answer row always ends a little above the panel. "Why?" and "Ask Merc" can lie behind the panel until the student scrolls.
- **Sol colours only his hint.** The button under it stays the lesson's own colour, not yellow.
- **The player keeps its x** where the kit has Done. A line shows over the button, and one under the header once the page has scrolled.
- **Lesson complete.** Confetti flies from Merc's feet, once, and only for a lesson finished for the first time. A repeated lesson keeps its ring, at rest, and its game. After help lines there is no ring, confetti or game. The game's card has the game's colour and picture (Phase 5).
- **Very large text.** The complete page pins only its main button, and the others follow the words. The unit check's title scrolls with the page. The Basics practice line stops growing at the second accessibility size, because the box and the lesson need room.
- **The chat lesson and the unit check have no kit picture.** They follow the kit's rules.
- **An old fault is gone:** the path could open with the next stop out of view. This one also changes the night look on iPhone.
- **UI tests** have not been run on this Mac. They need a run in CI.

There are two lesson screens. The chat lesson is what students get today, and the kit has no picture of it. Pictures 16 to 21 show the lesson player, which is off by default and has only two lessons (`u1_l3`, `b1_l1`). Both need the white design. Do the chat lesson with equal care.

**Order:** path, path motion, chat lesson, lesson complete, unit check, player, then Mina and Sol in place.

| File | Change |
|---|---|
| `CU/LessonNode.swift`, `PathConnector.swift`, `LearningPathView.swift` | Kit circles, a curved 9 point line that draws itself once. Keep the states the kit leaves out: available, in progress, unit test, mastered. Keep the straight list at very large text |
| `CU/UnitCheckpointHeader.swift`, `CurriculumView.swift` | Plain unit title. Quiet track switch. Keep the `path.track.*` ids |
| `CU/UnitTestView.swift`, `UnitTestOptionRow.swift` | Kit answer rows. The support page stays calm, with every word kept |
| `CF/CurriculumLessonView.swift`, `MercCoachCard.swift`, `BlockCards.swift` | Header, intro, coach card, key idea, example and quiz cards |
| `CF/LessonCompleteOverlay.swift` | Full white page: ring from the real unit share, confetti once, the game, then every present button. Basics stays calm, with no ring or confetti |
| `LP/Player/*` | Header, letter rows, soft material card, pill button, sliding result panel with a height limit and scrolling |
| `AF/AppShellView.swift` | Violet circle when a lesson opens from the path. A plain fade from a reminder or from Ask |

- "Not quite" becomes a neutral panel: `F1F1F4`, black and `555555`. Keep its icon and words.
- The hint must be readable at once. Sol's scene plays over a hint that is already on the page, and Skip shows it.
- Mina's entrance plays once in `u1_l3`, at `testable-claim`, after the `principle` step. The lesson opens on a Mina step, so nothing plays there.
- Mina also hosts three chat lessons from the start (`u6_l5`, `u7_l2`, `b5_l1`, `ChatView.swift:841`). Give her teal coach card there, with no entrance.
- Open screens 16 to 21 with `-UITests YES -hasSeenOnboarding YES -consentVersion 1 -CurriculumTrack deepDive -EnterShellCurriculum YES -SeedCompleted u1_l1,u1_l2 -LessonPlayer YES -LessonPlayerStubGrade meets -OpenLesson u1_l3`. `-ForceCelebrate` shows the complete page.

**Tests:** `LearningPathLayoutTests`, `LessonCompleteOverlayTests`, `PlayerCopyTests`, `FeedbackChoreographyTests` pass unchanged. Then `LessonPlayerUITests` and `CastUITests`.

### Phase 5. Arcade (screens 23 to 25)

**Built.** The menu, the frame, the eight pictures, the motion between them, and the game's card in lessons. How it works is in `docs/arcade.md`. The pictures are in `shots/` (`arcade-*`); `compare-phase5.jpg` sets them beside the kit. The HTML page is unchanged. Different from the text below, or from the kit:

- **Done is on the menu too**, with Merc to its left. The kit's menu has no way out. Done is 44 points tall with an edge that can be seen.
- **The menu's title is 34 points**, as on the app's other pages, not 40.
- **No "Played" badge.** The app doesn't keep which games were played. A game's best XP of the visit shows there instead.
- **No swipe between games.** A swipe would fight the games' own touches. Back to arcade and a new pick does it.
- **Each picture is cropped for its game**, so no words are cut in half and Bias Buster's robot shows whole.
- **The lesson's card** keeps "Play" before the name, and its arrow.
- **A lesson's game** arrives with the system's slide, not from the card.
- **Edges on the cards** show only with Increase Contrast.
- **Small iPhone:** the line under the game is dropped to give the game the room.
- **Very large text:** the menu is one column, and at the two largest sizes the picture sits above the name.
- **Reduce Motion or VoiceOver:** a plain fade both ways.
- **Sound.** Games opened from the menu have sound at once. A lesson's game is silent until the first tap in it, as before. The menu has no sound buttons; they are on each Pause page.
- **The night look** keeps the page's own menu, on the whole screen.
- **Not checked:** `ArcadeUITests` need a run in CI. VoiceOver by ear, sound, and an iPad on its side need a person.

**One menu, not two.**

- The page's "Back to arcade" button calls `launch(0)`. That sends an `open` event for `arcade`, and only then draws the page's own menu (`controller.js:14-23`).
- The app already receives that event as `.opened(nil)` (`ArcadeSession.swift:35`) and ignores it. We will show the native menu when it arrives after a game.
- To stop the page's menu flashing, extend the small script the app already injects (`ArcadeSession.startScript`). It hides the page when `arcade` opens and shows it again when a game opens. The HTML file does not change.
- The page's own menu plays no music (`score.js:28`), so hiding it is silent. The game's sound buttons stay on each Pause page.
- The page's `pause()` does nothing on its own menu (`controller.js:27`), so a menu that is only hidden with CSS keeps drawing. PROMPT forbids that. Keep the web view, but hide it or take it out of the window while the native menu shows. The page then counts as hidden and should stop (check in a simulator).
- The page turns its sound on only after a tap or key inside it (`browser.js:85, 111`). A game opened from the native menu may be silent until the first tap in the game, as one opened from a lesson is today. Tell the founder.
- Keep one web view for the visit. Change games with the page's public `MercuriusArcade.open(slug)`. A new page per game would reset its count of tries and repeat questions.

**Order:** prove the steps above in a simulator first. If the menu flashes, or the page forgets its sound, fall back to a new page per game and accept repeated questions. Then menu, frame, pictures, opening motion, game cards in lessons.

| File | Change |
|---|---|
| `AR/ArcadeMenuView.swift`, `ArcadeGameFrame.swift` (new) | Menu with two columns, eight cards and a Done button. Frame at 9:16 with the picture on top until the game loads |
| `AR/ArcadeScreen.swift` | Same public init, so its two callers (`AF/AppShellView.swift:357`, `:365`) do not change. The old full screen stays for the night look |
| `AR/ArcadeSession.swift`, `ArcadeWebView.swift` | Current game, show menu, one web view, pause when the menu shows. `start` must follow the current game, for the reload after iOS reclaims the page |
| `AR/ArcadeGame.swift` | Short line, background, name colour, picture |
| `AR/Thumbs/` (new), `ios/Packages/Package.swift:128` | The eight pictures. They cannot go in `Page/`: a test allows only the HTML there |
| `ArchitectureTests/Tests/Fixtures/manifest.json` | Regenerate with `swift package dump-package` |
| `DS/PracticeGameButton.swift` | Optional picture and game colours. Keep id `lesson.practiceGame` |
| `docs/arcade.md` | Describe the native menu |

- Do not change `Mercurius-Arcade.html`, `ios/games/arcade/source/` or `tests/arcade.test.js`.
- `ArcadeUITests:212-234` uses the page's own menu for "Turn music off". Use the Pause page instead. Add a test: lesson, game, Back to arcade, one menu, Done, lesson.
- Add DEBUG `-OpenArcade [slug]`, since no argument opens the Arcade today.

### Phase 6. Everything else (screens 01, 02, 26 to 32)

**Built.** The opening, Home, Daily Debate, Study, practice, Progress, the quiz sheet, Settings, History, certificates and the safety screens. The pictures are in `shots/`: the kit's own numbers, then `debate-*`, `study-*`, `practice-*`, `progress-*`, `quiz-*`, `settings-*`, `history-*`, `certificate*`, `safety-*`, `home-*` and `opening-*`; `compare-phase6.jpg` sets them beside the kit. No words changed. Different from the text below, or from the kit:

- **Opening.** About 1.2 seconds, not the kit's 3.6. "Mercurius AI", with a tip under it; no rays, sparks or hop. Merc is as tall as in the kit (250 points), and less on a phone shorter than the kit's. The violet closes into the Merc of the page that comes next. It doesn't play when the app is only resumed.
- **Home.** No tab bar, no streak chip and no separate lesson title. The greeting, the week's row and the notices stay. A long greeting keeps its lines while it types; the night look has this too.
- **Daily Debate.** Each choice has an edge. The tiles keep the app's check, dash and cross. Start is its own step. Both coaching lines, three ways to share, stats, streak and countdown stay. There is no photo button. The board keeps the topic, with a number in each empty tile instead of "Round 3 of 5". "/100" is darker.
- **A tap on the score page ends its show at once**, on white. Mars still finishes his cheer. The Mac and the night look keep their old timing.
- **When a round lands**, Mars glides to his new place. Its row under "Earlier rounds" comes with the verdict, after the tile has turned.
- **The share picture** is unchanged and still dark.
- **Study.** The review card's buttons are full width. Until the student answers "Save topics for practice?", that card is under the review card, not over it, so the review's buttons are clear of the tab bar. Night keeps the old order. Starter topics are one to a row, with their second line.
- **Practice.** The result is in the page, not a sheet that slides up, and its button is violet.
- **Progress.** No bars. The weekly goal, certificates, badges and reminders stay. Sol's card isn't on the default page.
- **Tabs.** The system's own bar, in the app's colours.
- **Settings.** At the largest text sizes "New chats" puts its value under its name, in full.
- **Small iPhone and iPad** pictures are drawn in windows of those sizes, not taken on devices. So are Home's other states, practice, the quiz and most of Settings and History.
- **Not checked:** VoiceOver by ear, the frame rate on a real phone, iOS 18's tab bar, and the UI tests, which need a run in CI.

**Order:** split Daily Debate's colours, safety screens, launch, tabs, Home, Daily Debate, Study and Progress, then the rest. The opening goes last.

| Area | Files | Notes |
|---|---|---|
| Daily Debate colours | `DD/FaceOffPalette.swift` | First. The Mac and the share picture keep a frozen set. The iPhone gets a white set |
| Daily Debate screens | `DailyDebateView`, `FaceOffPlanes`, `DebatePick`, `DebatePlay`, `DebateTurn`, `DebateBoard`, `DailyDebateResultView`, `DailyDebateStatsView`, `DebateNote`, `DailyDebateReminderCard`, `DailyDebateHomeCard` | Tiles edged on iPhone. A tap on a side only picks it. "Start the debate" starts, because there is one try a day. Keep both coaching lines, three ways to share, stats, streak, countdown and report |
| Safety screens | `AF/OnboardingFlow`, `OnboardingSteps`, `WelcomeStep`, `YourPathStep`, `DS/CrisisSupportView` | Colours, floor shadow and field edges only. Compare every word with the base: zero changes. Do not touch `GateDraftCopy.swift` |
| Launch | `AF/MercLaunchScreen`, `RootView`, `DS/FirstLight/FirstLightScene`, `FirstLightView` | First Light needs a short fade from the white launch screen into its night sky, inside its present length |
| Tabs | `AF/AppShellView:477-513` | Restyle both sets of tabs. Keep every tab, name and order |
| Home | `AF/HomeView` | Coaching off only. All its states, including Basics and notices. The wordmark stays "Mercurius AI" |
| Study and Progress | `ST/Views/*` | Merc on the review card. No percentages, and no bar that reads as one |
| Rewards | `EF/StreakChip`, `StreakHeroView`, `GamifiedTopBar`, `AchievementsGalleryView`, `ProgressCard`, `ProgressNudgeView` | `rewardInk` icons |
| Reminders, certificates | `EF/RemindersSection`, `EF/Certificates/*` | The iPhone sheets only. The certificate itself stays |
| Settings, History | `SF/SettingsView`, `PrivacyChoicesView`, `HowMercuriusTeachesView`, `CF/ChatHistoryView` | White page with a hairline round each group. Privacy words unchanged |
| Opening (01) | `AF/MercLaunchScreen` | Q8 |

**Where Home went.** With coaching on there is no Home (`AppEntryView.swift:176`), as long as the `identityCopy` flag is on too. With that flag off, Home stays:

| Home piece | Where it is now |
|---|---|
| Greeting and next lesson | The empty Ask chat |
| Chat with Merc | The Ask tab |
| Last chat | History |
| Lessons | Learn AI |
| Daily Debate card | No card. An icon in Learn AI's bar, plus the reminder |
| Streak | Study days in Progress |
| Settings | More, in the chat header |

Screens 02 and 26 are therefore built on the real coaching-off Home, which has no tab bar.

**Tests:** `FaceOffTests`, `DailyDebateShareTests`, `GateLayoutTests`, `FirstLightTests`, `DebateTileContrastTests` (add the white pages).

### Phase 7. Check everything

**Done.** Four checkers went over the app: sizes, live use, safety and VoiceOver, then the Mac, the night look and the tests. One engineer checked what they found and fixed it. The rest is listed below.

**Fixed**

- **The help lines in the lesson player** ran off a small screen and off large text, with no margins, on white and at night. They scroll now, with 24 points at the sides. Same words, links, order and button. The other places that show them already scrolled: quiz, Daily Debate, unit test, practice, Study, the Merc asks card, chat, lesson chat and the under-13 stop.
- **A written answer in the lesson player** stays in view over the keyboard. A long one scrolls inside its box.
- **iPad.** Ask, the chat, Study, Progress, Learn AI's bar, the saved lists and the first run stand in one column of 720 points (`WhitePageColumn.swift`). On iPadOS 18 and later Study and Progress draw their heading at the top of that column: the big title stood outside it, and the tab bar covers a small one.
- **Study and Progress** had a grey bar at the top once scrolled. It is white, with a black title.
- **A mascot under a page that fills the screen** is no longer drawn. Nothing waits for him.
- **Largest text:** unit test answers, "See the worked explanation", certificate dates, the limits' icons, the debate's counter and the "Explained" tag have the room they need.
- **VoiceOver:** the message box is one stop, not two. A right answer's result no longer says "selected". Lesson complete says the next lesson once.
- **Reds of our own:** Delete in History and Remove in Saved topics are the darker red (6.47:1).
- **"Not now" and "Read the privacy policy"** are 44 points tall. The words are the same.
- **The opening's Merc** is as tall as in the kit.

**Known exceptions**

- **Delete and Withdraw in a system alert keep Apple's red.** It is 2.34:1 on the alert's grey, and 3.17:1 with Increase Contrast, under the 4.5:1 that PROMPT asks for. The founder chose to keep the system's alert. `WhiteContrastTests` names it with one more that iOS draws by itself: the grey word under a swiped row's round Delete button, 3.44:1. The grey message in a system alert is 4.7:1 with Increase Contrast, under this design's own 7:1. The app can't set either.
- **`33-ending.png` has no page.** It is the last picture of the kit's walkthrough video. Every other kit screen has its picture in `shots/`.
- **The system's switch** is 65 by 30 points, as Apple draws it.
- **"Ask…"** is the box's short prompt at the accessibility sizes, on purpose: the long one is cut to a few letters there.

**Left as it is**

- A slow mode switch in the night look, on the Mac and in the shipped app replaces a chat that shows help lines, and drops typed words. White has the repair. The founder decides about the rest.
- If the server ends a reply early but cleanly, the app keeps what came and says nothing. That is older than this design.
- Mars finishes his cheer after a tap ends the score show.
- On "Your path" the Reminders card can come in a moment after the page.
- In the certificate sheet the keyboard covers the last few points of the name box's edge. The name shows.

**Not checked**

- A real iPhone or iPad, so not the frame rate either: nobody has tested 60 frames a second.
- VoiceOver by ear. The order and the names were read from the accessibility tree.
- The UI tests, the snapshots and the older layout tests written in XCTest. They need a run in CI.
- iOS 18's tab bar, sound, and the camera, which the simulator doesn't have.
- A keyboard on a real 375 by 667 phone. That size was drawn in a window.
- Results and practice in Low Power Mode, on film.

**Only the founder can do**

1. Record the 25 snapshots in section 7, once.
2. Push the branch and let CI run the UI tests.
3. Try it on a real iPhone and iPad, with VoiceOver on for one lesson and one debate.
4. Take new App Store pictures. The ones there are dark.
5. Decide about the two behaviours under "Left as it is" that are older than this design.

The Mac's window photos are done: about 160 pairs, the original against this branch. Only moving characters, the clock and one page fade differ. Phase 7 came after them. What it changed in the Mac's code was read line by line (`ios-source-diff.py --mac`): each change is off on the Mac, or says something only to VoiceOver. No new Mac photos were taken.

What was asked for:

- **Sizes:** iPhone SE, a standard iPhone, a Pro Max, an iPad both ways.
- **Settings:** largest text, VoiceOver order, HC, Reduce Motion, keyboard open, offline, app killed in a handoff.
- **App states:** coaching on and off (`-Coach`), study days on and off, Basics and Deep dive, lesson player on and off, `-BrandLook night`.
- **Safety:** crisis, under-13, pause and report on every host's screen. Compare words, links and ids with the base.
- **Motion:** nothing moves off screen or in the background. Say plainly that 60 frames per second was not tested on a real phone, unless it was.
- **Mac:** repeat the photos and compare. Any difference that is not motion or the date is a bug to fix.
- **Documents:** `docs/APP_STORE_LISTING.md:63`, `docs/ios-night-only/PR.md` (one line at the top), `docs/spec-r2/launch/capture-checklist.md:15`, `ios/README.md`, `ios/docs/APP_STORE.md:15`, a new `PROGRESS.md` entry, `CLAUDE.md` anchors.

## 4. Every view that assumes a dark background

"Phase" is where it is fixed. "1 + 4" means readable in Phase 1 and redesigned in Phase 4.

### App and system

| Where | What | Phase |
|---|---|---|
| `ios/project.yml:110, 117`; the app's `Info.plist` | Navy launch, Dark style | 1 |
| `DS/BrandAppearance.swift:20` | Scheme fixed to dark | 1 |
| `ios/Mercurius/App/MercuriusApp.swift:22`; `AF/RootView.swift:78, 99, 173, 197, 214, 241, 307` | Apply that scheme. They follow the switch with no edit | 1 |
| `AF/RootView.swift:73, 184` | Read the old stored choice | 1 |
| `AF/RootView.swift:378, 694-704` | Launch cover and veil described as navy | 1 + 6 |
| `AF/MercLaunchScreen.swift:43, 96` | Glow, gradient bar | 1 + 6 |
| `DS/FirstLight/FirstLightView.swift:94, 135, 190` | Night-sky words use the page's text colour | 1 |
| `DS/FirstLight/FirstLightView.swift:187`; `FirstLightScene.swift:172-176` | The cover follows the page, so it ends on white. The start needs a fade | 6 |

### Shared parts

| Where | What | Phase |
|---|---|---|
| `DS/Color+Brand.swift:119, 150, 158, 192-194` | White bubble text; bright red and green (3.76 and 2.28:1); iPhone always takes the dark value | 1 |
| `DS/BrandButton.swift:55, 78, 168-186`; `DuoButton.swift:80-142` | White label, 3D plate, half fade when disabled | 1 |
| `DS/EarnedRow.swift:22`; `DS/MercLimits.swift:66` | White icon; card with no edge | 1 + 2 |
| `DS/RewardTokens.swift:13-20, 70-85` | Flame 2.61:1, gold 1.83:1, deep gold 2.95:1; "no shadow because dark" | 1 |
| `DS/PracticeGameButton.swift:42, 67` | Gold icon, faint edge | 1 + 5 |
| `DS/DebateTileTokens.swift:114` | Faint empty tile | 1 |
| `DS/MercMascot.swift:257, 273-282, 446-466`; `MercMotion/MercHero.swift:37` | Glow and badge | 1 |
| `DS/Cast/CastMember.swift:19-27`; `CastView.swift:144, 178, 206-207` | Pale tints as text (1.29 to 2.31:1), faint disc, Sol's glow | 1 + 3 |
| `DS/Cast/LunaArt.swift:61, 125-132`; `SolArt.swift:25-38` | Pale star, hem and specks vanish on white | 3 |
| `DS/Cast/LunaLake.swift` | Night lake that fades into a dark page | 2 |
| `DS/MercMotion/MercGallery.swift:27`; `DS/MercMascot.swift:441` | DEBUG pages pinned dark | 1 + 3 |
| `DS/BrandLogo.swift:71` | Picks the logo by scheme. Follows by itself; check only | 1 |

### Ask

| Where | What | Phase |
|---|---|---|
| `CF/MessageBubbleView.swift:177, 308-312, 349, 399, 479, 519-538, 551, 600, 753, 790` | Gradient bubble, white text, tints, code on the page colour, grey host name | 1 + 2 |
| `CF/ChatView.swift:187, 798-803, 1212, 2036-2039, 2115, 2362-2365` | Divider, icons, rounded lesson title, faint pill and chip edges | 1 + 2 |
| `CF/ChatInputBar.swift:169-177, 263, 490, 510, 538-563, 601-636` | Raised dark field, gradient send, half fade | 1 + 2 |
| `CF/EmptyChatView.swift:90-92, 194-222, 250, 256, 264-291` | Lake, glow, tints as text, chips with no edge | 2 |
| `CF/ModeSelectorView.swift:102-142, 190-227`; `ModeDescriptionSheet.swift:44-167` | Menus; cards the same colour as the page | 2 |
| `CF/Coach/MercAsksCard.swift:231-236, 280-296, 432, 627-633, 702-720, 866` | Tints, faint field, Sol's tint as text (1.29:1) | 1 + 2 |
| `CF/Coach/CommitPromptView.swift:39`; `CoachReplyLabel.swift:34, 51`; `StudyTopicSaving.swift:94` | Faint edge; text colours; bubble text used on a button, which would be black on violet | 1 + 2 |
| `CF/BlockCards.swift:24-35, 68-72, 104-120, 150-180`; `ChatInputHint.swift:40-75` | Accent, green and red tints | 1 + 2 |
| `CF/ReplyMarkdownTheme.swift:44-126`; `ExplanationFooter.swift:53-89` | Quote tint; no link or table colours on iPhone; gold seal | 1 + 2 |
| `CF/ChatHistoryView.swift:118, 200-202, 333-336` | Rows with no edge, chip tint | 2 + 6 |

### Lessons and path

| Where | What | Phase |
|---|---|---|
| `CU/LessonNode.swift:165-241, 410-446`; `PathConnector.swift:22-41` | Gradient circles, white icons, straight line | 1 + 4 |
| `CU/UnitCheckpointHeader.swift:15-52`; `CurriculumView.swift:178-227` | White text on gradients | 1 + 4 |
| `CU/UnitTestView.swift:267-291, 436-455`; `UnitTestOptionRow.swift:116-152` | Field, button, green and red tints | 1 + 4 |
| `CF/CurriculumLessonView.swift:799-936, 1033-1127` | Heavy rounded type, gradient button, shadow | 1 + 4 |
| `CF/LessonCompleteOverlay.swift:111-138, 187, 273, 360, 564` | Dark scrim and raised sheet | 4 |
| `CF/MercCoachCard.swift:79-123`; `BasicsLesson.swift:144` | Glow, tints | 1 + 4 |
| `CF/Tools/QuizView.swift:170-192, 307` | Tints, white text | 1 + 6 |
| `CF/Practice/PracticeItemPanel.swift:180-184, 239-243, 276-279, 326-329, 528`; `PracticeView.swift:41` | Raised rows, tints, faint field | 1 + 6 |
| `CF/Tokenizer/LessonTokenizerCard.swift:113, 267-273` | Night card: a shadow appears in a light scheme; its violet would shift | 1, stays night |
| `LI/Views/Shared/InteractiveCardShell.swift:107`; `Citation/CitationPieces.swift:151-163`; `PageWithASecret/PageWithASecretParts.swift:91-105` | Same | 1, stays night |
| `LP/Player/ActivityViews.swift:544-554, 646-647, 700-732`; `LessonPlayerView.swift:317`; `ShortResponseView.swift:55, 86` | Bright result colours, red "Not quite", tints, faint field | 1 + 4 |

### Arcade, Daily Debate and the rest

| Where | What | Phase |
|---|---|---|
| `AR/ArcadeScreen.swift:10, 54, 66`; `ArcadeWebView.swift:28-61` | Navy page pinned dark. Its Done would be 3.15:1 in the new violet | 1 pin, 5 |
| `DD/FaceOffPalette.swift:9-29, 144, 180-185`; `FaceOffPlanes.swift:171-178` | The whole fixed dark palette, glow and floor | 1 pin, 6 |
| `DD/DailyDebateView.swift:51, 64, 265` | Night page, bar and dots | 1 pin, 6 |
| `DD/DebatePick.swift:293-310`; `DebatePlay.swift:252-264, 372-399`; `DebateTurn.swift:19-23` | White text, field and bubbles. `DebatePick:239` is Mac only and stays | 1 pin, 6 |
| `isEdged: false` at `DD/DailyDebateStatsView.swift:55`, `DebateBoard.swift:193`, `DebateTurn.swift:76, 153` | Tiles with no edge | 1 pin, 6 |
| `DD/DebateNote.swift`, `DailyDebateReminderCard.swift`, `DailyDebateResultView.swift` | Dark palette | 1 pin, 6 |
| `DD/DailyDebateHomeCard.swift:36-39` | Uses the shared tokens, so it turns white with Home. Do not pin it | 1 + 6 |
| `AF/HomeView.swift:284, 335-353, 395` | Glow, raised buttons, gradient ring | 1 + 6 |
| `AF/WelcomeStep.swift:117`; `OnboardingSteps.swift:443, 666, 941, 976` | Glow; faint field and switch edges | 1 + 6, colours only |
| `EF/StreakChip.swift:59, 86`; `StreakHeroView.swift:19`; `GamifiedTopBar.swift:96, 120, 137` | Orange and gold icons | 1 + 6 |
| `EF/AchievementsGalleryView.swift:108-111`; `ProgressNudgeView.swift:43-46`; `Certificates/CertificatesListView.swift:158`; `CertificateReadyCard.swift:101`; `CertificateSheet.swift` name field | Tints, fades, faint edges | 1 + 6 |
| `SF/SettingsView.swift:65-68`; `PrivacyChoicesView.swift:27-35`; `ST/Views/SavedTopicsView.swift:153-157` | White rows on a white page | 6 |

### Cards with no edge

These use `surface` on `background` with no border. On the dark page the two colours differ. On white they are the same, so the card disappears. Give each a hairline or a soft fill. A row the student can tap needs `controlEdge`.

| Where | What | Phase |
|---|---|---|
| `ST/Views/StudyView.swift:389`; `StudyProgressView.swift:179`; `LoopProgressView.swift:256`; `ReviewSections.swift:260` | Topic rows, skill rows, the reviews card | 1 + 6 |
| `CU/UnitTestView.swift:240, 264, 367` | Question, defence and result cards | 1 + 4 |
| `LP/Player/ActivityViews.swift:622, 833` | Hint and material cards | 1 + 4 |
| `CF/EmptyChatView.swift:291`; `CF/ModeDescriptionSheet.swift:149, 167` | Starter prompts, the example and the note | 2 |
| `AF/OnboardingSteps.swift:857, 1037`; `YourPathStep.swift:58` | Gate lists. Edge only | 1 + 6 |
| `EF/RemindersSection.swift:134`; `StreakHeroView.swift:44`; `Certificates/CertificatesListView.swift:176` | Reminder, streak and certificate cards | 1 + 6 |
| `EF/ProgressCard.swift:50`; `RecentCreditsView.swift:26, 35` | Edges at 40 and 60% strength, fainter still on white | 6 |


### Dark on purpose: leave alone

- Everything in `DS/Night/`, every `*/Mac/` folder and `MercuriusMac`.
- `NightSkyCard`, `NightStarField`, the tokenizer card, the interactive lesson cards, First Light's sky.
- `DailyDebateShareCard`, `LessonShareCard`, the certificate, `MercNotificationArt`, the widgets and the Live Activity.
- Previews that name a scheme, and the fade masks at `EmptyChatView:178` and `ChatView:1413`.

## 5. Risks

| Risk | What we do |
|---|---|
| **The Mac changes by accident.** It draws many of the same views | The three-part proof in 2.5. Any difference is a bug |
| **Mac users with the iPad app will see white.** Notes from earlier work say the App Store gave Mac users the iPad app in November. That app is this iPhone and iPad code | Tell the founder before release. Only the `MercuriusMac` app stays dark |
| **Safety screens share colours and buttons** with everything else, so they change even when their files do not | Photograph each one before and after. Compare words, links and ids |
| **A scene plays and the switch fails**, or the opened thread turns out to hold a crisis line | End in the same update. Check the thread first when its id is known |
| **The new chat shows before the old one has faded** | Fade a picture of the old page, held in memory only. Not proven yet |
| **The first full scene covers the composer** for about 7 seconds | Skip, always on screen |
| **Mars's red and the error red look the same** (1.1:1 apart) | In Debate, errors and wrong answers always have an icon and words |
| **Tests that pass and prove nothing** on white | Fix them in the same commit. Show each one can fail |
| **CI skips the snapshot tests**, so green CI says nothing about those pictures | Section 7 |
| **About 20 UI test files skip the first-time explanation.** They will now play the short scene | Allow for 0.9 seconds. One test per host runs without the skip |
| **Sheets take their look from the window**, not from the screen that opened them | A night screen sets the look on its own sheets |
| **Game text gets smaller in the frame**, about 16 points instead of 17, and 13 to 14 on an iPhone SE | On short phones drop the line below and widen the frame. The Pause button must stay 44 points |
| **iPad has no pictures in the kit** | Centred columns. The flood fills the window, and the figure has a size limit |
| **Two looks double the work to check** | The night look gets a short pass each phase. Remove it after the founder's OK |
| **Smoothness on an old phone** is unknown | Drop particles in Low Power Mode. Test on a real phone, which only the founder can do |
| **Flashing.** The Mars scene goes white, bolt, red, white | One flood and no strobe. By reading, that is under three flashes a second. It is not a formal test |

## 6. What cannot work as drawn

| Kit | Why not | Instead |
|---|---|---|
| Hairline round answer rows and white buttons | 1.32:1. PROMPT asks for 3:1 on control edges | `8F8F8F` there. Hairline on plain cards (Q2) |
| HC colours for Mars, Luna, Mina, correct, error | Under 7:1 on the kit's own HC grey | Slightly darker values (Q1) |
| 02, 26: Home with tabs while coaching is on | That app has no Home, and Home has no tabs | Restyle the real Home. Give the empty Ask chat the same look |
| 02: streak on Home; "Mercurius" | Home has no streak chip. The app says "Mercurius AI" | Keep the app's content |
| 01: opening | The system launch screen cannot move | Start after it, inside the present 1.2 second hold (Q8) |
| 03: words fade in one by one | A reply is one block of text, redrawn as it arrives | Leave it out. Text is never held back |
| 03 to 05: "Socratic", new row lines, new placeholders | Not in SPEC section 6 | The app's own names and lines |
| 03, 12, 14: no History, More, AI label or report flag | They are the only way in for some students, or safety notices | Keep all of them |
| 04: result shown only by colour | Colour cannot be the only sign | Keep "Correct", "Your answer" and icons |
| 05: Debate and Discussion in every chat | The written rule and a UI test say New chat starts them when coaching is on | Follow the written rule (Q3) |
| 06 to 11: no Skip button | PROMPT requires it | Top right |
| 06: his line touches his helmet | Longer lines and larger text cover him | Text sits above his wings, and he shrinks. At the largest sizes, a still picture with normal text |
| 08: rays start away from the flood's middle | Looks like a slip | Rays from the character |
| 09, 17: small white words on a flood | The middle colour gives 3.89:1 for Mars and 3.76:1 for Mina | Words on the darker outer part, checked by a test |
| 12: Mars lands "beside the first reply" | A new Debate has no reply yet | He lands in his place in the empty chat |
| One Canvas for a whole scene | Merc is not drawn in a Canvas | Canvas, Merc, Canvas, on one clock. SPEC allows "the existing stage" |
| Kit's stretch, 0.58 to 1.32 | Merc's joints are tested to 10% | Stretch the whole figure from outside |
| 15: white check on light violet | 2.18:1 | Dark violet check, `4F22BD` (4.20:1) |
| 15: missing parts | No track switch, Arcade row, Daily Debate, or other states | Keep them all |
| 16: "Check the source" button | The app has "Check answer" and "Continue" | Mina enters when her step begins |
| 18, 19: a short fixed panel, in teal | Real feedback can be long. SPEC says green | Green, with a height limit and scrolling. In the page at the largest text |
| 20, 21: yellow button on white | 1.55:1 against the page | Dark label, plus an `8A5200` edge |
| 20: the star comes before the hint | The hint must not wait | The hint is there already, under the scene |
| 22: "3 of 4 lessons done", one Continue | Not the app's words. Other buttons exist | The app's words and buttons. The ring uses the real share |
| 24: no way out; "Played" | Students need Done. The app stores no game history | Add Done. No badge |
| 27, 28: a tap starts; a photo button | One try a day. Daily Debate takes no photos | Pick, then "Start the debate". No photo button |
| 29: one coaching line, one Share | The app has two lines and three ways to share | Keep them, with one accent button |
| 32: bars by each result | They read as percentages, which this screen avoids | Word labels and counts |
| 33 | It is the video's last picture, not a screen | Nothing to build. No matching screenshot |
| "Reading fonts a student picks in Settings" | There is no such setting on iPhone today | Nothing to do |
| "Report" sheet | Reporting is a menu and an alert | Colours only |
| One switch for the whole old look | See 2.1, point 3 | A white flash at launch with the argument |

**Wording to look at:** "She checks every source" (Q6).

## 7. Snapshots the founder must re-record

All in `ios/MercuriusTests/Snapshots/ViewSnapshotTests.swift`. There are 25 tests. Record them once, after Phase 4 has the founder's OK. Every one changes in Phase 1, and some change again in Phases 2 and 4. Phase 3 adds none to the list. Phase 4 is built: it changes the two Lesson complete pictures and the three Path pictures again, and adds none. Phase 5 is built: it changes none of them and adds none. Phase 6 is built: it changes the four quiz pictures again and adds none. Phase 7 is done: it changes none of them on an iPhone's size and adds none.

- Logo (3): `testBrandLogoFullLightMode`, `testBrandLogoFullDarkMode`, `testBrandLogoMark`
- Merc (1): `testMercAllStates`
- Lesson complete (2): `testLessonCompleteOverlayWithNext`, `testLessonCompleteOverlayLastLessonDark`
- Empty chat (3): `testEmptyChatViewLight`, `testEmptyChatViewDark`, `testEmptyChatViewAccessibilityXXL`
- Buttons (2): `testBrandButtonPrimary`, `testBrandButtonSecondary`
- Mode selector (2): `testModeSelectorDefault`, `testModeSelectorAtAccessibilityXXL`
- Path (3): `testCurriculumListAtAccessibilityXXL`, `testCurriculumTrackedDeepDive`, `testCurriculumTrackedBasics`. The last two have no picture on disk yet
- Messages (5): `testMessageBubbleUserShort`, `testMessageBubbleUserLong`, `testMessageBubbleAssistantPlain`, `testMessageBubbleAssistantTyping`, `testMessageBubbleAssistantFailed`
- Quiz (4): `testQuizViewLoading`, `testQuizViewLoaded`, `testQuizViewFailedRetryable`, `testQuizViewFailedNonRetryable`

Three pictures have no test any more: `testReportCardViewLoading`, `testReportCardViewLoaded`, `testReportCardViewFailed`. Leave them for the founder to delete.

No snapshot covers Home, Daily Debate, Study, Settings or the age gate. Those rest on the photos in `docs/white-ui/shots/`.

Also only for the founder: a real iPhone and iPad, frame rate on a real phone, and new App Store screenshots.

## 8. Questions

Work goes on with the recommended answer. Each one is small to change later.

| # | Question | Recommended answer | Needed by |
|---|---|---|---|
| Q1 | May Increase Contrast use slightly darker colours than the kit for Mars, Luna, Mina, correct and error? | **Yes.** It keeps the app's 7:1 rule. The normal look does not change | Phase 1 |
| Q2 | May answer rows and white buttons have a grey edge (`8F8F8F`) in place of the pale hairline? | **Yes.** Your 3:1 rule asks for it. It looks a little heavier than the pictures. Plain cards keep the hairline | Phase 1 |
| Q3 | With coaching on, should the mode sheet also list Debate and Discussion? | **No.** Keep today's rule: New chat starts them. The handoff plays from there too | Phase 2 |
| Q4 | The kit writes a full scene for the return to Merc, but leaves him out of the "first time" list. Does he get one? | **Yes, once.** His line and Start button have no other use. *Founder: yes. Built* | Phase 3 |
| Q5 | A handoff needs two hosts. What happens the first time a student picks Guide me first, when Merc is already there? | **Keep today's explanation sheet, in white, once.** No scene. *Built so* | Phase 2 |
| Q6 | "Let's ask Mina. She checks every source." Nobody checks every source, and this app teaches students to notice that. Change it? | **Yes:** "Let's ask Mina. She asks who says so." *Founder: yes. Built* | Phase 3 |
| Q7 | Students who already saw the Debate or Discussion explanation will only ever get the short scene, because you asked for the same store. Is that right? | **Yes.** It follows your instruction. A new flag would show everyone the full scene once. *Built so* | Phase 3 |
| Q8 | Does the violet opening (01) replace the loading screen on every cold start? | **Yes,** inside the same 1.2 seconds, with the tip kept. Not on the first launch, from a link or reminder, or with Reduce Motion or VoiceOver | Phase 6 |
| Q9 | Should the lesson and Daily Debate share pictures stay dark? | **Yes.** They are pictures, not screens, and they match what students have already shared | Phase 1 |
| Q10 | On white, the iPhone's Daily Debate will stop matching the website's dark face-off. You asked for a match before. Is white right? | **Yes.** The kit draws it white. The website and the Mac stay dark | Phase 6 |
| Q11 | With coaching on, Daily Debate has only a small icon in Learn AI. Should Ask get the card? | **Not in this work.** It changes what the app does, not how it looks. Worth its own decision | Phase 6 |
