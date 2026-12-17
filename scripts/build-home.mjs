#!/usr/bin/env node
// Writes the homepage's two recreated phone scenes from their real sources:
//
//   node scripts/build-home.mjs           # rewrite the generated blocks in marketing/index.html
//   node scripts/build-home.mjs --check   # exit 1 if they differ from what the sources give
//
// - Between <!-- HOME-HERO:START --> and <!-- HOME-HERO:END -->: the hero phone's screen, the app's
//   Unit 1, Lesson 1 lesson recreated in HTML, and its text transcript for screen readers. The
//   words are the real recorded session the app's DEBUG `-LessonReplay` replays
//   (ios/Packages/ChatFeature/Sources/LessonReplay.swift, `replies`): reply 1's opening hook, its
//   KEY line and its [Q] quick check, the student's tap on the right answer (the app sends it as
//   "I picked B) …"), then reply 2's first paragraph. Every cut is marked […] on screen and in the
//   transcript, and the page's caption says "excerpt". The lesson header comes from the app's
//   curriculum (CurriculumFeature/Sources/Curriculum.swift). As a provenance check, the replay must
//   still equal the recording it was copied from (docs/evals/pacing-demo-capture-lesson1.json,
//   run 1, turns 1-2, Claude Sonnet, recorded 2026-10-07), the student's turn included.
// - Between <!-- HOME-MODES:START --> and <!-- HOME-MODES:END -->: the modes chapter (section#modes)
//   and the sticky phone's free-chat screen. The question and Merc's three replies are
//   docs/marketing-home/modes.json (real, unedited replies from the 2026-11-07 live demo); each
//   mode's name and blurb are the app's (NetworkingKit/Sources/ChatMode.swift) and its explainer
//   line is the app's mode sheet (ChatFeature/Sources/ModeDescription.swift).
//
// The script refuses to run if a source's shape changes (a reply loses its KEY or [Q], a quick
// check stops having three options, a mode's blurb becomes computed...), so the page can't drift
// from the app silently. Everything else on the homepage is hand-written; motion.js animates these
// blocks and never changes their words. Spec: docs/marketing-home-v2.md.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHECK = process.argv.includes('--check');
const PAGE = path.join(ROOT, 'marketing/index.html');
const SRC = {
  replay: 'ios/Packages/ChatFeature/Sources/LessonReplay.swift',
  curriculum: 'ios/Packages/CurriculumFeature/Sources/Curriculum.swift',
  capture: 'docs/evals/pacing-demo-capture-lesson1.json',
  modes: 'docs/marketing-home/modes.json',
  chatMode: 'ios/Packages/NetworkingKit/Sources/ChatMode.swift',
  modeSheet: 'ios/Packages/ChatFeature/Sources/ModeDescription.swift',
};
const read = (rel) => readFileSync(path.join(ROOT, rel), 'utf8');
const fail = (msg) => { console.error(`build-home: ${msg}`); process.exit(1); };
const expect = (cond, msg) => { if (!cond) fail(msg); };

const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const attr = (s) => esc(s).replace(/"/g, '&quot;');
/** The app's inline markdown (InlineMarkdown): **bold** and *italic*, nothing else. */
const md = (s) => esc(s)
  .replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
  .replace(/\*([^*\n]+)\*/g, '<em>$1</em>');
const plain = (s) => s.replace(/\*\*([^*\n]+)\*\*/g, '$1').replace(/\*([^*\n]+)\*/g, '$1');

// ---------- The recorded lesson (LessonReplay.swift) ----------

const replaySwift = read(SRC.replay);
const repliesAt = replaySwift.indexOf('static let replies: [String] = [');
expect(repliesAt >= 0, `no "static let replies: [String] = [" in ${SRC.replay}`);
/** Swift multi-line raw strings (#"""…"""#), dedented by their closing delimiter's indent. */
function rawStrings(src) {
  const out = [];
  const re = /#"""\n([\s\S]*?)\n([ \t]*)"""#/g;
  let m;
  while ((m = re.exec(src))) {
    const indent = m[2];
    out.push(m[1].split('\n').map((line) => {
      if (line.trim() === '') return '';
      expect(line.startsWith(indent), `${SRC.replay}: a line is indented less than its closing """`);
      return line.slice(indent.length);
    }).join('\n'));
    if (/^\s*\]/.test(src.slice(re.lastIndex).replace(/^,/, ''))) break;   // end of the array
  }
  return out;
}
const replies = rawStrings(replaySwift.slice(repliesAt));
expect(replies.length >= 2, `${SRC.replay}: expected at least two recorded replies, found ${replies.length}`);
expect(!replies[0].includes('\\('), `${SRC.replay}: reply 1 is interpolated; it must be the recording, verbatim`);

const paras = (s) => s.split(/\n{2,}/).map((p) => p.trim()).filter(Boolean);
const r1 = paras(replies[0]);
const rule = r1.indexOf('---');
expect(rule > 0, `${SRC.replay}: reply 1 no longer opens with a hook before a --- rule`);
const hook = r1.slice(0, rule);
expect(hook.every((p) => !/^\[|^---/.test(p) && !p.includes('\n')), `${SRC.replay}: reply 1's hook isn't plain paragraphs any more`);
const keys = [...replies[0].matchAll(/\[KEY\]([\s\S]*?)\[\/KEY\]/g)];
expect(keys.length === 1, `${SRC.replay}: reply 1 should have exactly one [KEY] line, has ${keys.length}`);
const key = keys[0][1].trim();
expect(!key.includes('\n'), `${SRC.replay}: reply 1's [KEY] spans lines`);
const qs = [...replies[0].matchAll(/\[Q\]\n([\s\S]*?)\n\[\/Q\]/g)];
expect(qs.length === 1, `${SRC.replay}: reply 1 should have exactly one [Q] check, has ${qs.length}`);
const qLines = qs[0][1].split('\n').map((l) => l.trim());
expect(qLines.length === 5, `${SRC.replay}: the [Q] check should be a stem, A) B) C) and ANS:, found ${qLines.length} lines`);
const stem = qLines[0];
const options = qLines.slice(1, 4).map((l, i) => {
  const m = /^([A-C])\) (.+)$/.exec(l);
  expect(m && m[1] === 'ABC'[i], `${SRC.replay}: quick-check option ${'ABC'[i]} isn't "${'ABC'[i]}) …": ${l}`);
  return m[2];
});
const ansM = /^ANS: ([A-C])$/.exec(qLines[4]);
expect(ansM, `${SRC.replay}: the quick check's last line isn't "ANS: X"`);
const answer = 'ABC'.indexOf(ansM[1]);
// Where the excerpt cuts: everything between the hook and the KEY, and between the KEY and the [Q].
const keyAt = replies[0].indexOf('[KEY]');
const qAt = replies[0].indexOf('[Q]');
expect(replies[0].indexOf('---') < keyAt && keyAt < qAt, `${SRC.replay}: reply 1 isn't hook, ---, …, [KEY], …, [Q] any more`);
const reply2 = paras(replies[1]);
const reply2First = reply2[0];
expect(reply2.length > 1 && !/^\[/.test(reply2First), `${SRC.replay}: reply 2 doesn't open with a plain paragraph`);
// The app answers a tapped check with "I picked B) <option>" (BlockCards.swift CheckQuizCard).
const studentTurn = `I picked ${'ABC'[answer]}) ${options[answer]}`;

// Provenance: the replay is the recording, word for word, and so is the student's tap.
const capture = JSON.parse(read(SRC.capture));
const turns = capture?.perRun?.[0]?.results?.[0]?.replies;
expect(Array.isArray(turns) && turns.length >= 2, `${SRC.capture}: run 1's turns are missing`);
expect(turns[0].raw === replies[0], `${SRC.replay}: reply 1 is no longer the recording in ${SRC.capture} (run 1, turn 1), verbatim`);
expect(turns[1].raw === replies[1], `${SRC.replay}: reply 2 is no longer the recording in ${SRC.capture} (run 1, turn 2), verbatim`);
expect(turns[1].user === studentTurn, `${SRC.capture}: the student's recorded tap is "${turns[1].user}", not "${studentTurn}"`);

// The lesson header (CurriculumLessonView: "UNIT 01 · LESSON 1 OF 4", the title beside Done).
const curriculum = read(SRC.curriculum);
const titleM = /id: "u1_l1", number: 1,\s*title: "([^"\\]+)"/.exec(curriculum);
expect(titleM, `${SRC.curriculum}: no literal title for u1_l1`);
const lessonTitle = titleM[1];
const inUnit = new Set(curriculum.match(/id: "u1_l\d+"/g) || []).size;
expect(inUnit >= 1, `${SRC.curriculum}: no Unit 1 lessons`);
const eyebrow = `UNIT 01 · LESSON 1 OF ${inUnit}`;

// ---------- The modes (modes.json + the app's mode copy) ----------

const modesJson = read(SRC.modes);
const modes = JSON.parse(modesJson);
expect(modes.provenance?.edited === false, `${SRC.modes}: provenance.edited must be false (replies are unedited)`);
expect(typeof modes.question === 'string' && typeof modes.caption === 'string', `${SRC.modes}: question and caption are required`);
const chatMode = read(SRC.chatMode);
const modeSheet = read(SRC.modeSheet);
/** `case .<id>: return "<literal>"` inside `var <name>: String {…}` of ChatMode.swift. */
function modeString(name, id) {
  const block = new RegExp(`var ${name}: String \\{([\\s\\S]*?)\\n    \\}`).exec(chatMode);
  expect(block, `${SRC.chatMode}: no "var ${name}: String"`);
  const m = new RegExp(`case \\.${id}: return "([^"\\\\]+)"`).exec(block[1]);
  expect(m, `${SRC.chatMode}: ${name} for .${id} isn't a literal any more`);
  return m[1];
}
const MODE_IDS = ['socratic', 'debate', 'discussion'];
// Each mode's explainer line is its display line, ending on the headline
// rule's italic periwinkle turn; these are the words that turn (a suffix of
// the app's own sentence, so a copy change in the app stops the build).
const TURN = {
  socratic: 'instead of handing you the answer.',
  debate: 'it pushes the other.',
  discussion: 'not teaching you.',
};
const modeList = MODE_IDS.map((id) => {
  const sheet = new RegExp(`\\.${id}: ModeDescription\\(([\\s\\S]*?)\\n        \\)`).exec(modeSheet);
  expect(sheet, `${SRC.modeSheet}: no catalog entry for .${id}`);
  const purpose = /purpose: "([^"\\]+)"/.exec(sheet[1]);
  expect(purpose, `${SRC.modeSheet}: .${id}'s purpose isn't a literal any more`);
  const reply = modes.replies?.[id];
  expect(Array.isArray(reply) && reply.length, `${SRC.modes}: no reply for ${id}`);
  reply.forEach((b) => expect((typeof b.p === 'string') !== Array.isArray(b.ul), `${SRC.modes}: ${id}: each block is {p} or {ul}`));
  expect(purpose[1].endsWith(` ${TURN[id]}`), `${SRC.modeSheet}: .${id}'s purpose no longer ends "${TURN[id]}"; update TURN`);
  return { id, name: modeString('displayName', id), blurb: modeString('blurb', id), purpose: purpose[1], reply };
});

// ---------- Icons (drawn after the app's SF Symbols) ----------

const ico = (cls, body, vb = '0 0 24 24') => `<svg class="${cls}" viewBox="${vb}" focusable="false">${body}</svg>`;
const ICON = {
  signal: ico('ph-i-signal', '<rect x="1" y="14" width="4" height="6" rx="1.2"/><rect x="7" y="10.5" width="4" height="9.5" rx="1.2"/><rect x="13" y="7" width="4" height="13" rx="1.2"/><rect x="19" y="3.5" width="4" height="16.5" rx="1.2"/>'),
  wifi: ico('ph-i-wifi', '<path d="M12 19.6 15 16.3a4.4 4.4 0 0 0-6 0Z"/><path d="M5.6 12.9a9.2 9.2 0 0 1 12.8 0l-1.9 2.1a6.4 6.4 0 0 0-9 0Z"/><path d="M2 9.3a14.3 14.3 0 0 1 20 0l-1.9 2.1a11.5 11.5 0 0 0-16.2 0Z"/>'),
  battery: ico('ph-i-battery', '<rect x="1" y="6.5" width="19" height="11" rx="3.2" fill="none" stroke="currentColor" stroke-width="1.3" opacity=".45"/><rect x="2.8" y="8.3" width="15.4" height="7.4" rx="1.8"/><path d="M21.4 10.2v3.6a1.9 1.9 0 0 0 0-3.6Z" opacity=".45"/>', '0 0 24 24'),
  bulb: ico('ph-i-card', '<path d="M12 2.5a6.6 6.6 0 0 0-3.9 11.9c.7.5 1.1 1.3 1.1 2.1v.7h5.6v-.7c0-.8.4-1.6 1.1-2.1A6.6 6.6 0 0 0 12 2.5Z"/><rect x="9.2" y="18.6" width="5.6" height="1.8" rx=".9"/><rect x="10" y="21" width="4" height="1.6" rx=".8"/>'),
  ask: ico('ph-i-ask', '<path d="M5 3h14a3 3 0 0 1 3 3v9a3 3 0 0 1-3 3h-6l-5 4v-4H5a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3Z"/><path d="M9.6 8.4a2.5 2.5 0 1 1 3.4 2.3c-.6.3-1 .8-1 1.4v.4" fill="none" stroke="#121641" stroke-width="1.9" stroke-linecap="round"/><circle cx="12" cy="15.2" r="1.15" fill="#121641"/>'),
  check: ico('ph-i-check', '<circle cx="12" cy="12" r="10"/><path d="m7.6 12.3 3 3 5.8-6.2" fill="none" stroke="#121641" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>'),
  photo: ico('ph-i-photo', '<rect x="2.5" y="4.5" width="19" height="15" rx="2.6" fill="none" stroke="currentColor" stroke-width="2"/><circle cx="8.6" cy="9.6" r="1.8"/><path d="M4 18.5 9.6 13l3.5 3.4 2.6-2.5 4.8 4.6Z"/>'),
  send: ico('ph-i-send', '<path d="M12 18.5V6m-5.5 5.4L12 5.9l5.5 5.5" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>'),
  more: ico('ph-i-more', '<path d="M4 6.5h16M4 10.5h10M4 14.5h16M4 18.5h10" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/>'),
  gear: ico('ph-i-top', '<path d="M12 8.6a3.4 3.4 0 1 0 0 6.8 3.4 3.4 0 0 0 0-6.8Z" fill="none" stroke="currentColor" stroke-width="1.7"/><path d="M10.3 2.8h3.4l.5 2.5 1.6.9 2.4-.9 1.7 2.9-1.9 1.7v1.9l1.9 1.7-1.7 2.9-2.4-.9-1.6.9-.5 2.5h-3.4l-.5-2.5-1.6-.9-2.4.9-1.7-2.9 1.9-1.7v-1.9L4 8.2l1.7-2.9 2.4.9 1.6-.9Z" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/>'),
  home: ico('ph-i-top', '<path d="M3.5 11 12 3.8l8.5 7.2M6 9v11h4.4v-6h3.2v6H18V9" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round"/>'),
  tabChat: ico('ph-i-tab', '<path d="M3 4.5h12a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H9l-4 3.2v-3.2H3a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2Z"/><path d="M19 8.5h2a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2h-1v3l-3.6-3H12a2 2 0 0 1-2-2" opacity=".75"/>'),
  tabHistory: ico('ph-i-tab', '<path d="M4.2 12a8 8 0 1 1 2.4 5.7" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><path d="M1.6 10.2 4.2 13l2.9-2.6" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><path d="M12 7.5V12l3 2" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>'),
  tabNew: ico('ph-i-tab', '<path d="M11 4.5H6a2.5 2.5 0 0 0-2.5 2.5v11A2.5 2.5 0 0 0 6 20.5h11a2.5 2.5 0 0 0 2.5-2.5v-5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><path d="m18.6 3.2 2.2 2.2-8.6 8.6-3 .8.8-3Z"/>'),
  tabBook: ico('ph-i-tab', '<path d="M2 5.5c3.4-1.3 6.6-1.1 9.2.7v14c-2.6-1.6-5.8-1.8-9.2-.6Z"/><path d="M22 5.5c-3.4-1.3-6.6-1.1-9.2.7v14c2.6-1.6 5.8-1.8 9.2-.6Z"/>'),
};

const STATUS = `<div class="ph-status"><span class="ph-time">9:41</span><span class="ph-island"></span><span class="ph-sys">${ICON.signal}${ICON.wifi}${ICON.battery}</span></div>`;
const CUT = (n) => `<p class="ph-cut" data-ph="cut${n}">[…]</p>`;

// ---------- HOME-HERO ----------

const heroSources = [replies[0], replies[1], lessonTitle, String(inUnit)].join('\n\u0000\n');
const heroSha = createHash('sha256').update(heroSources).digest('hex');
const I = '              ';   // the block's indent in index.html
// The whole phone is one aria-hidden picture; its words reach screen readers
// once, through the transcript after it.
const heroScreen = [
  `<div class="phone phone--hero" aria-hidden="true" data-hero-phone>`,
  `  <div class="phone-screen ph-lesson" data-ph-lesson>`,
  `    ${STATUS}`,
  `    <div class="ph-lesson-head"><div><p class="ph-eyebrow">${esc(eyebrow)}</p><p class="ph-title">${esc(lessonTitle)}</p></div><span class="ph-done">Done</span></div>`,
  `    <div class="ph-thread" data-ph-thread>`,
  `      <div class="ph-scroll" data-ph-scroll>`,
  `        <p class="ph-who" data-ph="who"><span class="ph-live"></span>Merc</p>`,
  `        <div class="ph-bubble" data-ph="bubble"><span class="ph-bubble-bg" data-ph="bg"></span>`,
  ...hook.map((p) => `          <p data-ph-stream>${md(p)}</p>`),
  `          ${CUT(1)}`,
  `          <div class="ph-key" data-ph="key"><p class="ph-card-label">${ICON.bulb}KEY IDEA</p><p>${md(key)}</p></div>`,
  `          ${CUT(2)}`,
  `          <div class="ph-quiz" data-ph="quiz">`,
  `            <p class="ph-stem">${ICON.ask}<span>${md(stem)}</span></p>`,
  ...options.map((o, i) => (i === answer
    ? `            <p class="ph-opt ph-opt--right" data-ph="opt"><span class="ph-opt-graded" data-ph="graded"></span><span class="ph-tap" data-ph="tap"></span><b class="ph-letter"><span>${'ABC'[i]}</span><span class="ph-letter-ok" data-ph="ok">${'ABC'[i]}</span></b><span class="ph-opt-text">${md(o)}</span><span class="ph-mark" data-ph="mark">${ICON.check}</span></p>`
    : `            <p class="ph-opt" data-ph="opt"><b class="ph-letter"><span>${'ABC'[i]}</span></b><span class="ph-opt-text">${md(o)}</span></p>`)),
  `          </div>`,
  `        </div>`,
  `        <p class="ph-student" data-ph="student">${md(studentTurn)}</p>`,
  `        <p class="ph-who" data-ph="who"><span class="ph-live"></span>Merc</p>`,
  `        <div class="ph-bubble" data-ph="bubble"><span class="ph-bubble-bg" data-ph="bg"></span>`,
  `          <p data-ph-stream>${md(reply2First)}</p>`,
  `          ${CUT(3)}`,
  `        </div>`,
  `      </div>`,
  `    </div>`,
  `    <div class="ph-composer">${ICON.photo}<span class="ph-field">Type your answer…</span><span class="ph-send">${ICON.send}</span></div>`,
  `  </div>`,
  `</div>`,
  `<div class="sr-only">`,
  `  <p>The lesson on the phone, as text (an excerpt; […] marks where the reply goes on):</p>`,
  `  <ol>`,
  `    <li>Merc: ${hook.map(md).join(' ')} […] Key idea: ${md(key)} […] Quick check: ${md(stem)} ${options.map((o, i) => `${'ABC'[i]}) ${md(o)}`).join(' ')}</li>`,
  `    <li>Student: ${md(studentTurn)}</li>`,
  `    <li>Merc: ${md(reply2First)} […]</li>`,
  `  </ol>`,
  `</div>`,
];
const heroBlock = `<!-- HOME-HERO:START -->
${I}<!-- Generated by scripts/build-home.mjs from ${SRC.replay} (the recorded Unit 1, Lesson 1 session) and ${SRC.curriculum} (sources sha256 ${heroSha}). Do not edit by hand. -->
${heroScreen.map((l) => I + l).join('\n')}
${I}<!-- HOME-HERO:END -->`;

// ---------- HOME-MODES ----------

const modesSources = [modesJson, ...modeList.map((m) => `${m.id}|${m.name}|${m.blurb}|${m.purpose}`)].join('\n\u0000\n');
const modesSha = createHash('sha256').update(modesSources).digest('hex');
const AVATAR = '<img class="ph-avatar" src="/assets/brand/merc-avatar.svg" alt="" width="32" height="26" />';
const replyHtml = (blocks, pre) => blocks.map((b) => (b.p !== undefined
  ? `${pre}<p>${md(b.p)}</p>`
  : `${pre}<ul>${b.ul.map((li) => `<li>${md(li)}</li>`).join('')}</ul>`)).join('\n');
const pills = (on) => modeList.map((m) => `<span class="ph-pill${m.id === on ? ' is-on' : ''}" data-ph-pill="${m.id}">${esc(m.name)}</span>`).join('');
const M = '      ';   // indent of the film's children in index.html
const modesLines = [
  `<div class="film-phone" aria-hidden="true" data-film-phone>`,
  `  <div class="film-phone-stick">`,
  `    <div class="phone phone--film">`,
  `      <div class="phone-screen ph-chat" data-ph-chat>`,
  `        ${STATUS}`,
  `        <div class="ph-top">${ICON.gear}${ICON.home}</div>`,
  `        <div class="ph-pills" data-ph-pills><span class="ph-pills-bg"><i></i><i></i><i></i></span><span class="ph-pill-on" data-ph-pill-on></span>${pills(modeList[0].id)}</div>`,
  `        <div class="ph-chat-thread">`,
  `          <p class="ph-student ph-student--chat">${md(modes.question)}</p>`,
  `          <div class="ph-replies">`,
  ...modeList.flatMap((m) => [
    `            <div class="ph-reply" data-ph-reply="${m.id}">`,
    `              <div class="ph-row">${AVATAR}<div class="ph-bubble ph-bubble--chat"><span class="ph-typing" data-ph-typing><i></i><i></i><i></i></span>`,
    replyHtml(m.reply, '                '),
    `              </div></div>`,
    `              <span class="ph-chip">${ICON.more}Explain more</span>`,
    `            </div>`,
  ]),
  `          </div>`,
  `        </div>`,
  `        <div class="ph-composer ph-composer--chat">${ICON.photo}<span class="ph-field">Ask Mercurius…</span><span class="ph-send">${ICON.send}</span></div>`,
  `        <div class="ph-tabs"><span class="is-on">${ICON.tabChat}Chat</span><span>${ICON.tabHistory}History</span><span>${ICON.tabNew}New Chat</span><span>${ICON.tabBook}Curriculum</span></div>`,
  `      </div>`,
  `      <div class="phone-screen ph-shots" data-ph-shots></div>`,
  `    </div>`,
  `  </div>`,
  `</div>`,
  ``,
  `<section id="modes" class="section film-ch modes-ch" aria-labelledby="modes-heading">`,
  `  <div class="container film-col">`,
  // The title card (v3 story: a viewport-tall box its head sticks in; a plain wrapper otherwise).
  `    <div class="ch-title">`,
  `      <header class="ch-head">`,
  `        <p class="ch-num" aria-hidden="true">02</p>`,
  `        <p class="eyebrow">Three modes</p>`,
  `        <h2 id="modes-heading" class="section-title">One question. Three <em>conversations.</em></h2>`,
  `        <p class="section-sub">${esc(modes.caption)}</p>`,
  `      </header>`,
  `    </div>`,
  `    <ol class="mode-list" role="list">`,
  ...modeList.flatMap((m) => [
    `      <li class="mode-block" data-mode-block="${m.id}">`,
    `        <div class="mode-text">`,
    `          <h3 class="mode-name">${esc(m.name)}</h3>`,
    `          <p class="mode-blurb">${esc(m.blurb)}</p>`,
    `          <p class="mode-purpose">${esc(m.purpose.slice(0, -TURN[m.id].length))}<em>${esc(TURN[m.id])}</em></p>`,
    `        </div>`,
    `        <div class="mode-chat">`,
    `          <div class="mode-pills" aria-hidden="true">${pills(m.id)}</div>`,
    `          <ol class="mode-thread" aria-label="${attr(`${m.name} mode: the question, and Merc’s real reply`)}">`,
    `            <li class="mc-student"><span class="sr-only">Student: </span>${md(modes.question)}</li>`,
    `            <li class="mc-merc">${AVATAR.replace('ph-avatar', 'mc-avatar')}<div class="mc-bubble"><span class="sr-only">Merc: </span>`,
    replyHtml(m.reply, '              '),
    `            </div></li>`,
    `          </ol>`,
    `        </div>`,
    `      </li>`,
  ]),
  `    </ol>`,
  `  </div>`,
  `</section>`,
];
const modesBlock = `<!-- HOME-MODES:START -->
${M}<!-- Generated by scripts/build-home.mjs from ${SRC.modes} (real, unedited replies), ${SRC.chatMode} and ${SRC.modeSheet} (sources sha256 ${modesSha}). Do not edit by hand. -->
${modesLines.map((l) => (l ? M + l : '')).join('\n')}
${M}<!-- HOME-MODES:END -->`;

// ---------- Write ----------

const before = readFileSync(PAGE, 'utf8');
let after = before;
for (const [name, block] of [['HOME-HERO', heroBlock], ['HOME-MODES', modesBlock]]) {
  const found = after.match(new RegExp(`<!-- ${name}:START -->[\\s\\S]*?<!-- ${name}:END -->`, 'g'));
  if (!found || found.length !== 1) fail(`marketing/index.html needs exactly one <!-- ${name}:START --> … <!-- ${name}:END --> pair`);
  after = after.replace(found[0], () => block);
}
if (CHECK) {
  if (after !== before) fail('marketing/index.html is out of date (run node scripts/build-home.mjs)');
  console.log(`build-home: up to date with ${SRC.replay}, ${SRC.modes} and the app's mode copy`);
} else if (after === before) {
  console.log('build-home: marketing/index.html unchanged');
} else {
  writeFileSync(PAGE, after);
  console.log('build-home: wrote the hero phone and the modes chapter into marketing/index.html');
}
