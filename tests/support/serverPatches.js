'use strict';

// Loaded into a test server before server.js (NODE_OPTIONS=--require …), for
// what no request can bring about:
//   TEST_SLOW_SAVE_MS     every assistant message is saved this much later, so
//                         a test can see what reached the student before that
//   TEST_ANSWER_LIMITS    "<first token ms>,<total ms>": the answer calls'
//                         time limits (lib/callConfig: 20 s and 45 s)
//   TEST_MODEL_STUB       "http://127.0.0.1:<port>": the real SDK, with a made-up
//                         key, against the test's own stand-in for the API

const path = require('node:path');

const ROOT = path.join(__dirname, '..', '..');

if (process.env.TEST_MODEL_STUB) {
  if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(process.env.TEST_MODEL_STUB)) throw new Error('TEST_MODEL_STUB must be on 127.0.0.1');
  Object.assign(process.env, { ANTHROPIC_MOCK: '', ANTHROPIC_API_KEY: 'made-up', ANTHROPIC_BASE_URL: process.env.TEST_MODEL_STUB });
}

const slowSaveMs = Number(process.env.TEST_SLOW_SAVE_MS) || 0;
if (slowSaveMs) {
  const db = require(path.join(ROOT, 'db.js'));
  const save = db.saveMessage;
  db.saveMessage = async function saveMessage(sessionId, role, ...rest) {
    if (role === 'assistant') await new Promise((r) => setTimeout(r, slowSaveMs));
    return save.call(this, sessionId, role, ...rest);
  };
}

if (process.env.TEST_ANSWER_LIMITS) {
  const [firstTokenMs, totalMs] = process.env.TEST_ANSWER_LIMITS.split(',').map(Number);
  const file = path.join(ROOT, 'lib', 'callConfig.js');
  const real = require(file);
  require.cache[file].exports = {
    ...real,
    callConfig: (type) => {
      const cfg = real.callConfig(type);
      return type.startsWith('answer') ? { ...cfg, timeouts: { firstTokenMs, totalMs } } : cfg;
    },
  };
}
