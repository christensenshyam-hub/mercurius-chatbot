'use strict';

// lib/notation: the one contract for formulas and math (R2 fixes section 6
// item 5; docs/r2-fixes/NOTATION.md).

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { NOTATION_RULE, NOTATION_RULES, normalizeNotation, validateNotation, plainNotation, parseFormula } = require('../lib/notation');
const { strings } = require('./fixtures/notation/strings.json');
const parity = require('./fixtures/notation/parity.json').strings;
const numeric = require('../lib/practice/numeric');

const same = (text) => assert.equal(normalizeNotation(text), text);

describe('the shared strings', () => {
  // 13: pass 2 review added power-product (x^2y^3 used to become x^(2y^3)).
  test('thirteen, covering fractions, exponents, formulas, ions and a derivation', () => {
    assert.equal(strings.length, 13);
    assert.deepEqual([...new Set(strings.map((s) => s.kind))].sort(), ['derivation', 'exponent', 'formula', 'fraction', 'ion']);
    assert.equal(new Set(strings.map((s) => s.id)).size, 13);
  });
  for (const s of strings) {
    test(`${s.id}: raw becomes the contract, and the contract stays put`, () => {
      assert.equal(normalizeNotation(s.raw), s.text);
      assert.equal(normalizeNotation(s.text), s.text);
      assert.equal(validateNotation(s.raw).ok, false);
      assert.deepEqual(validateNotation(s.text), { ok: true, rule: null });
    });
  }
});

// The app's port (ios/Packages/DesignSystem/Sources/Notation) is held to the
// same file. A rule changed here has to change there, with this file remade.
test('parity.json says what normalizeNotation does today', () => {
  assert.ok(parity.length > 150);
  for (const { raw, text } of parity) assert.equal(normalizeNotation(raw), text);
});

describe('normalizeNotation', () => {
  const cases = [
    ['If 5 mol H2 react with 2 mol O2', 'If 5 mol H₂ react with 2 mol O₂'],
    ['Al2(SO4)3 and Ca(OH)2', 'Al₂(SO₄)₃ and Ca(OH)₂'],
    ['CuSO4·5H2O', 'CuSO₄·5H₂O'],
    ['CO2-rich and non-CO2 air', 'CO₂-rich and non-CO₂ air'],
    ['SO42-, OH- and Fe3+', 'SO₄²⁻, OH⁻ and Fe³⁺'],
    ['Fe^{3+} + e^- → Fe^{2+}', 'Fe³⁺ + e⁻ → Fe²⁺'],
    ['H<sub>2</sub>O, x<sup>2</sup>, H~2~O', 'H₂O, x², H₂O'],
    ['H_2O and C_6H_{12}O_6', 'H₂O and C₆H₁₂O₆'],
    ['x^2+3', 'x²+3'],
    ['e^(-2x) and x^(1/2) and x^2.5', 'e⁻²ˣ and x^(1/2) and x^(2.5)'],
    ['2^3^2', '2^(3^2)'],
    ['x^2y^3', 'x²y³'],
    ['3x^2y^2 + 5', '3x²y² + 5'],
    ['a^2b^2 = (ab)^2', 'a²b² = (ab)²'],
    ['(2x^3y^2)^2', '(2x³y²)²'],
    ['5x^3y^2z', '5x³y²z'],
    ['2^3x^2', '2³x²'],
    ['x^y^z', 'x^(y^z)'],
    ['H2 = 5 mol and O2 = 2 mol', 'H₂ = 5 mol and O₂ = 2 mol'],
    ['N2+ 3H2 -> 2NH3', 'N₂+ 3H₂ → 2NH₃'],
    ['an F- ion in the acid', 'an F⁻ ion in the acid'],
    ['90^\\circ', '90°'],
    ['v_0 = 5, log_2(8) = 3', 'v₀ = 5, log₂(8) = 3'],
    ['\\(\\Delta T = 5\\)', 'ΔT = 5'],
    ['\\begin{aligned} 2x &= 6 \\\\ x &= 3 \\end{aligned}', '2x = 6\n\nx = 3'],
    ['5 <= x and y != 3', '5 ≤ x and y ≠ 3'],
    ['4 * (3 + 2) = 20', '4 × (3 + 2) = 20'],
    ['x = -5', 'x = −5'],
  ];
  for (const [from, to] of cases) test(`${from} → ${to}`, () => assert.equal(normalizeNotation(from), to));

  test('LaTeX that JSON.parse half ate ("\\frac" → form feed + "rac")', () => {
    assert.equal(normalizeNotation(JSON.parse('"x = \\frac{1}{2} \\times 4"')), 'x = 1/2 × 4');
  });

  test('is stable: a second pass changes nothing, and what it returns is valid', () => {
    for (const [from] of cases) {
      const once = normalizeNotation(from);
      assert.equal(normalizeNotation(once), once);
      assert.deepEqual(validateNotation(once), { ok: true, rule: null }, once);
    }
  });

  test('anything but a string comes back as it was', () => {
    for (const v of [null, undefined, 7, '']) assert.equal(normalizeNotation(v), v);
  });
});

describe('a normalized expression keeps its value', () => {
  // Digits, letters, + - * / ^ and brackets, with "2x" as a product.
  const evaluate = (text, at) => {
    const t = plainNotation(text).replace(/\s+/g, '');
    let i = 0;
    const sum = () => { let v = product(); while (t[i] === '+' || t[i] === '-') { const op = t[i]; i += 1; const r = product(); v = op === '+' ? v + r : v - r; } return v; };
    const product = () => {
      let v = power();
      while (i < t.length && !/[+\-)]/.test(t[i])) { const op = t[i]; if ('*/'.includes(op)) i += 1; const r = power(); v = op === '/' ? v / r : v * r; }
      return v;
    };
    const power = () => { const b = atom(); if (t[i] !== '^') return b; i += 1; return b ** power(); };
    const atom = () => {
      if (t[i] === '-') { i += 1; return -power(); }
      if (t[i] === '(') { i += 1; const v = sum(); assert.equal(t[i], ')'); i += 1; return v; }
      const n = /^\d+(?:\.\d+)?/.exec(t.slice(i));
      if (n) { i += n[0].length; return Number(n[0]); }
      assert.ok(t[i] in at, `${text}: ${t[i]}`);
      i += 1;
      return at[t[i - 1]];
    };
    const v = sum();
    assert.equal(i, t.length, text);
    return v;
  };
  test('at sample points', () => {
    for (const e of ['x^2y^3', '3x^2y^2 + 5', '(a*b)^2 - a^2b^2', '(2x^3y^2)^2', '5x^3y^2z', '2^3x^2', '2^3^2', 'x^y^z', '\\frac{x + 1}{2y}', '2x^{-2}y', '(x^2 - 4y)/(3z^2)', '4 * (x + 2)^3']) {
      const raw = e.replace('\\frac{x + 1}{2y}', '(x+1)/(2y)').replace(/\^\{(-?\d+)\}/g, '^($1)');
      for (const at of [{ x: 2, y: 3, z: 1.5, a: 2, b: 5 }, { x: 1.25, y: 0.5, z: 2, a: 3, b: 0.2 }]) {
        const [want, got] = [evaluate(raw, at), evaluate(normalizeNotation(e), at)];
        assert.ok(Math.abs(want - got) <= 1e-9 * Math.max(1, Math.abs(want)), `${e} → ${normalizeNotation(e)}: ${want} vs ${got}`);
      }
    }
  });
});

describe('what it leaves alone', () => {
  for (const text of [
    'A B2B company, room A1, level B2, a PS5, vitamin B12 and K2.',
    'H1N1 spread after COP26. USB3 and HTTP/2 are standards.',
    'C4 plants fix carbon differently.',
    'The O2- ion',
    'P1V1 = P2V2 for a gas of N atoms',
    'C1V1 = C2V2 gives the molarity',
    'N1 and N2 count the atoms',
    'The F1 and F2 generation, down to the atoms',
    'I2 = 0.5 A of moving electrons',
    'An SN2 reaction and an SN1 reaction',
    'The I2C bus moves electrons',
    'She got an F- on the acid quiz',
    'An F- grade on the acid quiz',
    'An H2 heading goes under the title.',
    'It costs $5 and $10, or $5-$10, or US$5/US$6.',
    'echo $HOME/$PATH',
    'C++, C#, i++ and Disney+. She got a C+ and a B-.',
    'Ages 13 to 17, pages 3-5, 5 - 10 minutes.',
    'a snake_case_name and user_id',
    '3 *really* big reasons',
    '^_^ and a footnote [^1]',
    'pick C:\\times\\file',
  ]) test(text, () => { same(text); assert.equal(validateNotation(text).ok, true); });

  test('code, URLs, addresses and source tags', () => {
    same('Type `x^2 -> H2O` or see https://example.org/H2O_x^2');
    same('```python\nx = y ** 2  # H2O -> x^2\n```');
    same('```\nunclosed H2O x^2');
    same('mail h2o_x2@example.org');
    same('[SOURCE: Water H2O — https://example.org]');
    same('[the page](https://example.org/x^2)');
    assert.equal(normalizeNotation('`H2O` is H2O'), '`H2O` is H₂O');
  });

  test('a quiz block keeps its lines', () => same('[Q]\nx = 3\nx = 4\n[/Q]'));
});

describe('validateNotation', () => {
  for (const [text, rule] of [
    ['$x$', 'latex'],
    ['\\begin{pmatrix}1 & 2\\end{pmatrix}', 'latex'],
    ['x<sup>2</sup>', 'html_script'],
    ['x^2', 'caret'],
    ['v_0', 'ascii_subscript'],
    ['H2O', 'ascii_formula'],
    ['OH-', 'ascii_charge'],
    ['A -> B', 'ascii_arrow'],
    ['2*3', 'ascii_operator'],
    ['x = 5 - 3', 'ascii_minus'],
    ['2x = 6\nx = 3', 'step_lines'],
  ]) {
    test(`${JSON.stringify(text)} breaks ${rule}`, () => {
      assert.deepEqual(validateNotation(text), { ok: false, rule });
      assert.ok(NOTATION_RULES.includes(rule));
    });
  }
  test('the prompt sentence follows its own rule, apart from what it forbids', () => {
    const shown = NOTATION_RULE.replace(/Never write LaTeX[^.]*\./, '');
    assert.deepEqual(validateNotation(shown), { ok: true, rule: null });
  });
});

describe('plainNotation and parseFormula', () => {
  test('ASCII for code', () => {
    assert.equal(plainNotation('SO₄²⁻ → 3 × 4 − 1'), 'SO4^2- -> 3 * 4 - 1');
    assert.equal(plainNotation('√(x + 1) ≤ 10⁻³'), 'sqrt(x + 1) <= 10^-3');
  });
  test('practice grading reads a unit in the contract', () => {
    const key = { value: 6, unit: normalizeNotation('mol H2O') };
    assert.equal(key.unit, 'mol H₂O');
    for (const typed of ['6 mol H2O', '6 mol H₂O', '6']) assert.equal(numeric.compare(numeric.parse(typed), key).correct, true);
  });
  test('atoms', () => {
    assert.deepEqual(parseFormula('Al2(SO4)3'), { Al: 2, S: 3, O: 12 });
    assert.deepEqual(parseFormula('C₆H₁₂O₆'), { C: 6, H: 12, O: 6 });
    for (const bad of ['', 'Xy2', 'A1', 'H02', '(OH', 'water']) assert.equal(parseFormula(bad), null);
  });
});

test('long hostile input stays quick', () => {
  const inputs = ['1*', 'a_', 'H2', '(H2', 'x^(', '\\frac{', '\\begin{aligned}', '$x ', '`a', '1 - ', 'a.', ' '].map((s) => s.repeat(Math.floor(19000 / s.length)));
  for (const text of inputs) {
    const t0 = performance.now();
    normalizeNotation(text);
    const ms = performance.now() - t0;
    assert.ok(ms < 2000, `${JSON.stringify(text.slice(0, 12))}… took ${Math.round(ms)} ms`);
  }
});
