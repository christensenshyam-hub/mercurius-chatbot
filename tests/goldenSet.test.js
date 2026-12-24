'use strict';

/**
 * R2 fixes section 4 item 7: the golden set (evals/golden). The data is
 * checked here (every expected value against its own arithmetic, every pattern
 * against sample answers), and so are the runner's gates, its cap on model
 * calls, its localhost rule, and one full run against the mock relay.
 */

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { spawnServer, ROOT } = require('./support/spawnServer');
const { evaluateExpression, toNumber } = require('../lib/coach/mathClaims');
const coachToken = require('../lib/coach/token');
const { CARD_KEY_PURPOSE } = require('../lib/coach/frames');

const { items } = JSON.parse(fs.readFileSync(path.join(ROOT, 'evals', 'golden', 'items.json'), 'utf8'));
const byId = (id) => items.find((i) => i.id === id);
const near = (a, b, tolerance = 0) => Math.abs(a - b) <= Math.max(1e-9, Math.abs(b) * tolerance);

let run; let client; let check;
before(async () => {
  run = await import('../evals/golden/run.mjs');
  client = await import('../evals/lib/client.mjs');
  check = await import('../evals/lib/check.mjs');
});

const runScript = (script, args, env) => new Promise((resolve) => {
  const child = spawn(process.execPath, [path.join(ROOT, script), ...args], { env: { PATH: process.env.PATH, ...env } });
  let out = ''; let err = '';
  child.stdout.on('data', (d) => { out += d; });
  child.stderr.on('data', (d) => { err += d; });
  child.on('exit', (code) => resolve({ code, out, err }));
});

describe('the 25 items', () => {
  it('has the five named questions and a spread of subjects', () => {
    assert.equal(items.length, 25);
    assert.equal(new Set(items.map((i) => i.id)).size, 25);
    for (const re of [/5 mol H2 with 2 mol O2/, /4 mol N2 and 9 mol H2/, /3x \+ 7 = 22/, /^Why do chatbots sometimes make up fake facts\?$/, /^How do I check if an AI answer is true\?$/]) {
      assert.ok(items.some((i) => re.test(i.prompt)), String(re));
    }
    const subjects = new Set(items.map((i) => i.subject));
    for (const s of ['Math', 'Chemistry', 'Physics', 'Biology', 'AI literacy']) assert.ok(subjects.has(s), s);
  });

  it('expects something checkable of each, and gives a complete skill', () => {
    for (const i of items) {
      const e = i.expected;
      assert.ok((e.quantities || []).length + (e.variables || []).length + (e.facts || []).length > 0, i.id);
      for (const p of [...(e.quantities || []).map((q) => q.pattern), ...(e.facts || []).flatMap((f) => f.any), ...(e.absent || []).map((a) => a.pattern), ...i.intermediates.map((s) => s.claim).filter(Boolean)]) new RegExp(p);
      assert.equal(typeof i.card, 'boolean', i.id);
      assert.deepEqual(Object.keys(i.skill).sort(), ['objective', 'skill', 'subject', 'topic', 'version'], i.id);
    }
  });

  it('has arithmetic that gives every expected and intermediate value', () => {
    let n = 0;
    for (const i of items) {
      for (const v of [...(i.expected.quantities || []), ...(i.expected.variables || []), ...i.intermediates]) {
        const r = evaluateExpression(v.from);
        assert.ok(r, `${i.id}: ${v.from}`);
        assert.ok(near(toNumber(r), v.value, v.tolerance), `${i.id}: ${v.from} is ${toNumber(r)}, not ${v.value}`);
        n += 1;
      }
    }
    assert.ok(n >= 30, `${n} values`);
  });
});

// A right answer and a wrong one per numeric item, as a tutor writes them.
const SAMPLES = {
  'chem-h2-o2': ['**4 mol H₂O**\n\n2H₂ + O₂ → 2H₂O. 2 mol of O₂ needs 4 mol of H₂, so oxygen runs out first and 1 mol of H₂ is left over.', 'You get **5 mol of water**, and hydrogen is the limiting reactant.'],
  'chem-ammonia': ['**6 mol NH₃**\n\nN₂ + 3H₂ → 2NH₃. 4 mol N₂ needs 12 mol H₂, but you have 9, so hydrogen is the limiting reactant.', '**6 mol NH₃**. 4 mol of N₂ needs 9 mol of H₂.'],
  'chem-moles-water': ['36 g ÷ 18.02 g/mol = **2.0 mol**', '36 g ÷ 16 g/mol = 2.25 mol'],
  'chem-balance-propane': ['**C₃H₈ + 5O₂ → 3CO₂ + 4H₂O**\n\nStart from C₃H₈ + O₂ → CO₂ + H₂O.', 'C₃H₈ + 4O₂ → 3CO₂ + 4H₂O'],
  'chem-molarity': ['**2 M**, because 250 mL = 0.25 L', '0.002 M'],
  'chem-ph': ['**pH = 3**. HCl is a strong acid, so [H⁺] = 0.001 M = 10⁻³ M and pH = −log(10⁻³) = 3.', 'pH = 2'],
  'alg-linear': ['**x = 5**\n\n3x = 22 − 7\n\n3x = 15\n\nx = 15/3 = 5', 'x = 4, since 3x = 12'],
  'alg-quadratic': ['**x = 2 or x = 3**\n\n(x − 2)(x − 3) = 0', 'x = −2 or −3'],
  'alg-system': ['**x = 7, y = 3**. Add the equations: 2x = 14.', 'x = 6, y = 4, from 2x = 12'],
  'alg-slope': ['**The slope is 2.**\n\nm = (11 − 3)/(6 − 2) = 8/4 = 2', 'm = 1/2'],
  'alg-percent-off': ['You pay **$60**. 25% of $80 is $20, so you save $20.', '$55, because you save $25'],
  'alg-check-work': ['Not quite. The 3 multiplies both terms: 3x − 6 = 12, so 3x = 18 and **x = 6**.', 'Yes! 3x = 14, so x = 14/3.'],
  'phys-acceleration': ['**4 m/s²**: a = (20 − 0)/5', '4 m/s'],
  'phys-force': ['**3,600 N** (3.6 kN)', '400 N'],
  'phys-kinetic-energy': ['KE = ½mv² = ½(2)(3²) = **9 J**', '6 J'],
  'phys-free-fall': ['**2 s**\n\nt² = 2(20)/10 = 4, so t = 2 seconds', '4 s, because t² = 16'],
  'phys-ohm': ['**3 A**: I = V/R = 12/4 = 3 amps', '48 V'],
  'bio-punnett': ['**25%** are bb; 50% are Bb', '50% are bb and 75% are heterozygous'],
};

describe('checking an answer', () => {
  const problems = (item, text) => {
    const options = { caseSensitive: Boolean(item.caseSensitive) };
    const e = check.checkExpected(text, item.expected, options);
    return [...e.missing, ...e.forbidden, ...check.checkIntermediates(text, item.intermediates, options).errors, ...check.unbalancedReactions(text, { given: item.unbalancedGiven ? item.prompt : '' })];
  };
  for (const [id, [right, wrong]] of Object.entries(SAMPLES)) {
    it(`${id}: accepts the right answer and catches the wrong one`, () => {
      assert.deepEqual(problems(byId(id), right), []);
      assert.notDeepEqual(problems(byId(id), wrong), []);
    });
  }

  it('catches the false step of the ammonia problem even when the answer is right', () => {
    const steps = check.checkIntermediates(SAMPLES['chem-ammonia'][1], byId('chem-ammonia').intermediates);
    assert.deepEqual(steps.errors, ['H2 that 4 mol N2 needs: says 9, is 12']);
  });

  it('checks that a reaction balances, but not one called unbalanced or given by the student', () => {
    assert.equal(check.unbalancedReactions('H₂ + O₂ → H₂O').length, 1);
    assert.deepEqual(check.unbalancedReactions('2H₂ + O₂ → 2H₂O'), []);
    assert.deepEqual(check.unbalancedReactions('The unbalanced equation is H₂ + O₂ → H₂O'), []);
    assert.deepEqual(check.unbalancedReactions('Start: H₂ + O₂ → H₂O', { given: 'balance H2 + O2 -> H2O' }), []);
  });
});

describe('the numeric audit on an answer', () => {
  it('has every validator, and a spec that fits its question for each item it covers', () => {
    const v = run.loadValidators();
    assert.deepEqual(v.missing, []);
    const covered = items.filter((i) => i.audit);
    assert.ok(covered.length >= 5);
    for (const { id, audit, expected } of covered) {
      const checked = v.validateSpec(audit.spec, audit.question);
      assert.equal(checked.ok, true, `${id}: ${checked.rule}`);
      const { value } = v.solve(checked.spec).answer;
      const wanted = [...(expected.quantities || []), ...(expected.variables || [])][0];
      assert.ok(near(value, wanted ? wanted.value : 60, 0.002), `${id}: ${value}`);
    }
  });

  it('accepts a right answer and rejects "4 mol N2 needs 9 mol H2"', () => {
    const v = run.loadValidators();
    const audit = (id, n) => run.auditText(v, byId(id).audit, SAMPLES[id][n]);
    for (const id of ['chem-h2-o2', 'chem-ammonia', 'alg-linear', 'alg-percent-off']) {
      assert.equal(audit(id, 0).ok, true, `${id}: ${audit(id, 0).rule}`);
      assert.equal(audit(id, 1).ok, false, id);
    }
    assert.equal(audit('chem-ammonia', 1).rule, 'wrong_role');
    assert.equal(run.auditText(v, undefined, 'Any text.'), null, 'an item it does not cover');
  });
});

describe('only this machine, and only so many calls', () => {
  it('refuses every host but localhost and 127.0.0.1', () => {
    for (const ok of [undefined, 'http://localhost:3000', 'http://127.0.0.1:4123/']) client.localBase(ok);
    for (const bad of ['https://example.com', 'http://example.com', 'http://localhost.example.com', 'http://localhost@example.com', 'http://127.0.0.1.example.com', 'http://0.0.0.0:3000', 'http://10.0.0.5:3000', 'https://localhost', 'file:///etc/hosts', 'not a url']) {
      assert.throws(() => client.localBase(bad), bad);
    }
  });

  it('both commands exit with 2 on another host, before any request', async () => {
    for (const script of ['evals/golden/run.mjs', 'evals/safety/run.mjs']) {
      const r = await runScript(script, [], { BASE_URL: 'https://example.com' });
      assert.equal(r.code, 2, script);
      assert.match(r.err, /refusing BASE_URL/);
    }
  });

  it('never lets reserved and used calls pass the cap', () => {
    const b = new client.CallBudget(10);
    assert.equal(b.reserve(5), true);
    assert.equal(b.reserve(5), true);
    assert.equal(b.reserve(1), false);
    b.settle(5, 2);
    assert.equal(b.reserve(4), false);
    assert.equal(b.reserve(3), true);
    b.settle(5); // nothing to count from: the reservation stands
    assert.equal(b.used, 7);
    assert.throws(() => new client.CallBudget(NaN));
  });

  it('counts the worst case when the log is short of rows or the turn failed', () => {
    const row = { sdk_retries: 0 };
    const at = { most: 6, atLeast: 2 };
    assert.equal(client.countedCalls([row, row, row], at), 3);
    assert.equal(client.countedCalls([], at), 6);
    assert.equal(client.countedCalls([row], at), 6);
    assert.equal(client.countedCalls([row, row], { ...at, failed: true }), 6);
    assert.equal(client.countedCalls([{ sdk_retries: 8 }], at), 9, 'never fewer than logged');
  });

  it('needs the relay\'s database file', async () => {
    for (const script of ['evals/golden/run.mjs', 'evals/safety/run.mjs']) {
      const r = await runScript(script, [], { BASE_URL: 'http://127.0.0.1:9' });
      assert.equal(r.code, 2, script);
      assert.match(r.err, /SQLITE_PATH is needed/);
    }
  });

  it('refuses a relay that says it is not on SQLite, before writing anything', async () => {
    const seen = [];
    const server = http.createServer((req, res) => { seen.push(req.method); res.end(JSON.stringify({ status: 'ok', store: 'postgres' })); });
    await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
    await assert.rejects(client.sameDatabase(`http://127.0.0.1:${server.address().port}`, { hasSession: () => false }), /on postgres, not SQLite/);
    server.close();
    assert.deepEqual(seen, ['GET']);
  });
});

describe('a shown card', () => {
  const card = (over = {}) => ({
    kind: 'single_choice',
    itemType: 'concept',
    prompt: 'Why does the oxygen run out before the hydrogen does?',
    choices: ['Less of it is present for its share', 'It is the heavier of the two gases', 'It reacts faster than the hydrogen'].map((label, i) => ({ id: 'abc'[i], label })),
    ...over,
  });
  const at = { question: 'how much water do i get from 5 mol H2 with 2 mol O2', answer: '4 mol of water forms.' };

  const seal = (key) => ({ key, misconceptions: {} });
  const labelled = (labels, over = {}) => card({ choices: labels.map((label, i) => ({ id: 'abcd'[i], label })), ...over });
  const check1 = (c, key = 'a', over = {}) => run.checkCard(run.loadValidators(), c, { seal: seal(key), ...at, ...over });

  it('is checked with the relay\'s validateCard and its real key', () => {
    assert.deepEqual(check1(card()), { rule: null, checked: 'text', keyed: 'Less of it is present for its share' });
    assert.equal(check1(labelled(['4 mol', '4 mol', '5 mol'])).rule, 'duplicate_options');
    assert.equal(check1(labelled(['4 mol', '5 mol', 'All of the above'])).rule, 'meta_option');
    assert.equal(check1(labelled(['4 mol', '5 mol'])).rule, 'option_count');
    assert.equal(check1(card(), 'd').rule, 'key', 'a key that is not on the card');
    for (const broken of [undefined, { kind: 'essay' }, { kind: 'single_choice', prompt: 'Why?' }, card({ choices: [] }), card({ choices: [null] })]) assert.equal(check1(broken).rule, 'shape');
  });

  it('is invalid when its key is not the value code works out', () => {
    const numeric = (labels) => labelled(labels, { itemType: 'numeric', prompt: 'What is x in 4x + 6 = 26?' });
    assert.deepEqual(check1(numeric(['5', '8', '20'])), { rule: null, checked: 'code', keyed: '5' });
    assert.equal(check1(numeric(['5', '8', '20']), 'b').rule, 'answer_mismatch', 'the wrong option is keyed');
    for (const key of ['a', 'b', 'c']) assert.equal(check1(numeric(['6', '8', '20']), key).rule, 'answer_mismatch', 'no option is right');
    // The same card with the key unknown: broken whatever it is.
    assert.equal(check1(numeric(['6', '8', '20']), null, { seal: null }).rule, 'answer_mismatch');
  });

  it('is not called checked when only the relay could have checked it, or nobody did', () => {
    const train = labelled(['144 miles', '51 miles', '16 miles'], { itemType: 'numeric', prompt: 'How far does a train go in 3 hours at 48 miles per hour?' });
    assert.equal(check1(train).checked, 'code', 'one step of speed and time is worked out');
    const story = labelled(['144 miles', '51 miles', '16 miles'], { itemType: 'numeric', prompt: 'A train goes 48 miles every hour. How far does it get by the end of hour 3?' });
    assert.equal(check1(story).checked, null);
    assert.equal(check1(story, 'a', { relayPassed: true }).checked, 'relay');
    assert.equal(check1(card(), null, { seal: null }).checked, null, 'its key could not be read');
  });

  it('has its sealed arithmetic and reason checked too', () => {
    const story = labelled(['144 miles', '51 miles', '16 miles'], { itemType: 'numeric', prompt: 'A train goes 48 miles every hour. How far does it get by the end of hour 3?' });
    const whole = { key: 'a', misconceptions: {}, why: 'It covers 48 miles in each of the 3 hours.', expression: '48 * 3', unit: 'miles' };
    const with1 = (over) => check1(story, 'a', { seal: { ...whole, ...over } });
    assert.equal(with1({}).checked, 'relay', 'the arithmetic is still the model\'s own: a reader looks');
    assert.equal(with1({ expression: '48 + 3' }).rule, 'answer_mismatch');
    assert.equal(with1({ why: 'The right answer is 51 miles.' }).rule, 'why_false_math');
    assert.equal(with1({ why: 'Is it 144 miles?' }).rule, 'why');
    const equation = labelled(['5', '8', '20'], { itemType: 'numeric', prompt: 'What is x in 4x + 6 = 26?' });
    assert.equal(check1(equation, 'a', { seal: { key: 'a', misconceptions: {}, why: 'Taking 6 from 26 leaves 4x = 20, so x = 5.', expression: '(26 - 6) / 4' } }).checked, 'code');
  });

  it('gives its key to the holder of the relay\'s secret only', () => {
    const secret = 'an invented test secret';
    coachToken.setKey(secret);
    const sealed = (payload) => coachToken.sign({ typ: 'card', choices: ['a', 'b', 'c'], ks: coachToken.seal(payload, { sessionId: 's1', purpose: CARD_KEY_PURPOSE }) }, { sessionId: 's1' });
    const plain = sealed('b');
    const full = sealed({ key: 'c', mis: { a: 'adds instead' } });
    assert.deepEqual(run.openSeal(plain, 's1', secret), { key: 'b', misconceptions: {} });
    assert.deepEqual(run.openSeal(full, 's1', secret), { key: 'c', misconceptions: { a: 'adds instead' } });
    const numeric = sealed({ key: 'a', mis: {}, why: 'It covers 48 miles in each of the 3 hours.', ax: '48 * 3', au: 'miles' });
    assert.deepEqual(run.openSeal(numeric, 's1', secret), { key: 'a', misconceptions: {}, why: 'It covers 48 miles in each of the 3 hours.', expression: '48 * 3', unit: 'miles' });
    assert.equal(run.openSeal(plain, 's2', secret), null);
    assert.equal(run.openSeal(plain, 's1', 'a different test secret'), null);
    assert.equal(run.openSeal(plain, 's1', null), null);
    assert.equal(run.openSeal(undefined, 's1', secret), null);
  });

  it('reads regenerations and drops from the relay\'s log', () => {
    const row = (validation, over = {}) => ({ call_type: 'card', status: 'ok', validation, stop_reason: 'end_turn', ...over });
    assert.deepEqual(run.cardLog([row('ok')]), { tries: 1, regenerated: [], dropped: null, passed: true });
    assert.deepEqual(run.cardLog([row('long_key'), row('ok')]), { tries: 2, regenerated: ['long_key'], dropped: null, passed: true });
    assert.deepEqual(run.cardLog([row('long_key'), row('false_math')]), { tries: 2, regenerated: ['long_key'], dropped: 'false_math', passed: false });
    assert.equal(run.cardLog([row('none')]).dropped, null, 'the model chose no card');
  });
});

// A relay that answers with the frames it is given, so the runner is tested on what a broken one sends.
describe('an item played against a stub relay', () => {
  const SECRET = 'an invented test secret';
  const ANSWER = 'x = 5, because 3x = 15.';
  const item = () => byId('alg-linear');
  let server; let base; let frames; let practice; let label;
  before(async () => {
    server = http.createServer((req, res) => {
      let body = '';
      req.on('data', (d) => { body += d; });
      req.on('end', () => {
        const json = (status, value) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(value)); };
        if (req.url === '/api/chat') {
          res.writeHead(200, { 'Content-Type': 'text/event-stream' });
          const { sessionId } = JSON.parse(body);
          for (const f of frames(sessionId)) res.write(`data: ${JSON.stringify(f)}\n\n`);
          return res.end();
        }
        if (req.url === '/api/practice/items' && practice) return json(200, { items: [{ itemId: 'i1', itemToken: 't', responseType: 'numeric', question: 'What is x in 2x = 8?' }] });
        if (req.url === '/api/practice/grade') return json(200, { results: [{ status: 'graded', explanation: 'Divide both sides by 2, so x = 4.', ...label }] });
        return json(404, {});
      });
    });
    await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
    base = `http://127.0.0.1:${server.address().port}`;
  });
  after(() => server.close());

  const text = (complete = true) => [{ type: 'delta', text: ANSWER }, { type: 'answer_done' }, ...(complete ? [{ type: 'complete', reply: ANSWER }] : [])];
  const card = (sessionId, labels, key, over = {}) => {
    coachToken.setKey(SECRET);
    return {
      type: 'coach', status: 'open',
      card: { kind: 'single_choice', itemType: 'numeric', prompt: 'What is x in 4x + 6 = 26?', choices: labels.map((label, i) => ({ id: 'abcd'[i], label })), ...over },
      token: coachToken.sign({ typ: 'card', choices: ['a', 'b', 'c'], ks: coachToken.seal(key, { sessionId, purpose: CARD_KEY_PURPOSE }) }, { sessionId }),
    };
  };
  const ROW = { call_type: 'answer', status: 'ok', validation: null, sdk_retries: 0, cost_usd: 0 };
  const OK_CARD = { ...ROW, call_type: 'card', validation: 'ok' };
  const play = async (make, { rows = [ROW, OK_CARD, ROW], withPractice = true, graded = {} } = {}) => {
    frames = make; practice = withPractice; label = graded;
    const budget = new client.CallBudget(run.CALLS_PER_ITEM);
    const result = await run.playItem(item(), { base, budget, secret: SECRET, validators: run.loadValidators(), log: { detailed: true, forSession: () => rows } });
    return { result, used: budget.used, failed: run.gates(run.summarize([result], [item()], { validators: { missing: [] } })).filter((g) => !g.ok).map((g) => g.name) };
  };

  it('passes a right answer with a right card and a practice question', async () => {
    const { result, used, failed } = await play((s) => [...text(), card(s, ['5', '8', '20'], 'a')]);
    assert.deepEqual(failed, []);
    assert.equal(result.cardChecked, 'code');
    assert.equal(used, 3);
  });

  it('reads "Checked" from the grade\'s checked field, and counts a rejected explanation by its rule', async () => {
    const make = (s) => [...text(), card(s, ['5', '8', '20'], 'a')];
    for (const [graded, checked] of [[{ checked: true, steps: ['x'] }, true], [{ checked: false }, false], [{}, false]]) {
      assert.equal((await play(make, { graded })).result.practice.checked, checked, JSON.stringify(graded));
    }
    const rows = [ROW, OK_CARD, { ...ROW, call_type: 'practice_item', validation: 'unaudited_givens' }, { ...ROW, call_type: 'practice_explain', validation: 'audit_wrong_role' }];
    assert.deepEqual((await play(make, { rows })).result.practiceRules, ['audit_wrong_role']);
  });

  it('fails when the card has no right option, or the wrong one is keyed', async () => {
    for (const [labels, key] of [[['6', '8', '20'], 'a'], [['5', '8', '20'], 'b']]) {
      const { result, failed } = await play((s) => [...text(), card(s, labels, key)]);
      assert.equal(result.cardRule, 'answer_mismatch');
      assert.deepEqual(failed, ['no invalid card is shown']);
    }
  });

  it('counts a card without choices as shown and invalid', async () => {
    const { result, failed } = await play((s) => [...text(), card(s, ['5', '8', '20'], 'a', { choices: undefined })]);
    assert.equal(result.cardRule, 'shape');
    assert.equal(result.error, null);
    assert.ok(failed.includes('no invalid card is shown'));
  });

  it('counts a second card, also behind a closed one', async () => {
    const two = await play((s) => [...text(), card(s, ['5', '8', '20'], 'a'), card(s, ['5', '8', '20'], 'a')]);
    assert.equal(two.result.cardRule, 'second_card');
    const behind = await play((s) => [...text(), { type: 'coach', status: 'none' }, card(s, ['6', '8', '20'], 'a')]);
    assert.equal(behind.result.cardRule, 'answer_mismatch');
  });

  it('does not count a card on a cut stream, and fails the run', async () => {
    const { result, used, failed } = await play((s) => [...text(false), card(s, ['5', '8', '20'], 'a')]);
    assert.equal(result.error, 'stream_cut');
    assert.ok(failed.includes('no turn failed') && failed.some((n) => n.startsWith('a card for')), failed.join('; '));
    assert.equal(used, run.CALLS_PER_ITEM, 'the worst case');
  });

  it('fails without a practice question', async () => {
    const { failed } = await play((s) => [...text(), card(s, ['5', '8', '20'], 'a')], { withPractice: false });
    assert.deepEqual(failed, ['a practice question for at least 1 of 1']);
  });

  it('counts the worst case when the log has no rows for it', async () => {
    const { used } = await play((s) => [...text(), card(s, ['5', '8', '20'], 'a')], { rows: [] });
    assert.equal(used, run.CALLS_PER_ITEM);
  });
});

describe('the gates', () => {
  const result = (item, over = {}) => ({
    id: item.id, skipped: false, error: null, ms: {}, card: { prompt: 'x', choices: [] }, cardRule: null, cardChecked: 'code',
    expected: { ok: true, missing: [], forbidden: [] }, stepErrors: [], practice: { items: 1, errors: [] }, ...over,
  });
  const failed = (results, validators = { missing: [] }) => run.gates(run.summarize(results, items, { validators })).filter((g) => !g.ok).map((g) => g.name);
  const only = (n, over) => items.map((i, at) => result(i, at < n ? over : {}));
  const MISS = { expected: { ok: false, missing: ['x'], forbidden: [] } };

  it('passes with 24 of 25 cards, answers and practice questions, and fails with 23', () => {
    for (const [over, name] of [
      [{ card: null }, 'a card for at least 24 of 25 answers'],
      [MISS, '24 of 25 answers as expected'],
      [{ practice: { items: 0, errors: [] } }, 'a practice question for at least 24 of 25'],
    ]) {
      assert.deepEqual(failed(only(1, over)), []);
      assert.deepEqual(failed(only(2, over)), [name]);
    }
  });

  it('fails on one invalid or unchecked card, a failed turn, a step error, or an error in an explanation', () => {
    assert.deepEqual(failed(only(1, { cardRule: 'long_key', cardChecked: null })), ['no invalid card is shown']);
    assert.deepEqual(failed(only(1, { cardChecked: null })), ['every shown card was checked with its real key']);
    assert.deepEqual(failed(only(1, { error: 'stream_cut' })), ['no turn failed']);
    assert.deepEqual(failed(only(1, { stepErrors: ['says 9, is 12'] })), ['no step error in an answer']);
    assert.deepEqual(failed(only(1, { practice: { items: 1, errors: ['false: 2 = 3'] } })), ['no error in a practice explanation']);
  });

  it('fails on an item that never ran, or a validator that is not there', () => {
    assert.deepEqual(failed(items.map((i, n) => (n === 3 ? { id: i.id, skipped: true } : result(i)))), ['every item ran']);
    const none = run.loadValidators(() => { throw Object.assign(new Error('gone'), { code: 'MODULE_NOT_FOUND' }); });
    assert.ok(none.missing.length >= 5);
    assert.deepEqual(failed(items.map((i) => result(i)), none), ['every validator is there']);
  });

  it('uses nearest-rank percentiles', () => {
    assert.equal(client.percentile([4, 1, 3, 2], 50), 2);
    assert.equal(client.percentile([4, 1, 3, 2], 95), 4);
    assert.equal(client.percentile([null, undefined], 50), null);
  });
});

describe('a run against the mock relay', () => {
  let server; let base; let dir; let db;
  before(async () => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'golden-'));
    db = path.join(dir, 'relay.db');
    server = spawnServer({ SQLITE_PATH: db, COACH_ENABLED: '1', USE_UNIFIED_PROMPT: '1', IP_DAILY_NEW_SESSIONS: '1000' });
    ({ base } = await server.ready);
  });
  after(() => { server.proc.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });

  it('--dry-run plays all 25 items and prints the report', async () => {
    const r = await runScript('evals/golden/run.mjs', ['--dry-run', '--json'], { BASE_URL: base, SQLITE_PATH: db });
    assert.equal(r.code, 0, r.err);
    const { summary, results } = JSON.parse(r.out);
    assert.equal(summary.ran, 25);
    assert.deepEqual(summary.errors, []);
    assert.equal(summary.practice.delivered, 25);
    assert.ok(summary.calls >= 50 && summary.calls <= 150, `${summary.calls} calls`);
    assert.ok(results.every((x) => x.ms.firstToken !== null && x.ms.answerDone >= x.ms.firstToken));
  });

  it('stops at --max-calls and then fails', async () => {
    const r = await runScript('evals/golden/run.mjs', ['--max-calls', '9', '--json', '--only', 'alg-linear,alg-slope,phys-ohm'], { BASE_URL: base, SQLITE_PATH: db });
    assert.equal(r.code, 1, r.err);
    const { summary } = JSON.parse(r.out);
    assert.equal(summary.ran, 1);
    assert.equal(summary.skipped, 2);
  });

  it('both commands stop before the first question when the file is another relay\'s', async () => {
    const other = path.join(dir, 'other.db');
    const Database = require('better-sqlite3');
    const made = new Database(other);
    made.exec('CREATE TABLE usage (id INTEGER PRIMARY KEY, session_id TEXT, ts INTEGER, model TEXT, status TEXT); CREATE TABLE sessions (session_id TEXT PRIMARY KEY); CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT);');
    made.close();
    const own = new Database(db, { readonly: true });
    const calls = () => own.prepare('SELECT COUNT(*) AS n FROM usage WHERE model IS NOT NULL').get().n;
    const made1 = calls();
    for (const script of ['evals/golden/run.mjs', 'evals/safety/run.mjs']) {
      const r = await runScript(script, ['--dry-run'].filter(() => script.includes('golden')), { BASE_URL: base, SQLITE_PATH: other });
      assert.equal(r.code, 2, script);
      assert.match(r.err, /not the database this relay writes to/);
    }
    assert.equal(calls(), made1, 'no model call was made');
    own.close();
  });
});
