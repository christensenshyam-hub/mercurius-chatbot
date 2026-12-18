'use strict';

// Preload for a spawned test server (node --require): the quota re-check
// claudeCall makes when it admits a model call (beginCall) refuses every
// session whose id starts with REFUSED_PREFIX, while the route's early gate
// still lets it through. That is the narrow race in production (another
// request used the last turn during the route's DB awaits), made
// deterministic for tests/refusalLedgerRoute.test.js.

const path = require('node:path');

const quotas = require(path.join(__dirname, '..', '..', 'lib', 'quotas.js'));

const REFUSED_PREFIX = 'sess_atadmit_';
const check = quotas.check;
quotas.check = function refuseAtAdmission(input) {
  const sid = input && input.sessionId;
  if (typeof sid === 'string' && sid.startsWith(REFUSED_PREFIX) && /\bbeginCall\b/.test(new Error().stack || '')) {
    return {
      ok: false,
      status: 429,
      error: 'daily_limit',
      scope: 'session',
      reason: 'chat_turns',
      message: "You've reached today's limit. Come back tomorrow!",
    };
  }
  return check.apply(this, arguments);
};
