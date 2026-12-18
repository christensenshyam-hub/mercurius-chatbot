'use strict';

// lib/quotas for Daily Debate (plan §4.6, decision 5): a debate call is no
// turn and sits outside the session's and the network's usual dollars; it
// has its own network bucket, its own day's budget, a web sub-budget, and a
// per-network cap on web starts.

const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const quotas = require('../lib/quotas');

const SID = 'dd_quota_session_000001';
const IP = '10.0.0.1';

describe('quotas: the debate kinds', () => {
  beforeEach(() => quotas.__resetForTest());

  test('a debate call uses no chat turn and none of SESSION_DAILY_USD or IP_DAILY_USD', () => {
    quotas.configure({ SESSION_DAILY_CHAT_TURNS: 1, SESSION_DAILY_USD: 0.5, IP_DAILY_USD: 1 });
    for (let i = 0; i < 5; i++) quotas.record({ sessionId: SID, ip: IP, kind: 'debate', usd: 0.2, counted: true });
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'chat' }).ok, true, 'chat still open');
    const snap = quotas.snapshot();
    assert.equal(snap.sessions.totals.chatTurns, 0);
    assert.equal(snap.sessions.totals.usd, 0);
    assert.equal(snap.ips.usd, 0);
    assert.equal(snap.debate.usd, 1);
  });

  test("a session's spent chat dollars and turns don't refuse a debate call", () => {
    quotas.configure({ SESSION_DAILY_CHAT_TURNS: 0, SESSION_DAILY_USD: 0, IP_DAILY_USD: 0 });
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'debate' }).ok, true);
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'debate_web' }).ok, true);
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'chat' }).ok, false);
  });

  test("the network's own debate bucket (IP_DAILY_DEBATE_USD)", () => {
    quotas.configure({ IP_DAILY_DEBATE_USD: 0.3 });
    quotas.record({ sessionId: SID, ip: IP, kind: 'debate', usd: 0.3 });
    const v = quotas.check({ sessionId: 'other_session_00001', ip: IP, kind: 'debate' });
    assert.deepEqual([v.status, v.error, v.scope, v.reason], [429, 'daily_limit', 'ip', 'ip_debate_usd']);
    assert.match(v.message, /network/);
    assert.match(v.message, /cellular data, or try again tomorrow/);
    assert.equal(quotas.check({ sessionId: SID, ip: '10.0.0.2', kind: 'debate' }).ok, true, 'another network is fine');
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'chat' }).ok, true, "the school's lessons are untouched");
  });

  test('the day\'s debate budget, and the web sub-budget inside it', () => {
    quotas.configure({ DAILY_DEBATE_BUDGET_USD: 1, DAILY_DEBATE_WEB_BUDGET_USD: 0.25 });
    quotas.record({ sessionId: SID, ip: IP, kind: 'debate_web', usd: 0.25 });
    let v = quotas.check({ sessionId: SID, ip: '10.9.9.9', kind: 'debate_web' });
    assert.deepEqual([v.status, v.error, v.scope], [503, 'debate_budget', 'web']);
    assert.equal(quotas.check({ sessionId: SID, ip: '10.9.9.9', kind: 'debate' }).ok, true, 'the app plays on');
    quotas.record({ sessionId: SID, ip: '10.9.9.8', kind: 'debate', usd: 0.75 });
    v = quotas.check({ sessionId: SID, ip: '10.9.9.7', kind: 'debate' });
    assert.deepEqual([v.error, v.scope], ['debate_budget', 'global']);
    assert.deepEqual(quotas.debateState(), { day: quotas.snapshot().day, usd: 1, webUsd: 0.25, budgetUsd: 1, webBudgetUsd: 0.25, exhausted: true, webExhausted: true });
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'chat' }).ok, true, 'chat is not on the debate budget');
  });

  test('in-flight caps still apply to debate calls', () => {
    quotas.configure({ MAX_INFLIGHT: 1 });
    quotas.acquire(IP);
    assert.equal(quotas.check({ sessionId: SID, ip: '10.0.0.3', kind: 'debate' }).error, 'busy');
    quotas.release(IP);
  });

  test('web starts per network (IP_DAILY_DEBATE_WEB_STARTS, default 3), with an undo', () => {
    for (let i = 0; i < 3; i++) assert.equal(quotas.noteWebDebateStart(IP).ok, true);
    const v = quotas.noteWebDebateStart(IP);
    assert.deepEqual([v.status, v.error, v.scope, v.reason], [429, 'daily_limit', 'ip', 'web_debate_starts']);
    quotas.forgetWebDebateStart(IP);
    assert.equal(quotas.noteWebDebateStart(IP).ok, true);
    assert.equal(quotas.noteWebDebateStart('10.0.0.9').ok, true);
  });

  test('restart read-back: the session\'s debate rows stay out of its dollars; the network\'s and the day\'s come back', () => {
    quotas.configure({ SESSION_DAILY_USD: 0.5, IP_DAILY_DEBATE_USD: 1, IP_DAILY_DEBATE_WEB_STARTS: 2, DAILY_DEBATE_BUDGET_USD: 2 });
    quotas.hydrateSession(SID, [{ kind: 'debate', count: 5, usd: 3 }, { kind: 'chat', count: 1, usd: 0.1 }]);
    assert.equal(quotas.check({ sessionId: SID, ip: null, kind: 'chat' }).ok, true, 'debate dollars are not chat dollars');
    assert.equal(quotas.snapshot().sessions.totals.chatTurns, 1);
    quotas.hydrateIp(IP, { usd: 0, debateUsd: 1, webDebateStarts: 2 });
    assert.equal(quotas.check({ sessionId: SID, ip: IP, kind: 'debate' }).reason, 'ip_debate_usd');
    assert.equal(quotas.noteWebDebateStart(IP).ok, false);
    assert.equal(quotas.hydrateDebate({ usd: 2, webUsd: 0 }), true);
    assert.equal(quotas.check({ sessionId: SID, ip: '10.1.1.1', kind: 'debate' }).error, 'debate_budget');
    assert.equal(quotas.hydrateDebate({ usd: 0.5 }), true);
    assert.equal(quotas.debateState().usd, 2, 'a read-back only raises');
    assert.equal(quotas.hydrateDebate({ usd: 9 }, { day: '1999-01-01' }), false, "another day's read is dropped");
  });
});
