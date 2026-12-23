'use strict';

/**
 * Spec R2 fixes, pass 2: the chemistry the numeric audit needs. Formulas are
 * parsed by the homework guard's parser (lib/homeworkGuard parseFormula: element
 * symbols, counts, brackets); charges, hydrates and state symbols that carry a
 * number are not read, so a problem that needs them is simply not audited.
 *
 * Molar masses: IUPAC abridged standard atomic weights (2021 table, the
 * conventional value where IUPAC gives a range), added up exactly and THEN
 * rounded half-up to two decimals, which is what a school periodic table gives
 * (H2O 18.02, NaCl 58.44, O2 32.00, NH3 17.03). A question that states its own
 * molar mass wins when it is within 1% of ours.
 */

const { parseFormula } = require('../../homeworkGuard');
const R = require('./rational');

const ATOMIC_MASS = Object.freeze({
  H: '1.008', He: '4.0026', Li: '6.94', Be: '9.0122', B: '10.81', C: '12.011', N: '14.007', O: '15.999', F: '18.998', Ne: '20.180',
  Na: '22.990', Mg: '24.305', Al: '26.982', Si: '28.085', P: '30.974', S: '32.06', Cl: '35.45', Ar: '39.95', K: '39.098', Ca: '40.078',
  Sc: '44.956', Ti: '47.867', V: '50.942', Cr: '51.996', Mn: '54.938', Fe: '55.845', Co: '58.933', Ni: '58.693', Cu: '63.546', Zn: '65.38',
  Ga: '69.723', Ge: '72.630', As: '74.922', Se: '78.971', Br: '79.904', Kr: '83.798', Rb: '85.468', Sr: '87.62', Y: '88.906', Zr: '91.224',
  Mo: '95.95', Pd: '106.42', Ag: '107.87', Cd: '112.41', In: '114.82', Sn: '118.71', Sb: '121.76', Te: '127.60', I: '126.90', Xe: '131.29',
  Cs: '132.91', Ba: '137.33', W: '183.84', Pt: '195.08', Au: '196.97', Hg: '200.59', Pb: '207.2', Bi: '208.98', U: '238.03',
});

const AVOGADRO = '6.022e23';

// Names a teacher writes instead of the formula. Longest name first wins.
const NAMES = Object.freeze({
  H2: ['hydrogen'], N2: ['nitrogen'], O2: ['oxygen'], F2: ['fluorine'], Cl2: ['chlorine'], Br2: ['bromine'], I2: ['iodine'], O3: ['ozone'],
  NH3: ['ammonia'], H2O: ['water', 'steam'], H2O2: ['hydrogen peroxide'], CO2: ['carbon dioxide'], CO: ['carbon monoxide'],
  CH4: ['methane'], C2H6: ['ethane'], C3H8: ['propane'], C4H10: ['butane'], C8H18: ['octane'], C2H4: ['ethylene', 'ethene'], C2H2: ['acetylene', 'ethyne'], C6H6: ['benzene'],
  CH3OH: ['methanol'], C2H5OH: ['ethanol'], C2H6O: ['ethanol'], C6H12O6: ['glucose'], C12H22O11: ['sucrose'],
  HCl: ['hydrochloric acid', 'hydrogen chloride'], HBr: ['hydrogen bromide'], HF: ['hydrogen fluoride'], HI: ['hydrogen iodide'], H2S: ['hydrogen sulfide'],
  H2SO4: ['sulfuric acid'], HNO3: ['nitric acid'], H3PO4: ['phosphoric acid'],
  NaCl: ['sodium chloride', 'table salt', 'salt'], NaOH: ['sodium hydroxide'], KOH: ['potassium hydroxide'], KCl: ['potassium chloride'], KClO3: ['potassium chlorate'],
  NaHCO3: ['sodium bicarbonate', 'baking soda'], Na2CO3: ['sodium carbonate'], CaCO3: ['calcium carbonate'], CaO: ['calcium oxide'], CaCl2: ['calcium chloride'], 'Ca(OH)2': ['calcium hydroxide'],
  MgO: ['magnesium oxide'], MgCl2: ['magnesium chloride'], Al2O3: ['aluminum oxide', 'aluminium oxide'], AlCl3: ['aluminum chloride'], Fe2O3: ['iron(iii) oxide', 'iron oxide'], Fe3O4: ['iron oxide'],
  FeS: ['iron(ii) sulfide', 'iron sulfide'], ZnCl2: ['zinc chloride'], CuO: ['copper(ii) oxide', 'copper oxide'], AgCl: ['silver chloride'], AgNO3: ['silver nitrate'], CuSO4: ['copper sulfate', 'copper(ii) sulfate'],
  SO2: ['sulfur dioxide'], SO3: ['sulfur trioxide'], NO: ['nitric oxide', 'nitrogen monoxide'], NO2: ['nitrogen dioxide'], N2O: ['nitrous oxide', 'dinitrogen monoxide'], PCl3: ['phosphorus trichloride'], PCl5: ['phosphorus pentachloride'],
  Na: ['sodium'], K: ['potassium'], Li: ['lithium'], Mg: ['magnesium'], Ca: ['calcium'], Al: ['aluminum', 'aluminium'], Fe: ['iron'], Cu: ['copper'], Zn: ['zinc'], Ag: ['silver'], Au: ['gold'], Pb: ['lead metal'],
  C: ['carbon', 'graphite'], S: ['sulfur'], P: ['phosphorus'], P4: ['phosphorus'], S8: ['sulfur'], He: ['helium'], Ne: ['neon'], Ar: ['argon'], Ti: ['titanium'],
});

const SUBSCRIPTS = '₀₁₂₃₄₅₆₇₈₉';
const plain = (s) => String(s ?? '').replace(/[₀-₉]/g, (c) => String(SUBSCRIPTS.indexOf(c)));

/** Atoms of a formula whose every element is in our table, or null. */
function atomsOf(formula) {
  const f = plain(formula).trim();
  if (!f || f.length > 30 || /\d{4}/.test(f) || !/^[A-Za-z0-9()]+$/.test(f)) return null;
  const atoms = parseFormula(f);
  return atoms && Object.keys(atoms).every((el) => Object.hasOwn(ATOMIC_MASS, el)) ? atoms : null;
}

/** g/mol, rounded to two decimals, as an exact fraction; null when unreadable. */
function molarMass(formula) {
  const atoms = atomsOf(formula);
  if (!atoms) return null;
  const exact = Object.entries(atoms).reduce((m, [el, n]) => R.add(m, R.mul(R.parse(ATOMIC_MASS[el]), R.int(n))), R.ZERO);
  return R.parse(R.toFixed(exact, 2));
}

/** What a count of this substance's particles is called. */
function particleWord(formula) {
  const atoms = atomsOf(formula) || {};
  const total = Object.values(atoms).reduce((a, b) => a + b, 0);
  if (total === 1) return 'atoms';
  return Object.keys(atoms).some((el) => METALS.has(el)) ? 'formula units' : 'molecules';
}
const METALS = new Set('Li Be Na Mg Al K Ca Sc Ti V Cr Mn Fe Co Ni Cu Zn Ga Rb Sr Y Zr Mo Pd Ag Cd In Sn Cs Ba W Pt Au Hg Pb Bi U'.split(' '));

/**
 * "N2 + 3 H2 -> 2 NH3" → { left: [{formula, coef}], right: [...], balanced },
 * or null. State symbols "(g)", "(aq)" are dropped.
 */
function parseEquation(text) {
  const t = plain(text).replace(/\s*\((?:s|l|g|aq)\)/g, '').trim();
  if (t.length > 200) return null;
  const sides = t.split(/\s*(?:-+>|→|⟶|=+>|⇒|⇌|<=>|<->|(?<![<>=-])=(?![>=]))\s*/);
  if (sides.length !== 2) return null;
  const read = (side) => side.split('+').map((term) => {
    const m = /^\s*(\d{0,3})\s*([A-Z][A-Za-z0-9()]*)\s*$/.exec(term);
    const atoms = m && atomsOf(m[2]);
    const coef = m && m[1] ? Number(m[1]) : 1;
    return atoms && coef > 0 ? { formula: m[2], coef, atoms } : null;
  });
  const [left, right] = sides.map(read);
  if ([...left, ...right].some((x) => !x)) return null;
  const formulas = [...left, ...right].map((x) => x.formula);
  if (new Set(formulas).size !== formulas.length) return null;
  const total = (side) => side.reduce((acc, term) => {
    for (const [el, n] of Object.entries(term.atoms)) acc[el] = (acc[el] || 0) + n * term.coef;
    return acc;
  }, {});
  const [l, r] = [total(left), total(right)];
  const balanced = [...new Set([...Object.keys(l), ...Object.keys(r)])].every((el) => l[el] === r[el]);
  const strip = (side) => side.map(({ formula, coef }) => ({ formula, coef }));
  return { left: strip(left), right: strip(right), balanced };
}

const equationText = (eq) => [eq.left, eq.right]
  .map((side) => side.map((x) => (x.coef === 1 ? x.formula : `${x.coef} ${x.formula}`)).join(' + ')).join(' -> ');

/** Same reaction with proportional coefficients (order within a side is free). */
function sameEquation(a, b) {
  const flat = (e) => [...e.left.map((x) => [`L${x.formula}`, x.coef]), ...e.right.map((x) => [`R${x.formula}`, x.coef])];
  const [x, y] = [new Map(flat(a)), new Map(flat(b))];
  if (x.size !== y.size || [...x.keys()].some((k) => !y.has(k))) return false;
  const [k0] = x.keys();
  return [...x.keys()].every((k) => x.get(k) * y.get(k0) === y.get(k) * x.get(k0));
}

module.exports = { ATOMIC_MASS, AVOGADRO, NAMES, plain, atomsOf, molarMass, particleWord, parseEquation, equationText, sameEquation };
