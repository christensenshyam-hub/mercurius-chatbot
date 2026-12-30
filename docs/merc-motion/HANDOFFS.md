# The handoffs: how the five act

A handoff is the scene where one host brings in another (the plan is `docs/white-ui/PLAN.md`, Phase 3). It is iPhone and white only. This page is about the figures: what they can do, and where a scene can take hold of them. When each scene plays, its script and its timing are in `DesignSystem/Sources/Handoff` (`HandoffPolicy`, `HandoffScript`, `Scenes/`).

## Who does what

- **The pose** is how someone holds themselves: arms, legs, face, cape, hair. `CastPose` for four of them, `MercRig` for Merc.
- **The scene** is where they are, how tall, how turned and how squashed as a whole, how visible, and their shadow. Neither a pose nor `MercActing` changes those.

So a landing is the scene's fall and squash with the pose's `land` in it.

## The joints of `CastPose`

All rest at 0 (`held` at 1), and there they draw exactly what was drawn before: `CastArtUnchangedTests` holds that to pictures from before the change. `CastPose.mix` takes in every one.

| Field | From, to | What it does |
|---|---|---|
| `crouch` | 0, 1 | knees give, soles stay |
| `land` | 0, 1 | the deep one: feet apart, the free arm out. Mars's is the deepest |
| `air` | -1, 1 | -1 going up, cape and hair drawn out below; 1 coming down, they billow. Feet hang |
| `reach` | -1, 1 | the free hand wound up, then thrown |
| `point` | 0, 1 | the free arm out to the side |
| `step` | -1, 1 | walking: one foot, then the other. Swing it with a sine; let it end at 0 |
| `held` | 0, 1 | Luna's star over her palm; 0 when it has been thrown |
| `glint` | 0, 1 | Mina's lens glints; Mars's shield swells by a fifth and glints |

The older ones go on as they were: `open` for the mouth (`CastActing.mouth(t)` for the middle of a line), `gesture`, `lookX`, `lookY`, `tilt`, `lean`, `hop`, `squash`, `sway`, `hair`, `bob`, `joy`.

## Merc: `MercActing`

Each beat is a function of `t`, the scene's clock, which only drives what never stops (breath, wing beats, the mouth). Go from one to the next with `MercRig.mix`.

`stand`, `dropIn`, `land`, `wave`: what he does when he arrives. As the one who leaves he moves as everyone does, in `Scenes/HandoffLeaver.swift` (to Mars, Luna and back to Merc) and `Scenes/ToMina.swift`. On any rig: `.talking(t, amount, open:)`, `.looking(x, y)`, `.beating(t, from:, by:)`, `.blinking(amount)`.

## Where a hand or a prop is

- Merc: `rig.handAnchor(right:)`, in his art box.
- The others: `CastAnchor.hand(member, pose)` and `.prop(member, pose)` (Mars's shield, Mina's lens, Luna's star, Sol's middle), with `.propRadius`. The box is a square as tall as they are, soles at (0.5, 1); `CastAnchor.place(_:soles:height:)` puts the point on the page.

They count every joint of the pose, so ask with the pose of this frame. `CastAnchorTests` looks for the hand, the shield's rim and the star in the drawing itself. Mars's hand is on his hip, behind his tunic, until a joint brings it out.

## On white, and on a flood

- `CastPen.cast(_:height:pose:glow:isOnWhite:)` draws any of the four, whole-body joints included. `isOnWhite: true` makes the pale stars round Luna and Sol a deeper gold; on a page of white they were lost. No `glow` there.
- `CastRim` is a thin light edge round the whole figure. On a flood of their own colour Luna's arms are the sky's blue and Merc's are his violet, and their hands looked cut off. The scene draws it by itself: `HandoffFrame.setApart()` gives a figure as much `rim` as there is colour behind it, and `HandoffPaint` draws it. Off the flood there is none.

## Leaping, speaking, leaving

- `HandoffLeap` keeps every head on the page: the arc is only as high as the room under the bars allows. Use it for any new leap.
- Nobody touches words that can be read. The line is whole for at least 0.4 seconds, then it goes, and only then does the body wind up. `HandoffHostTests` measures both, so a new line may need a later `quiet` or a quicker `step`.

## To see it

`-MercGallery YES -HandoffScene mars` (or `luna`, `merc`, `mina`, `sol`), with `-HandoffFrom`, `-HandoffKind full|short|still`, `-HandoffTime 2.9` for one moment, `-HandoffPlay YES` to run it.

## If you change the art

1. A new joint rests at the value that draws today's picture, and goes into `mix`.
2. `swift test --filter "CastArtUnchanged|CastAnchorTests|MercActingTests|CastSceneTests"` in `ios/Packages`. If a kept picture differs, the art is wrong, not the picture.
3. Look at it large, on white and on the flood, at many moments: a joint that fits at both ends can still come apart on the way.
