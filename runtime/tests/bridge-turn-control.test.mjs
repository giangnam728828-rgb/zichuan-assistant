// Turn pause/resume routes: pure unit tests over a fake engine seam. No live host.
//   node --test runtime/tests/bridge-turn-control.test.mjs
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { test } from 'node:test';
import { createTurnControl, turnControlUnavailable } from '../bridge/dsh-go-bridge/lib/turns.js';

const ROOT = '/dsh-go/v1/turns';

const jsonReq = (body) => {
  const req = new EventEmitter();
  req.resume = () => {};
  req.method = 'POST';
  req.url = ROOT;
  process.nextTick(() => {
    req.emit('data', Buffer.from(JSON.stringify(body)));
    req.emit('end');
  });
  return req;
};
const bareReq = (method = 'GET') => {
  const req = new EventEmitter();
  req.resume = () => {};
  req.method = method;
  req.url = ROOT;
  process.nextTick(() => req.emit('end'));
  return req;
};
const readBody = (req, limit) => new Promise((resolve, reject) => {
  const chunks = [];
  req.on('data', (chunk) => chunks.push(chunk));
  req.on('end', () => resolve(Buffer.concat(chunks)));
  req.on('error', reject);
});
const send = (res, status, body) => {
  res.status = status;
  res.body = body;
  res.sent = true;
};

const fixture = (agents) => {
  const ctx = { get: (name) => (name === 'agents' ? agents : undefined) };
  return createTurnControl(ctx, { readBody, send });
};

const call = async (control, req, path) => {
  const res = { sent: false };
  const handled = await control.handle(req, res, path);
  return { handled, ...res };
};

const fakeAgent = (status, turn) => {
  const calls = { cancel: [], followup: [] };
  return {
    status,
    phase: { kind: status, turn, lastTurn: turn },
    cancel: (cause, options) => calls.cancel.push({ cause, options }),
    followup: (message) => calls.followup.push(message),
    calls,
  };
};

test('capability read answers supported with pause and resume', async () => {
  const control = fixture(new Map());
  const { handled, status, body } = await call(control, bareReq(), ROOT);
  assert.equal(handled, true);
  assert.equal(status, 200);
  assert.deepEqual(body, { supported: true, version: 1, pause: true, resume: true });
});

test('capability route refuses non-GET', async () => {
  const control = fixture(new Map());
  const { status } = await call(control, bareReq('POST'), ROOT);
  assert.equal(status, 405);
});

test('pause commits a pause point and cancels with the paused-by-user hook, keeping the inbox', async () => {
  const agent = fakeAgent('running', 7);
  const control = fixture(new Map([['s1', agent]]));
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  assert.equal(status, 200);
  assert.deepEqual(body, { paused: true, sessionId: 's1', turn: 7 });
  assert.equal(agent.calls.cancel.length, 1);
  assert.deepEqual(agent.calls.cancel[0].cause, { kind: 'hook', reason: 'paused-by-user' });
  assert.deepEqual(agent.calls.cancel[0].options, { keepInbox: true });
});

test('pause refuses a session the engine does not have attached', async () => {
  const control = fixture(new Map());
  const { status, body } = await call(control, jsonReq({ sessionId: 'nope' }), `${ROOT}/pause`);
  assert.equal(status, 404);
  assert.equal(body.error.code, 'session-not-found');
});

test('pause refuses an idle agent instead of inventing a pause point', async () => {
  const agent = fakeAgent('idle', 0);
  const control = fixture(new Map([['s1', agent]]));
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  assert.equal(status, 409);
  assert.equal(body.error.code, 'turn-not-running');
  assert.equal(agent.calls.cancel.length, 0);
});

test('resume wakes the agent with one synthetic turn-resume note naming the paused turn', async () => {
  const agent = fakeAgent('running', 3);
  const control = fixture(new Map([['s1', agent]]));
  await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  agent.status = 'idle';
  agent.phase.kind = 'idle';
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/resume`);
  assert.equal(status, 200);
  assert.deepEqual(body, { resumed: true, sessionId: 's1', fromTurn: 3, turn: 4 });
  assert.equal(agent.calls.followup.length, 1);
  const note = agent.calls.followup[0];
  assert.equal(note.role, 'user');
  assert.equal(note.source.kind, 'turn-resume');
  assert.equal(note.source.pausedTurn, 3);
  assert.ok(note.content[0].text.includes('接着写'));
  assert.ok(note.content[0].text.includes('不要重复'));
  assert.ok(note.id.length > 0);
});

test('resume without a pause point is a 404, not a silent re-prompt', async () => {
  const agent = fakeAgent('idle', 2);
  const control = fixture(new Map([['s1', agent]]));
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/resume`);
  assert.equal(status, 404);
  assert.equal(body.error.code, 'turn-pause-expired');
  assert.equal(agent.calls.followup.length, 0);
});

test('resume refuses while the agent is running', async () => {
  const agent = fakeAgent('running', 5);
  const control = fixture(new Map([['s1', agent]]));
  await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/resume`);
  assert.equal(status, 409);
  assert.equal(body.error.code, 'turn-not-paused');
  assert.equal(agent.calls.followup.length, 0);
});

test('one pause point resumes exactly once', async () => {
  const agent = fakeAgent('running', 9);
  const control = fixture(new Map([['s1', agent]]));
  await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  agent.status = 'idle';
  agent.phase.kind = 'idle';
  const first = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/resume`);
  assert.equal(first.status, 200);
  const second = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/resume`);
  assert.equal(second.status, 404);
  assert.equal(second.body.error.code, 'turn-pause-expired');
  assert.equal(agent.calls.followup.length, 1);
});

test('malformed bodies are refused before the engine is touched', async () => {
  const agent = fakeAgent('running', 1);
  const control = fixture(new Map([['s1', agent]]));
  for (const body of [{}, { sessionId: 's1', extra: 1 }, { sessionId: '' }, '["s1"]']) {
    const { status } = await call(control, jsonReq(body), `${ROOT}/pause`);
    assert.equal(status, 400, JSON.stringify(body));
  }
  assert.equal(agent.calls.cancel.length, 0);
});

test('a missing agents seam answers 503 through the unavailable probe', async () => {
  const control = createTurnControl({ get: () => undefined }, { readBody, send });
  const { status, body } = await call(control, jsonReq({ sessionId: 's1' }), `${ROOT}/pause`);
  assert.equal(status, 503);
  assert.equal(body.error.code, 'unavailable');
  assert.deepEqual(turnControlUnavailable({ url: `${ROOT}/pause` }), {
    error: { code: 'unavailable', message: 'Turn control is not installed on this host.' },
  });
  assert.equal(turnControlUnavailable({ url: '/other' }), undefined);
});

test('routes outside turn control stay unhandled', async () => {
  const control = fixture(new Map());
  const { handled } = await call(control, bareReq(), '/dsh-go/v1/other');
  assert.equal(handled, false);
});
