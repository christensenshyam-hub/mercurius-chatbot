'use strict';

// Spec R2: the coach cut stage (lib/coach/cutStage) and its place first in
// lib/replyPipeline. No tag, no JSON and no partial tag may reach a forwarded
// chunk or the reply, wherever the stream splits.

const { describe, test } = require('node:test');
const assert = require('node:assert/strict');

const { createCoachCut, cutCoachText } = require('../lib/coach/cutStage');
const { createReplyPipeline, transformReply } = require('../lib/replyPipeline');

const CARD = '{"v":1,"kind":"single_choice","prompt":"If x doubled, what would change?","choices":[{"id":"a","label":"A"},{"id":"b","label":"B"}]}';
const ANSWER = '**4 mol H₂O**\n\nThe 2 mol of oxygen use 4 mol of hydrogen. Oxygen runs out first.';
const REPLY = `${ANSWER}\n\n<merc_asks>${CARD}</merc_asks>`;
const LEAK_RE = /<\/?m(?:e(?:r(?:c(?:_(?:a(?:s(?:k(?:s)?)?)?|o\w*)?)?)?)?)?$|merc_asks|merc_outcome|"kind"|\{"v"/;

/** Every way to split `text` into two chunks, plus 1-char streaming. */
function splits(text) {
  const out = [[...text]];
  for (let i = 0; i <= text.length; i += 1) out.push([text.slice(0, i), text.slice(i)]);
  return out;
}

describe('createCoachCut', () => {
  test('a reply with no block passes through unchanged, whatever the chunks', () => {
    const text = 'If x < 5 then 2x < 10. A <b>, a <m, a <merc and <merc_ask stay. What is 3 < 4?';
    for (const chunks of splits(text)) {
      const c = createCoachCut();
      const out = chunks.map((ch) => c.push(ch)).join('') + c.flush();
      assert.equal(out, text);
      assert.equal(c.opened, false);
      assert.equal(c.block(), null);
    }
  });

  test('the block is cut at every byte boundary: no forwarded chunk carries any of it', () => {
    for (const chunks of splits(REPLY)) {
      const c = createCoachCut();
      const forwarded = [];
      for (const ch of chunks) {
        const o = c.push(ch);
        forwarded.push(o);
        assert.ok(!LEAK_RE.test(o) || o === '', `leak in ${JSON.stringify(o)}`);
      }
      forwarded.push(c.flush());
      assert.equal(forwarded.join(''), `${ANSWER}\n\n`);
      assert.equal(c.opened, true);
      assert.deepEqual(c.block(), { tag: 'merc_asks', raw: CARD, closed: true });
    }
  });

  test('an unclosed block is captured whole (the parser then fails it), text after a closing tag is dropped', () => {
    assert.deepEqual(cutCoachText('A.\n<merc_asks>{"v":1').block, { tag: 'merc_asks', raw: '{"v":1', closed: false });
    const r = cutCoachText(`A.<merc_asks>${CARD}</merc_asks> trailing words`);
    assert.equal(r.text, 'A.');
    assert.equal(r.block.raw, CARD);
  });

  test('<merc_outcome> (a coach follow-up, Pass 2) is cut the same way', () => {
    const r = cutCoachText('Right: oxygen.\n<merc_outcome>{"v":1,"assessment":"correct","outcome":"finish"}</merc_outcome>');
    assert.equal(r.text, 'Right: oxygen.\n');
    assert.equal(r.block.tag, 'merc_outcome');
  });
});

describe('createCoachCut: model slips never leak a block (spec §9)', () => {
  const variants = [
    ['an attribute', `${ANSWER}\n\n<merc_asks v="1">${CARD}</merc_asks>`, `${ANSWER}\n\n`],
    ['upper case', `${ANSWER}\n\n<MERC_ASKS>${CARD}</MERC_ASKS>`, `${ANSWER}\n\n`],
    ['a code fence around the block', `${ANSWER}\n\n\`\`\`json\n<merc_asks>${CARD}</merc_asks>\n\`\`\``, `${ANSWER}\n\n`],
    ['a fence with a blank line before the tag', `${ANSWER}\n\`\`\`\n\n<Merc_Asks >${CARD}</merc_asks>`, `${ANSWER}\n`],
  ];
  for (const [label, reply, want] of variants) {
    test(`${label}: cut at every split, nothing of it forwarded`, () => {
      for (const chunks of splits(reply)) {
        const c = createCoachCut();
        const forwarded = chunks.map((ch) => c.push(ch));
        forwarded.push(c.flush());
        for (const o of forwarded) assert.ok(!/merc_asks|"kind"|```/i.test(o), `${label}: leak in ${JSON.stringify(o)}`);
        assert.equal(forwarded.join(''), want, label);
        assert.equal(c.block().raw, CARD, label);
      }
    });
  }

  test('a stray closing tag is dropped; a code block of the answer before the card keeps its closing fence', () => {
    for (const chunks of splits('Done. </merc_asks>Next.')) {
      const c = createCoachCut();
      assert.equal(chunks.map((ch) => c.push(ch)).join('') + c.flush(), 'Done. Next.');
      assert.equal(c.block(), null);
    }
    const code = 'Use:\n```js\nif (x < 5) y = 2;\n```\n\n';
    for (const chunks of splits(`${code}<merc_asks>${CARD}</merc_asks>`)) {
      const c = createCoachCut();
      assert.equal(chunks.map((ch) => c.push(ch)).join('') + c.flush(), code);
    }
  });

  test('look-alikes still pass through unchanged', () => {
    const text = 'A <merc_ask stays, <merc_asksx stays, `code` and ``` fences stay.\n```py\nprint(1 < 2)\n```';
    for (const chunks of splits(text)) {
      const c = createCoachCut();
      assert.equal(chunks.map((ch) => c.push(ch)).join('') + c.flush(), text);
    }
  });
});

describe('replyPipeline cutCoach', () => {
  const opts = { limit: 2, rewriteSources: true, shuffleQuiz: true };

  test('without cutCoach the pipeline is today\'s (no coach stage)', () => {
    const p = createReplyPipeline(opts);
    assert.equal(p.coach, null);
  });

  test('at every split the streamed text equals the one-shot answer, and the answer is out the moment the block opens', () => {
    const want = transformReply(`${ANSWER}\n\n`, opts);
    for (const chunks of splits(REPLY)) {
      const p = createReplyPipeline({ ...opts, cutCoach: true });
      let streamed = '';
      let atOpen = null;
      for (const ch of chunks) {
        const o = p.push(ch);
        assert.ok(!LEAK_RE.test(o) || o === '', `leak in ${JSON.stringify(o)}`);
        streamed += o;
        if (p.coach.opened && atOpen === null) atOpen = streamed;
      }
      streamed += p.flush();
      assert.equal(streamed, want);
      assert.equal(atOpen, want, 'everything the stages held was flushed when the block opened');
      assert.equal(p.coach.block().raw, CARD);
    }
  });

  test('a reply with no block is the same with and without the cut stage', () => {
    const text = 'One idea. Two ideas. Three ideas in a paragraph.\n\nx < 5 and <me stay.';
    const p = createReplyPipeline({ ...opts, cutCoach: true });
    const out = [...text].map((c) => p.push(c)).join('') + p.flush();
    assert.equal(out, transformReply(text, opts));
  });
});
