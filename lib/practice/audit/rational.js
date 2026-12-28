'use strict';

/**
 * Spec R2 fixes, pass 2 ("compute first"): exact fractions on BigInt for the
 * numeric audit. No floats anywhere in the arithmetic, and nothing here (or in
 * this folder) runs text as code: a number is READ from its digits.
 *
 *   R.parse('0.50' | '3/4' | '6.022e23' | '-1,200') → a fraction, or null
 *   add/sub/mul/div/neg/abs/cmp                     → exact
 *   R.show(r)      → what we print: exact when short, else 4 significant figures
 *   R.key(r)       → "n/d", the exact value as a string (goes in the trace)
 */

const MAX_DIGITS = 40;
const MAX_EXP = 40;

const gcd = (a, b) => { while (b) [a, b] = [b, a % b]; return a < 0n ? -a : a; };

/** n/d in lowest terms with d > 0. */
function make(n, d = 1n) {
  if (d === 0n) throw new RangeError('division by zero');
  if (d < 0n) { n = -n; d = -d; }
  const g = gcd(n, d) || 1n;
  return Object.freeze({ n: n / g, d: d / g });
}
const int = (k) => make(BigInt(k));
const ZERO = int(0);
const ONE = int(1);

const add = (a, b) => make(a.n * b.d + b.n * a.d, a.d * b.d);
const neg = (a) => make(-a.n, a.d);
const sub = (a, b) => add(a, neg(b));
const mul = (a, b) => make(a.n * b.n, a.d * b.d);
const div = (a, b) => make(a.n * b.d, a.d * b.n);
const abs = (a) => (a.n < 0n ? neg(a) : a);
const cmp = (a, b) => { const x = a.n * b.d - b.n * a.d; return x < 0n ? -1 : x > 0n ? 1 : 0; };
const eq = (a, b) => a.n === b.n && a.d === b.d;
const isZero = (a) => a.n === 0n;
const isInt = (a) => a.d === 1n;
const pow10 = (k) => (k >= 0 ? make(10n ** BigInt(k)) : make(1n, 10n ** BigInt(-k)));

const DECIMAL_RE = /^([+-]?)(\d{1,3}(?:,\d{3})+|\d+)?(?:\.(\d+))?(?:e([+-]?\d{1,2}))?$/i;

/** One written decimal → { value, ulp, sf }: its exact value, the size of its
 *  last written place, and its significant figures. Null when unreadable. */
function readDecimal(text) {
  const m = DECIMAL_RE.exec(String(text).trim());
  if (!m || (m[2] === undefined && m[3] === undefined)) return null;
  const whole = (m[2] || '').replace(/,/g, '');
  const frac = m[3] || '';
  const exp = m[4] ? Number(m[4]) : 0;
  if (whole.length + frac.length > MAX_DIGITS || Math.abs(exp) > MAX_EXP) return null;
  const digits = BigInt(whole + frac);
  const ulp = pow10(exp - frac.length);
  const value = mul(make(m[1] === '-' ? -digits : digits), ulp);
  return { value, ulp, sf: (whole + frac).replace(/^0+/, '').length };
}

function parse(text) {
  const t = String(text ?? '').replace(/[−–]/g, '-').trim();
  if (t.length > 60) return null;
  const f = /^([^/]+)\/([^/]+)$/.exec(t);
  if (!f) { const r = readDecimal(t); return r && r.value; }
  const [a, b] = [readDecimal(f[1]), readDecimal(f[2])];
  return a && b && !isZero(b.value) ? div(a.value, b.value) : null;
}

const key = (r) => `${r.n}/${r.d}`;
const fromKey = (k) => { const [n, d] = String(k).split('/'); return make(BigInt(n), BigInt(d)); };

/** Decimal places needed to write r exactly, or -1 when it never ends. */
function exactPlaces(r) {
  let { d } = r;
  let [twos, fives] = [0, 0];
  while (d % 2n === 0n) { d /= 2n; twos++; }
  while (d % 5n === 0n) { d /= 5n; fives++; }
  return d === 1n ? Math.max(twos, fives) : -1;
}

/** r with `places` decimals, rounded half away from zero. */
function toFixed(r, places) {
  const a = abs(r);
  const scale = 10n ** BigInt(places);
  const q = (2n * a.n * scale + a.d) / (2n * a.d);
  const s = q.toString().padStart(places + 1, '0');
  const body = places ? `${s.slice(0, -places)}.${s.slice(-places)}` : s;
  return `${r.n < 0n && q !== 0n ? '-' : ''}${body}`;
}

/** The power of ten of r's first significant digit. */
function magnitude(r) {
  const a = abs(r);
  let e = a.n.toString().length - a.d.toString().length;
  while (cmp(a, pow10(e)) < 0) e--;
  while (cmp(a, pow10(e + 1)) >= 0) e++;
  return e;
}

const group = (s) => s.replace(/^(-?\d+)/, (w) => (w.replace('-', '').length > 4 ? w.replace(/\B(?=(\d{3})+$)/g, ',') : w));

/** Rounded to `sf` significant figures, scientific outside 0.001 to 999,999.
 *  Never rounds an integer part away ("12,346", not "12,350"): a reader can't
 *  tell whether a trailing zero was measured. */
function toSig(r, sf = 4) {
  if (isZero(r)) return '0';
  let e = magnitude(r);
  let mant = toFixed(div(r, pow10(e)), sf - 1);
  if (/^-?10/.test(mant)) { e++; mant = toFixed(div(r, pow10(e)), sf - 1); }
  if (e >= 6 || e < -3) return `${mant} × 10^${e}`;
  if (e >= sf - 1) return group(toFixed(r, 0));
  return toFixed(r, sf - 1 - e);
}

/** How we print a value: exact when that is short, else 4 significant figures. */
function show(r, { money = false } = {}) {
  if (money) return isInt(r) ? group(toFixed(r, 0)) : group(toFixed(r, 2));
  const places = exactPlaces(r);
  if (places >= 0 && cmp(abs(r), pow10(6)) < 0) {
    const s = toFixed(r, places);
    if (places === 0 || s.replace(/^-?0*\.?0*/, '').replace('.', '').length <= 4) return group(s);
  }
  return toSig(r, 4);
}

const toNumber = (r) => Number(toSig(r, 15).replace(/,/g, '').replace(' × 10^', 'e'));

module.exports = {
  make, int, ZERO, ONE, add, sub, mul, div, neg, abs, cmp, eq, isZero, isInt, pow10,
  parse, readDecimal, key, fromKey, exactPlaces, toFixed, toSig, show, toNumber,
};
