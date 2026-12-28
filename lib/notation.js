'use strict';

/**
 * lib/notation.js: one way to write formulas and math on every surface
 * (R2 fixes section 6 item 5; docs/r2-fixes/NOTATION.md has the reasons).
 *
 * The contract: plain Unicode text. H₂O, SO₄²⁻, x², 10⁻³, 3/4, (x + 1)/2,
 * √(x + 1), ×, →. No LaTeX, no <sub>, no "^2", no "->". The characters
 * themselves carry the formatting, so chat (MarkdownUI), cards, practice,
 * explanations and History (plain Text) draw the same thing.
 *
 *   NOTATION_RULE            the paragraph every generation prompt includes
 *   normalizeNotation(text)  → text in the contract
 *   validateNotation(text)   → { ok: true, rule: null } | { ok: false, rule }
 *   plainNotation(text)      → ASCII for code that reads numbers and formulas
 *                              ("SO₄²⁻" → "SO4^2-", "3 × 4" → "3 * 4")
 *   parseFormula(formula)    → { element: count } | null
 *
 * Never touched: code (fenced or `inline`), URLs, email addresses, Windows
 * paths, [SOURCE: …] tags, and words that only look like formulas ("B2B",
 * "A1", "PS5", "B12", "H1N1"). When it is not clear that something is a
 * formula it is left alone: a plain "C4" is better than a wrong subscript.
 *
 * Call it on the parsed value of a field, never on raw JSON. Fields code
 * reads (answer_expression) keep their own format and don't go through here.
 */

const NOTATION_RULE = [
  'NOTATION: write formulas and math as plain Unicode text, the same way everywhere.',
  'Chemical formulas use subscript characters (H₂O, C₆H₁₂O₆, Ca(OH)₂).',
  'Ion charges and exponents use superscript characters (Na⁺, SO₄²⁻, x², 10⁻³, m/s²); an exponent with no superscript form goes in parentheses (x^(1/2)).',
  'Fractions use a slash, with parentheses around a sum (3/4, (x + 1)/2).',
  'Use × · ÷ − ± √ ≤ ≥ ≠ ≈ → ⇌ and Greek letters as characters.',
  'Put each step of a derivation on its own line, with a blank line between steps.',
  'Never write LaTeX, dollar signs around math, HTML tags, ^2, _2, * for multiplication, or ->.',
  'A field that code reads keeps the format given for that field.',
].join(' ');

// ── Characters ─────────────────────────────────────────────────────────────
const SUB = Object.freeze({
  0: '₀', 1: '₁', 2: '₂', 3: '₃', 4: '₄', 5: '₅', 6: '₆', 7: '₇', 8: '₈', 9: '₉',
  '+': '₊', '-': '₋', '−': '₋', '(': '₍', ')': '₎',
  a: 'ₐ', e: 'ₑ', i: 'ᵢ', j: 'ⱼ', k: 'ₖ', m: 'ₘ', n: 'ₙ', o: 'ₒ', t: 'ₜ', x: 'ₓ',
});
const SUP = Object.freeze({
  0: '⁰', 1: '¹', 2: '²', 3: '³', 4: '⁴', 5: '⁵', 6: '⁶', 7: '⁷', 8: '⁸', 9: '⁹',
  '+': '⁺', '-': '⁻', '−': '⁻', '(': '⁽', ')': '⁾',
  a: 'ᵃ', b: 'ᵇ', c: 'ᶜ', d: 'ᵈ', e: 'ᵉ', f: 'ᶠ', g: 'ᵍ', h: 'ʰ', i: 'ⁱ', j: 'ʲ', k: 'ᵏ', l: 'ˡ', m: 'ᵐ',
  n: 'ⁿ', o: 'ᵒ', p: 'ᵖ', r: 'ʳ', s: 'ˢ', t: 'ᵗ', u: 'ᵘ', v: 'ᵛ', w: 'ʷ', x: 'ˣ', y: 'ʸ', z: 'ᶻ',
});
const reversed = (map) => Object.freeze(Object.fromEntries(Object.entries(map).filter(([k]) => k !== '−').map(([k, v]) => [v, k])));
const FROM_SUB = reversed(SUB);
const FROM_SUP = reversed(SUP);
const SUB_CHARS = Object.keys(FROM_SUB).join('');
const SUP_CHARS = Object.keys(FROM_SUP).join('');

const mapAll = (s, map) => {
  const out = [...s].map((c) => map[c]);
  return out.length && out.every(Boolean) ? out.join('') : null;
};
const digitsToSub = (s) => s.replace(/\d/g, (d) => SUB[d]);

/** An exponent's text as superscript characters, or "^(…)" when it has none. */
function superscript(raw) {
  let body = raw.trim();
  if (/^\((?:[^()]*)\)$/.test(body)) body = body.slice(1, -1).trim();
  if (!body) return '';
  if (body === '°' || body === '∘') return '°';
  if (body === '′') return '′';
  return mapAll(body.replace(/\s+/g, ''), SUP) || `^(${body})`;
}

function subscript(raw) {
  const body = raw.trim();
  if (!body) return '';
  const mapped = mapAll(body.replace(/\s+/g, ''), SUB);
  if (mapped) return mapped;
  return /^[A-Za-z0-9]+$/.test(body) ? `_${body}` : ` (${body})`;
}

// ── Chemistry ──────────────────────────────────────────────────────────────
const ELEMENTS = new Set(('H He Li Be B C N O F Ne Na Mg Al Si P S Cl Ar K Ca Sc Ti V Cr Mn Fe Co Ni Cu Zn Ga Ge As Se Br Kr '
  + 'Rb Sr Y Zr Nb Mo Tc Ru Rh Pd Ag Cd In Sn Sb Te I Xe Cs Ba La Ce Pr Nd Pm Sm Eu Gd Tb Dy Ho Er Tm Yb Lu Hf Ta W Re '
  + 'Os Ir Pt Au Hg Tl Pb Bi Po At Rn Fr Ra Ac Th Pa U Np Pu').split(' '));

/** Atoms in one formula ("Al2O3", "Ca(OH)₂"), as { element: count }, or null. */
function parseFormula(formula) {
  const src = String(formula || '').replace(/[₀-₉]/g, (c) => FROM_SUB[c]);
  if (!src || src.length > 40) return null;
  let i = 0;
  const group = (depth) => {
    const counts = {};
    while (i < src.length && src[i] !== ')') {
      let part;
      if (src[i] === '(') {
        if (depth > 2) return null;
        i += 1;
        part = group(depth + 1);
        if (!part || src[i] !== ')') return null;
        i += 1;
      } else {
        const two = src.slice(i, i + 2);
        const el = /^[A-Z][a-z]$/.test(two) ? two : src[i];
        if (!ELEMENTS.has(el)) return null;
        i += el.length;
        part = { [el]: 1 };
      }
      const n = /^\d+/.exec(src.slice(i));
      if (n) {
        if (n[0].startsWith('0')) return null;
        i += n[0].length;
      }
      for (const [el, c] of Object.entries(part)) counts[el] = (counts[el] || 0) + c * (n ? Number(n[0]) : 1);
    }
    return Object.keys(counts).length ? counts : null;
  };
  const out = group(0);
  return out && i === src.length ? out : null;
}

// Formulas of a school course, read as formulas wherever they stand.
const KNOWN = new Set(('H2 N2 O2 O3 Cl2 Br2 H2O H2O2 CO2 NO2 N2O N2O4 N2O5 SO2 SO3 NH3 N2H4 CH4 C2H2 C2H4 C2H6 C3H6 C3H8 C4H8 C4H10 '
  + 'C5H12 C6H6 C6H12 C6H14 C7H16 C8H18 CH3OH C2H5OH C6H12O6 C12H22O11 CH2O CH3COOH HC2H3O2 H2SO4 H2SO3 H2CO3 H3PO4 HNO3 HNO2 HClO4 HClO3 H2S '
  + 'NaNO3 Na2CO3 NaHCO3 Na2SO4 Na2O Na3PO4 KNO3 K2CO3 K2SO4 KMnO4 K2Cr2O7 KClO3 K2O CaCO3 CaCl2 CaSO4 Ca(OH)2 CaF2 '
  + 'MgCl2 MgSO4 Mg(OH)2 MgF2 MgCO3 BaCl2 BaSO4 Ba(OH)2 AlCl3 Al2O3 Al(OH)3 Al2(SO4)3 FeCl2 FeCl3 Fe2O3 Fe3O4 FeSO4 '
  + 'CuSO4 CuCl2 Cu2O AgNO3 ZnCl2 ZnSO4 PbO2 PbI2 Pb(NO3)2 MnO2 SiO2 TiO2 SiCl4 CCl4 CHCl3 CH3Cl CF4 BF3 BCl3 PCl3 PCl5 SF6 SF4 XeF4 '
  + 'NH4Cl NH4NO3 (NH4)2SO4 NH4OH LiAlH4 NaBH4 FADH2').split(' '));
const DIATOMIC = new Set(['H2', 'N2', 'O2', 'O3', 'F2', 'Cl2', 'Br2', 'I2', 'S8', 'P4']);
// Parse as elements but are something else on a student's screen.
const NOT_FORMULAS = /^(?:B2[BCGE]|C2[CB]|P2P|O2O|H\d{1,2}N\d{1,2}|PS\d|USB\d?|HW\d|CS\d+|ISO\d+|BIO\d+|COP\d+|NBC\d*|BBC\d*|CBS\d*|CNN\d*|UN\d+|HBO\d*|WIFI\d|PC\d|SAT\d*|IB\d|PB\d|BY\d+|IN\d+|WWI*\d*|CO[0-13-9]\d*|NO1|PIN\d+|OS\d+|IOS\d+|IPV\d|UNO\d*|HP\d+|SN[12]|I2C)$/i;

const CHEMISTRY_RE = new RegExp([
  String.raw`\b(?:mol|moles?|molar(?:ity)?|stoichiomet\w*|react(?:s|ed|ion|ions|ant|ants|ing)?|molecul\w*|atoms?|ions?|ionic|covalent|oxid\w*|reduc(?:ed|tion|ing agent)|compounds?|chem\w*|acids?|acidic|pH|electrolytes?|electrons?|precipitat\w*|potassium|sodium|calcium|combustion|solubility|limiting reagent)\b`,
  '[A-Z][a-z]?[₂-₉]', '[A-Za-z0-9₂-₉][⁺⁻](?![⁰¹²³⁴⁵⁶⁷⁸⁹ⁿˣ])',
].join('|'));

function isFormula(token, { chemistry, charged = false }) {
  const ascii = token.replace(/[₀-₉]/g, (c) => FROM_SUB[c]);
  if (NOT_FORMULAS.test(ascii)) return false;
  const atoms = parseFormula(ascii);
  if (!atoms) return false;
  if (KNOWN.has(ascii)) return true;
  if (!chemistry && !charged) return false;
  const numbers = (ascii.match(/\d+/g) || []).map(Number);
  if (numbers.some((n) => n < 2 || n > 60)) return false;
  return Object.keys(atoms).length > 1 || DIATOMIC.has(ascii) || (charged && ascii === 'Hg2');
}

// Ions written with a bare charge ("Ca2+", "SO42-", "OH-").
const IONS = new Map();
{
  const add = (list, charge, { always = true } = {}) => {
    for (const f of list.split(' ')) IONS.set(f + charge.replace('−', '-'), { text: digitsToSub(f) + [...charge].map((c) => SUP[c]).join(''), always });
  };
  add('Na Li Ag Rb Cs NH4 H3O', '+');
  add('H K Cu', '+', { always: false });
  add('Mg Ca Sr Ba Fe Cu Zn Mn Ni Co Sn Pb Hg Cd', '2+');
  add('Al Fe Cr', '3+');
  add('Cl Br OH NO3 NO2 HCO3 CN MnO4 ClO ClO2 ClO3 ClO4 HSO4 HSO3 H2PO4 CH3COO C2H3O2', '-');
  add('F I', '-', { always: false });
  add('SO4 SO3 CO3 HPO4 CrO4 Cr2O7 S2O3 C2O4', '2-');
  add('PO4 PO3 AsO4', '3-');
}
const ION_RE = new RegExp(`(?<![A-Za-z0-9_])(\\d{0,3})(${[...IONS.keys()].sort((a, b) => b.length - a.length).map((k) => k.replace(/[+]/g, '\\+')).join('|')})(?![A-Za-z0-9+\\->−])`, 'g');

const FORMULA_RE = new RegExp(String.raw`(?<![A-Za-z0-9_$#@.₀-₉])(\d{0,3})((?:[A-Z][a-z]?[\d₀-₉]{0,3}|\((?:[A-Z][a-z]?[\d₀-₉]{0,3}){1,6}\)[\d₀-₉]{0,3}){1,12})(?![A-Za-z0-9_₀-₉])`, 'g');

// ── LaTeX ──────────────────────────────────────────────────────────────────
const LATEX_SYMBOLS = Object.freeze({
  times: '×', cdot: '·', div: '÷', pm: '±', mp: '∓', ast: '×', le: '≤', leq: '≤', leqslant: '≤', ge: '≥', geq: '≥', geqslant: '≥',
  ne: '≠', neq: '≠', approx: '≈', equiv: '≡', sim: '~', propto: '∝', infty: '∞', degree: '°', circ: '°', prime: '′', angle: '∠',
  perp: '⊥', parallel: '∥', cong: '≅', therefore: '∴', because: '∵', in: '∈', cup: '∪', cap: '∩', subset: '⊂', emptyset: '∅',
  to: '→', rightarrow: '→', longrightarrow: '→', leftarrow: '←', Rightarrow: '⇒', implies: '⇒', iff: '⇔', leftrightarrow: '↔',
  rightleftharpoons: '⇌', leftrightharpoons: '⇌', uparrow: '↑', downarrow: '↓',
  sum: 'Σ', prod: '∏', int: '∫', partial: '∂', nabla: '∇', ldots: '…', cdots: '…', dots: '…', bullet: '•',
  alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', epsilon: 'ε', varepsilon: 'ε', zeta: 'ζ', eta: 'η', theta: 'θ', iota: 'ι', kappa: 'κ',
  lambda: 'λ', mu: 'μ', nu: 'ν', xi: 'ξ', pi: 'π', rho: 'ρ', sigma: 'σ', tau: 'τ', phi: 'φ', varphi: 'φ', chi: 'χ', psi: 'ψ', omega: 'ω',
  Gamma: 'Γ', Delta: 'Δ', Theta: 'Θ', Lambda: 'Λ', Xi: 'Ξ', Pi: 'Π', Sigma: 'Σ', Phi: 'Φ', Psi: 'Ψ', Omega: 'Ω',
});
const LATEX_WORDS = 'sin|cos|tan|sec|csc|cot|arcsin|arccos|arctan|log|ln|exp|lim|max|min|gcd|det|mod';
const SPACED = new Set(['times', 'ast', 'div', 'to', 'rightarrow', 'longrightarrow', 'leftarrow', 'Rightarrow', 'implies', 'iff', 'leftrightarrow',
  'rightleftharpoons', 'leftrightharpoons', 'le', 'leq', 'leqslant', 'ge', 'geq', 'geqslant', 'ne', 'neq', 'approx', 'equiv']);
const SYMBOL_RE = new RegExp(String.raw`([ \t]{0,4})\\(${Object.keys(LATEX_SYMBOLS).sort((a, b) => b.length - a.length).join('|')})(?![A-Za-z])([ \t]{0,4})`, 'g');

const wrapped = (t) => /^\([^()]*\)$/.test(t);
const over = (s) => {
  const t = s.trim();
  return wrapped(t) || !/[\s+\-−=·×÷/]/.test(t.replace(/^[-−]/, '')) ? t : `(${t})`;
};
// "/2a" reads as "/2, times a": only one number or one letter stands alone.
const under = (s) => {
  const t = s.trim();
  return wrapped(t) || /^(?:\d+(?:\.\d+)?|[A-Za-zα-ωΑ-Ω])[⁰¹²³⁴⁵⁶⁷⁸⁹₀-₉]*$/.test(t) || /^[A-Za-z]{2,}$/.test(t) ? t : `(${t})`;
};
const root = (sign, s) => {
  const t = s.trim();
  if (wrapped(t)) return `${sign}${t}`;
  return /^(?:\d+(?:\.\d+)?|[A-Za-zα-ω])$/.test(t) ? `${sign}${t}` : `${sign}(${t})`;
};

/** LaTeX to the contract. Works on a whole text: outside a command it changes nothing. */
function fromLatex(text) {
  let s = text
    // JSON.parse turns an unescaped "\frac" into a form feed + "rac", "\times" into a tab + "imes"…
    .replace(/\f(?=rac\b|rac\{)/g, '\\f')
    .replace(/\t(?=imes\b|ext\{|heta\b)/g, '\\t')
    .replace(/[\b](?=eta\b|egin\{)/g, '\\b')
    .replace(/\r(?=ightarrow\b|ho\b|ightleftharpoons\b)/g, '\\r');
  if (!/[\\$]/.test(s)) return s;
  s = s
    .replace(/\\begin\{(aligned|align\*?|gathered|gather\*?|equation\*?|split)\}([\s\S]*?)\\end\{\1\}/g,
      (_, __, body) => body.replace(/&/g, ' ').split(/\\\\/).map((l) => l.replace(/[ \t]+/g, ' ').trim()).filter(Boolean).join('\n\n'))
    .replace(/\\\[([\s\S]*?)\\\]/g, (_, body) => body.trim())
    .replace(/\\\(([\s\S]*?)\\\)/g, (_, body) => body.trim())
    .replace(/\$\$([^$]+)\$\$/g, (_, body) => stripMathBraces(body.trim()))
    // Pandoc's rule, so money is safe: no space inside the dollars, no digit
    // after them, and something mathematical between them.
    .replace(/(?<![\\$\w])\$(?=\S)([^$\n]{1,200}?)(?<=\S)\$(?![\d$])/g,
      (all, body) => (/[\\^_={}<>+]|^[A-Za-z]$|^\d+[A-Za-z]$|^-?\d+(?:\.\d+)?$/.test(body) ? stripMathBraces(body) : all));
  if (!s.includes('\\')) return s;
  s = s
    .replace(/\\(?:left|right|big|Big|bigg|Bigg|displaystyle|textstyle|limits|nolimits)(?![A-Za-z])[ \t]?/g, '')
    .replace(/\\(?:quad|qquad)(?![A-Za-z])/g, '  ')
    .replace(/\\[,;:! ](?=\S|$)/g, ' ')
    .replace(/\\([%$#&_])/g, '$1');
  // Innermost braces first: each round removes one level.
  for (let round = 0; round < 8; round += 1) {
    const before = s;
    s = s
      .replace(/\\x(?:right|left)arrow(?:\[[^\]]*\])?\{([^{}]*)\}/g, (_, label) => (label.trim() ? ` → (${label.trim()}) ` : ' → '))
      .replace(/\\(?:text|textbf|textit|mathrm|mathbf|mathit|mathsf|operatorname|mbox|ce|boxed)\{([^{}]*)\}/g, '$1')
      .replace(/([\^_])\{([^{}]*)\}/g, (_, kind, body) => (kind === '^' ? superscript(symbols(body)) : subscript(symbols(body))))
      .replace(/\\[dtc]?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}/g, (_, a, b) => `${over(symbols(a))}/${under(symbols(b))}`)
      .replace(/\\[dtc]?frac\s*(\d)\s*(\d)/g, '$1/$2')
      .replace(/\\sqrt\s*\[3\]\s*\{([^{}]*)\}/g, (_, a) => root('∛', symbols(a)))
      .replace(/\\sqrt\s*\[([^\]]*)\]\s*\{([^{}]*)\}/g, (_, n, a) => `(${symbols(a).trim()})^(1/${n.trim()})`)
      .replace(/\\sqrt\s*\{([^{}]*)\}/g, (_, a) => root('√', symbols(a)))
      .replace(/\\sqrt\s*(\d|[a-z](?![a-z]))/g, '√$1');
    if (s === before) break;
  }
  return symbols(s).replace(/\\\\[ \t]*/g, '\n').replace(/(\S) {2,}(?=\S)/g, '$1 ');
}
function symbols(s) {
  return s
    .replace(/\^\s*\\(?:circ|degree)(?![A-Za-z])/g, '°')
    .replace(SYMBOL_RE, (_, before, name, after) => (SPACED.has(name) ? ` ${LATEX_SYMBOLS[name]} ` : `${before}${LATEX_SYMBOLS[name]}${name === 'Delta' ? '' : after}`))
    .replace(new RegExp(String.raw`\\(${LATEX_WORDS})(?![A-Za-z])`, 'g'), '$1');
}
const stripMathBraces = (s) => s.replace(/\{,\}/g, ',').replace(/(?<![\\^_A-Za-z\]}])\{([^{}\\]*)\}/g, '$1');

// ── The rules, in order ────────────────────────────────────────────────────
// Each takes a stretch of ordinary text and returns it in the contract. The
// validator runs the same list: a rule that would change the text has failed.
// A callback that looks around its match reads the string it was handed: `at`
// is an offset into that one, not into the rule's `s`.

const BASE = String.raw`[\p{L}\p{N})\]${SUB_CHARS}${SUP_CHARS.replace(/[a-z]/g, '')}′°|]`;
const CARET_RE = new RegExp(String.raw`(?<=${BASE})\^(\{[^{}]*\}|\([^()\n]{1,40}\)|[+\-−]?\d+\.\d+|[+\-−]?\d+|[+\-−]?[a-pr-z](?![A-Za-z]))`, 'gu');
const ION_CARET_RE = /(?<![A-Za-z0-9_])(\d{0,3})((?:[A-Z][a-z]?[\d₀-₉]{0,3}|\((?:[A-Z][a-z]?[\d₀-₉]{0,3}){1,6}\)[\d₀-₉]{0,3}){1,12}|e)\^(\{\s*\d?\s*[+\-−]\s*\}|\(\s*\d?\s*[+\-−]\s*\)|\d?[+\-−])(?![0-9A-Za-z(])/g;
const SUBSCRIPT_RE = /(?<![A-Za-z0-9_\\])([A-Za-zα-ωΑ-Ω]|\d[a-z]|log)_(\{[^{}]*\}|\d{1,3}(?![A-Za-z0-9_])|[aeijkmnotx](?![A-Za-z0-9_]))/g;
// "H_2O", "C_6H_{12}O_6"
const MARKED_FORMULA_RE = /(?<![A-Za-z_]\d{0,3})(?:[A-Z][a-z]?(?:_\d{1,3}|_\{\d{1,3}\})?){1,12}(?![A-Za-z0-9_{])/g;

const OPERAND = String.raw`(?:\d{1,12}(?:\.\d{1,12})?[a-zA-Zπθ]{0,3}|[a-zA-Zπθ])[⁰¹²³⁴⁵⁶⁷⁸⁹ⁿᵐˣ₀₁₂₃₄₅₆₇₈₉]{0,6}`;
const MINUS_RE = new RegExp(String.raw`(?<=(?:^|[\s(=+×·÷/√])${OPERAND}|\)[⁰¹²³⁴⁵⁶⁷⁸⁹ⁿ]{0,4}) - (?=(?:${OPERAND}(?![A-Za-z'’])|\(|√))`, 'g');
const TIMES_RE = new RegExp(String.raw`(?<=(?:^|[\s(=+−×·÷/√])${OPERAND})( ?)\*\1(?=${OPERAND}(?![A-Za-z*'’]))`, 'g');
const NEGATIVE_RE = /(?<=(?:^|[^<>!=])(?:[=≈≤≥<>×÷/] ?|\())-(?=(?:\d|[a-zπθ](?![A-Za-z])))/g;

const RULES = Object.freeze([
  ['latex', fromLatex],
  ['html_script', (s) => s
    .replace(/<sup>([^<]{1,40})<\/sup>/gi, (_, b) => superscript(b))
    .replace(/<sub>([^<]{1,40})<\/sub>/gi, (_, b) => subscript(b))
    // Pandoc's H~2~O, which the chat's Markdown draws as a strikethrough.
    .replace(/(?<=[A-Za-z)])~(\d{1,3})~/g, (_, d) => digitsToSub(d))],
  ['ascii_charge', (s, ctx) => s
    .replace(ION_CARET_RE, (all, coef, formula, charge) => {
      if (formula !== 'e' && !parseFormula(formula)) return all;
      return `${coef}${digitsToSub(formula)}${superscript(charge.replace(/[{}()\s]/g, ''))}`;
    })
    .replace(ION_RE, (all, coef, ion, at, str) => (ion === 'F-' && isGrade(str, at, all) ? all : IONS.get(ion).always || ctx.chemistry ? coef + IONS.get(ion).text : all))],
  // A tower (2^3^2, x^y^z) keeps its outer exponent in parentheses. Between its
  // carets stands one number or one letter; in x^2y^3 the exponent ends at the 2.
  ['caret', (s) => s.replace(/(?<=[A-Za-z0-9)])\^(\d{1,6}|[A-Za-z])\^(\d{1,6}|[A-Za-z](?![A-Za-z]))/g, '^($1^$2)').replace(CARET_RE, (all, exp) => superscript(exp.replace(/^\{|\}$/g, '')))],
  ['ascii_subscript', (s) => s.replace(MARKED_FORMULA_RE, (all) => {
    const bare = all.replace(/[_{}]/g, '');
    return all.includes('_') && parseFormula(bare) ? digitsToSub(bare) : all;
  }).replace(SUBSCRIPT_RE, (_, base, sub) => base + subscript(sub.replace(/^\{|\}$/g, '')))],
  ['ascii_formula', (s, ctx) => s.replace(FORMULA_RE, (all, coef, token, at) => {
    if (!/\d/.test(token)) return all;
    const after = s.slice(at + all.length, at + all.length + 12);
    // "O2-" could be an oxide or a superoxide: leave it for a person to read.
    if (/^[-−](?![A-Za-z0-9])|^\+(?![A-Za-z0-9\s])|^\+\s+(?:ions?|cations?)\b/.test(after)) return all;
    if (isLabel(s, token, after)) return all;
    if (/^H[1-6]$/.test(token) && /^\s*(?:heading|header|tag|element|title)\b/i.test(after)) return all;
    const charged = /^[⁰¹²³⁴⁵⁶⁷⁸⁹]?[⁺⁻]/.test(after);
    return isFormula(token, { chemistry: ctx.chemistry, charged }) ? coef + digitsToSub(token) : all;
  })],
  ['ascii_arrow', (s, ctx) => {
    let out = s
      .replace(/ ?<[-=]{1,2}> ?/g, (all) => (ctx.chemistry ? ' ⇌ ' : all.replace(/<[-=]{1,2}>/, '↔')))
      .replace(/(?<![-<!])-{1,2}>/g, '→');
    if (ctx.chemistry) out = out.replace(/(?<=[A-Za-z0-9)₀-₉⁺⁻]\s?)=>(?=\s?[A-Z\d])/g, '→');
    return out;
  }],
  ['ascii_operator', (s) => s
    .replace(/(?<=\d) x (?=[\d.])/g, ' × ')
    .replace(/(?<=[\d)])(?<!\*)( ?)\*(?!\*)\1(?=[\d(]|[a-z](?![A-Za-z]))/g, (all, gap, at, str) => (insideEmphasis(str, at) ? all : ' × '))
    .replace(TIMES_RE, (all, gap, at, str) => (insideEmphasis(str, at) ? all : ' × '))
    .replace(/(?<=[\w)\s])<=(?=\s?[\d(\-−a-z])/g, '≤')
    .replace(/(?<=[\w)\s])>=(?=\s?[\d(\-−a-z])/g, '≥')
    .replace(/(?<=[\w)] ?)!=(?= ?[\d(\-−a-z])/g, '≠')
    .replace(/\+\/-/g, '±')
    .replace(/(?<![.\w])sqrt\(([^()\n]{1,60})\)/g, (_, body) => root('√', body))],
  // A hyphen is a minus only in a line with an equation in it: "pages 3-5"
  // and "5 - 10 minutes" keep theirs.
  ['ascii_minus', (s) => s.split('\n').map((line) => (/[=≈≤≥→]/.test(line) ? line.replace(MINUS_RE, ' − ').replace(NEGATIVE_RE, '−') : line)).join('\n')],
  // Two steps on neighbouring lines run together in the chat's Markdown.
  ['step_lines', stepLines],
]);

/** "P2V2" beside "P1V1", "N2" beside "N1", "I2 = 0.5 A": the 2 counts a state,
 *  a trap or a generation, not atoms. "H2 = 5 mol" is still a formula. */
function isLabel(s, token, after) {
  const first = token.replace(/\d+/g, '1');
  if (/^(?:[A-Z][a-z]?1){1,3}$/.test(first) && new RegExp(`(?<![A-Za-z0-9])${first}(?![A-Za-z0-9])`).test(s)) return true;
  // The other half of "P1V1 = P2V2", or of "F1 and F2" inside a longer token.
  if (/^(?:[A-Z][a-z]?\d){2}$/.test(token) && new RegExp(`(?<![A-Za-z0-9])${token.replace(/\d/g, '1')}`).test(s)) return true;
  return /^[A-Z]\d$/.test(token) && /^\s*=\s*[-−]?[\d.]/.test(after) && !/^\s*=\s*[\d.]+\s*(?:mol|moles?|m?M|k?g|m?L|grams?|liters?)\b/.test(after);
}
/** "an F- on the quiz" is a grade; "an F- ion" is fluoride. */
function isGrade(s, at, all) {
  const after = s.slice(at + all.length, at + all.length + 12);
  return !/^\s*(?:ions?|anions?)\b/.test(after) && (/^\s*(?:grade|on|in|for)\b/.test(after) || /\b(?:an|got|gets?|grade)\s$/i.test(s.slice(Math.max(0, at - 8), at)));
}

/** True when `at` sits inside an open *emphasis* on its line. */
function insideEmphasis(s, at) {
  const line = s.slice(Math.max(s.lastIndexOf('\n', at - 1) + 1, at - 300), at).replace(/\*\*/g, '');
  const opened = (line.match(/(?:^|[\s("'])\*(?=[^\s*])/g) || []).length;
  const closed = (line.match(/[^\s*]\*(?=[\s.,;:!?)"']|$)/g) || []).length;
  return opened > closed;
}

function isStep(line) {
  const t = line.trim();
  if (!t || t.length > 90 || !/[=→≈⇌]/.test(t)) return false;
  if (/^(?:[-*+>|#]\s?|\d+[.)]\s|[A-Da-d][.)]\s|```)/.test(t) || t.includes('|')) return false;
  return (t.replace(/\b(?:mol|moles?|grams?|sin|cos|tan|log)\b/g, '').match(/[A-Za-z]{3,}/g) || []).length <= 3;
}
function stepLines(s) {
  if (!s.includes('\n') || /\[(?:Q|CHECK|KEY|EX)\]/.test(s)) return s;
  const lines = s.split('\n');
  const out = [lines[0]];
  for (let i = 1; i < lines.length; i += 1) {
    if (isStep(lines[i - 1]) && isStep(lines[i])) out.push('');
    out.push(lines[i]);
  }
  return out.join('\n');
}

// ── What is never touched ──────────────────────────────────────────────────
const PROTECTED_RE = new RegExp([
  '```[\\s\\S]*?(?:```|$)',
  '~~~[\\s\\S]*?(?:~~~|$)',
  '``[^\\n]*?``',
  '`[^`\\n]*`',
  String.raw`\]\([^)\s]*\)`,
  String.raw`\[SOURCE:[^\]\n]*\]`,
  String.raw`\b(?:https?:\/\/|www\.)[^\s<>]+`,
  String.raw`(?<![\w.+-])[\w.+-]+@[\w-]+\.[\w.-]+`,
  String.raw`\b[A-Za-z]:\\[^\s]*`,
].join('|'), 'g');

/** Runs `fn` over the ordinary text and leaves the protected stretches as they are. */
function mapText(text, fn) {
  let out = '';
  let last = 0;
  for (const m of text.matchAll(PROTECTED_RE)) {
    out += fn(text.slice(last, m.index)) + m[0];
    last = m.index + m[0].length;
  }
  return out + fn(text.slice(last));
}

// Longer than any reply or field; a longer text is returned as it came.
const MAX_CHARS = 20000;
const contextOf = (text) => ({ chemistry: CHEMISTRY_RE.test(text) });

function applyRules(text, onChange = null) {
  let s = text;
  for (const [rule, apply] of RULES) {
    const ctx = contextOf(s);
    const next = mapText(s, (t) => (t ? apply(t, ctx) : t));
    if (next !== s && onChange) onChange(rule);
    s = next;
  }
  return s;
}

/** `text` with its formulas and math in the contract. Anything else is unchanged. */
function normalizeNotation(text) {
  if (typeof text !== 'string' || !text || text.length > MAX_CHARS) return text;
  let s = text;
  // One formula fixed can show the text is chemistry, which settles the next.
  for (let round = 0; round < 4; round += 1) {
    const next = applyRules(s);
    if (next === s) break;
    s = next;
  }
  return s;
}

/**
 * Is `text` in the contract? → { ok: true, rule: null } or { ok: false, rule }
 * with the first rule it breaks: one of NOTATION_RULES.
 */
function validateNotation(text) {
  if (typeof text !== 'string' || !text) return { ok: true, rule: null };
  if (text.length > MAX_CHARS) return { ok: false, rule: 'too_long' };
  let broken = null;
  applyRules(text, (rule) => { broken = broken || rule; });
  if (broken) return { ok: false, rule: broken };
  // LaTeX this file can't turn into text (a matrix, an unknown command).
  let latex = false;
  mapText(text, (t) => { if (/\\[A-Za-z]{2,}|\\[()[\]]/.test(t)) latex = true; return t; });
  return latex ? { ok: false, rule: 'latex' } : { ok: true, rule: null };
}

/** ASCII for code that reads numbers, units and formulas; never shown. */
function plainNotation(text) {
  return String(text ?? '')
    .replace(new RegExp(`[${SUP_CHARS}]+`, 'g'), (run) => `^${[...run].map((c) => FROM_SUP[c]).join('')}`)
    .replace(new RegExp(`[${SUB_CHARS}]`, 'g'), (c) => FROM_SUB[c])
    .replace(/√(\([^()]*\))/g, 'sqrt$1')
    .replace(/√(\d+(?:\.\d+)?|[A-Za-z])/g, 'sqrt($1)')
    .replace(/[×·⋅]/g, '*')
    .replace(/÷/g, '/')
    .replace(/[−–]/g, '-')
    .replace(/[→⟶⇒]/g, '->')
    .replace(/⇌/g, '<->')
    .replace(/≤/g, '<=')
    .replace(/≥/g, '>=')
    .replace(/≠/g, '!=');
}

const NOTATION_RULES = Object.freeze([...RULES.map(([name]) => name), 'too_long']);

module.exports = Object.freeze({ NOTATION_RULE, NOTATION_RULES, normalizeNotation, validateNotation, plainNotation, parseFormula });
