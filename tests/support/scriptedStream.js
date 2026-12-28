'use strict';

// A stand-in for claudeCall.streamMessage in tests that mount a route with
// stubbed deps: the event surface the practice items route reads ('text',
// 'message', 'error', 'abort', 'end', abort(), releaseLedger()), in the
// SDK's order ('abort' and 'error' are followed by 'end'). Synthetic only.
//
//   scriptedStream(() => Promise<string>, { signal })
//
// The reply arrives as one 'text' event when `produce` resolves; a rejection
// is an 'error'. An abort (the stream's own abort() or `signal`) before
// then emits 'abort' and drops the reply, as the SDK does.

const { EventEmitter } = require('node:events');

function scriptedStream(produce, { signal = null, stopReason = 'end_turn' } = {}) {
  const s = new EventEmitter();
  let over = false;
  const end = () => { if (!over) { over = true; s.emit('end'); } };
  s.abort = () => {
    if (over) return;
    s.emit('abort', new Error('Request was aborted.'));
    end();
  };
  s.releaseLedger = () => {};
  if (signal) {
    if (signal.aborted) queueMicrotask(() => s.abort());
    else signal.addEventListener('abort', () => s.abort(), { once: true });
  }
  Promise.resolve()
    .then(produce)
    .then((text) => {
      if (over) return;
      const t = typeof text === 'string' ? text : JSON.stringify(text);
      if (t) s.emit('text', t, t);
      s.emit('message', { stop_reason: stopReason, content: [{ type: 'text', text: t }] });
      end();
    }, (err) => {
      if (over) return;
      s.emit('error', err);
      end();
    });
  return s;
}

module.exports = { scriptedStream };
