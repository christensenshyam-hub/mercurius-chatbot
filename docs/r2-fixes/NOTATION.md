# One notation for formulas and math

Spec section 6 item 5. Code: `lib/notation.js`. Shared strings: `tests/fixtures/notation/strings.json`.

## The contract

Plain Unicode text. The characters carry the formatting.

| Thing | Write | Never |
|---|---|---|
| Formula | `H₂O`, `C₆H₁₂O₆`, `Ca(OH)₂`, `CuSO₄·5H₂O` | `H2O`, `H_2O`, `H<sub>2</sub>O` |
| Ion | `Na⁺`, `Cl⁻`, `Ca²⁺`, `SO₄²⁻` | `Na+`, `SO4^2-` |
| Exponent | `x²`, `10⁻³`, `m/s²`, `aᵐ⁺ⁿ` | `x^2`, `x**2` |
| Exponent with no superscript character | `x^(1/2)` | `x^{1/2}` |
| Subscript | `v₀`, `x₁`, `log₂(8)`; a letter with no subscript character stays `v_f` | `v_0` |
| Fraction | `3/4`, `(x + 1)/(2x)` | `\frac{…}{…}` |
| Root | `√x`, `√(x + 1)` | `sqrt(x + 1)`, `\sqrt{…}` |
| Signs | `× · ÷ − ± ≤ ≥ ≠ ≈ → ⇌` | `*`, `<=`, `!=`, `->`, `<->` |
| Derivation | one step per line, a blank line between steps | steps on neighbouring lines |

No LaTeX and no dollar signs around math.

## Why this one

The app has no math renderer. Chat replies go through MarkdownUI; cards, choices, practice questions and explanations go through `InlineMarkdown.attributed` (Foundation's inline Markdown); History previews are plain text. Markdown has no subscript or superscript, so:

- LaTeX shows its source on every surface.
- `H2O` drawn as a subscript would need the same custom renderer in five places, inside MarkdownUI too, and the spec leaves a math library out.
- `H~2~O` is a strikethrough in the chat's Markdown.
- `2*3*4` loses its stars and turns italic.
- Unicode text looks the same in every one of them, and copies and pastes as itself.

So the one renderer is the text view each surface already has, and nothing has to be held back while a reply streams: there is no math span to close.

Fonts, read from the font files' character tables on this Mac: the system font has every digit and sign above. It lacks `ˣ ᵗ ᵏ ᵐ ᵢ ⇌`, which come from a fallback font. Lexend lacks `₊ ₋ ⁺ ⁻ → ⇌` and the letters, and Atkinson Hyperlegible has no subscripts, so a reply in those faces mixes fonts inside a formula. Pass 4 moves tutor text to the system Body style, which removes that.

A single line break inside a chat paragraph is drawn as a space (MarkdownUI's default, and the app does not change it), while cards and practice keep it. The blank line between steps is what makes a derivation look the same in both.

## Using it

```js
const { NOTATION_RULE, normalizeNotation, validateNotation, plainNotation } = require('./lib/notation');
```

- **Prompts.** Put `NOTATION_RULE` in the static part of every prompt that writes text a student reads: answer, card, step two, practice item, feedback, explanation. The practice prompt's line "Write math as x^2, sqrt(x), 3/4" contradicts it and has to go.
- **Structured fields.** After `JSON.parse`, run `normalizeNotation` on each field a student reads (question, options, hint, explanation, unit), then validate. Never run it on raw JSON or on `answer_expression`.
- **Validation.** `validateNotation(text)` gives `{ ok, rule }`. After normalizing, only LaTeX it can't turn into text (a matrix, an unknown command) or a text over 20,000 characters still fails: treat that as a failed check and regenerate.
- **Order.** Normalize before comparing options for duplicates, so `H2O` and `H₂O` count as the same.
- **Code that reads numbers.** Use `plainNotation(text)` first: `SO₄²⁻` becomes `SO4^2-`, `×` becomes `*`. `lib/practice/numeric.js` already reads Unicode scripts, so a unit like `mol H₂O` grades as before.
- **What the student typed.** The app draws it in the same notation too: the student's bubble, and the chat's title in History, which quotes it. Only the drawing changes. The saved text, the text sent to the server and Copy stay as typed.
- **In the app** (`NotationText`). A finished text goes through `display` on every surface, chat bubbles included. While a reply streams, each line is put in the contract when it ends, judged by the lines before it. The line being written turns only closed LaTeX and multiplication stars (Markdown would take them for emphasis). When the reply ends the whole is judged once, so an uncommon formula written before the first chemistry word may settle then. A stray `\(` is given up at the end of its line; `$$`, `\[` and `\begin` after a blank line or 12 lines.
- **Streamed answers.** The prompt rule covers the stream. To correct slips, normalize the finished text before it is saved. Text already on screen would then differ from the saved text, so decide this with the app side.
- **Guide-me-first and shipped clients.** Their prompts are pinned byte for byte (decision D3), so leave them out.

## What it leaves alone

Code (fenced or inline), URLs, email addresses, Windows paths, `[SOURCE: …]` tags, `[Q]` blocks' line breaks, money (`$5 and $10`), and words that only look like formulas: B2B, A1, PS5, B12, H1N1, COP26, C4, SN2, I2C, and the grade F-.

A formula outside the list of common ones is changed only when the text is about chemistry. A lone element with a number (`C4`, `K2`) is never changed. A hyphen becomes a minus sign only on a line with an equation in it.

## Known limits

- `O2-` and `S2-` are ambiguous without a caret and stay as written, also in "the O2- ion".
- A number that counts states, traps or generations is left alone: `P2V2` beside `P1V1`, `N2` beside `N1`, `I2 = 0.5 A`. Nitrogen written in the same text as an `N1` therefore keeps its plain `N2`.
- Unlabelled variables such as `x1` stay as written; only `x_1` becomes `x₁`.
- Unfenced program code can have its operators changed (`x <= 5` becomes `x ≤ 5`). Fenced and inline code is safe.
- How VoiceOver reads `SO₄²⁻` has not been checked. The app may want a spoken form for formulas.

## Rule names

`latex`, `html_script`, `ascii_charge`, `caret`, `ascii_subscript`, `ascii_formula`, `ascii_arrow`, `ascii_operator`, `ascii_minus`, `step_lines`, `too_long`.
