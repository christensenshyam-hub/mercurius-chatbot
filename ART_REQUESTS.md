# Art requests for Merc

Poses the motion system (`docs/r2-fixes/MOTION.md`) wants and can't make from the layers Merc already has. Each has a fallback in the app now, so nothing is blocked. Merc is drawn in `ios/Packages/DesignSystem/Sources/Merc.swift` in a 160×180 art box: new art should match that box, his gradients and his feet line (y 177).

| # | Pose | Used by | What to draw | What plays now |
|---|---|---|---|---|
| 1 | **Hands behind his back** | Commit-first prompt | Standing straight, both arms going behind the toga, elbows showing a little on each side, chin slightly up, friendly closed-mouth smile. Calm, not smug | His arms stay at rest at his sides, with a slow rock on his heels and his eyes on the student. Turned in behind the toga, the right arm layer is left as a stub at the shoulder, so that isn't used |
| 2 | **Sitting on an edge, looking away** | The Perch | Sitting on a flat line with his legs hanging over it, body turned three quarters away, looking off to one side, relaxed. Needs a sit line in the art so he can be placed on a card's edge | He stands on the card's top edge, leans 3 degrees, and his eyes slide away from the card |
| 3 | **A raised wave** | Fly-in | One arm up beside the helmet, open hand, small smile; ideally two frames of the hand | The arm layer's own small wave, low at his side. The arm has no hand, and lifted higher it comes away from the toga |
| 4 | **Pointing or offering** | Special delivery, Head tilt, Side by side | One arm out to the side at chest height, open palm, toward the thing beside him. Both directions, or safe to mirror | The arm swings out 22 degrees and his eyes go that way |
| 5 | **Flying** | The Dash, Special delivery, Laurel flight, Loop | Leaning into it, legs trailing, wings swept back, side view or three quarters | The standing figure, tilted up to 9 degrees, wings spread |
| 6 | **Head and shoulders over an edge** | Special delivery, below the fold | Both hands holding the edge, eyes over it | The standing figure, cropped at the chest |
| 7 | **Puzzled, looking up** | Tangled scroll | One eyebrow up, mouth to one side, a hand near his chin | The thinking face, a 5 degree tilt and eyes up at the knot |
| 8 | **Quietly pleased** | "Well done" under Reduce Motion, end of Laurel flight | Open eyes, a small real smile. The only happy face now has its eyes shut and mouth wide open, which is a lot for a still picture | The happy face |
| 9 | **The lens** in his hand | Checking | Holding the gold lens up to one eye | The lens is drawn over the numbers, apart from him, and his eyes follow it |

Since then `MercRig` has arms with a hand, legs and wings, and the iPhone's handoffs (`MercActing`, `HandoffLeaver`) have a pose for **3** the raised wave, **4** pointing, both sides safe, and **5** flying, one arm first and the legs behind. They are made from the same layers, still seen from the front. The moves in the table above still play what the last column says; giving them these poses would change the Mac too, so it is a decision of its own. 1, 2, 6, 7, 8 and 9 are open.

Separate layers (wings, each arm with a hand, eyes, brows, mouth) are more useful than flat pictures: every move above is timed in code.
