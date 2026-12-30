import test from 'node:test';
import assert from 'node:assert/strict';
import { handle, mintInstallToken, resetRequestsForTests, verifyInstallToken } from '../src/handler.mjs';
import { consume, remaining, resetForTests } from '../src/quota.mjs';
import { workerTick } from '../src/sync.mjs';
import { assertPublicHttpUrl } from '../src/ssrf.mjs';

function req(method, url, { token, body } = {}) {
  return {
    method,
    url,
    headers: token ? { authorization: `Bearer ${token}` } : {},
    body: body || {},
    async *[Symbol.asyncIterator]() {},
  };
}

test('health reports configured keys without leaking values', async () => {
  const out = await handle(req('GET', '/health'));
  const body = JSON.parse(out.body);
  assert.equal(out.status, 200);
  assert.equal(body.ok, true);
  assert.equal(typeof body.keys.exa, 'boolean');
});

test('install token round-trips and rejects tampering', () => {
  const token = mintInstallToken('abc123');
  assert.equal(verifyInstallToken(token), 'abc123');
  assert.equal(verifyInstallToken(token + 'x'), null);
});

test('Device registration never accepts a workspace identifier as a login', async () => {
  async function register(installId) {
    const result = await handle(req('POST','/v1/install',{body:{installId}}));
    return JSON.parse(result.body);
  }
  const secret = 'a'.repeat(43);
  const first = await register(secret);
  assert.notEqual(first.installId,secret);
  assert.equal(verifyInstallToken(first.token),first.installId);
  assert.equal((await register(secret)).installId,first.installId);
  assert.notEqual((await register(first.installId)).installId,first.installId);
});

test('Companion mode denies paid, publishing and account operations', async () => {
  const before = process.env.GATEWAY_COMPANION_ONLY;
  process.env.GATEWAY_COMPANION_ONLY = '1';
  try {
    const token = mintInstallToken('private-device');
    for (const tool of ['publish','account_read','search','worker_tick','job_enqueue','adapter_render']) {
      const result = await handle(req('POST','/v1/tool',{token,body:{tool,args:{kind:'brief'}}}));
      assert.equal(result.status,403);
    }
    assert.equal((await handle(req('POST','/v1/chat',{token}))).status,403);
    assert.equal((await handle(req('GET','/oauth/callback'))).status,403);
    assert.equal((await handle(req('POST','/v1/tool',{token,body:{tool:'pair_status'}}))).status,200);
    assert.deepEqual(JSON.parse((await handle(req('GET','/health'))).body).keys,{});
  } finally {
    if (before == null) delete process.env.GATEWAY_COMPANION_ONLY;
    else process.env.GATEWAY_COMPANION_ONLY=before;
  }
});

test('tool calls require an install token', async () => {
  const out = await handle(req('POST', '/v1/tool', { body: { tool: 'search', args: { query: 'roman bridges' } } }));
  assert.equal(out.status, 401);
});

test('oauth start fails closed without a client id', async () => {
  const token = mintInstallToken('oauth-test');
  const out = await handle(req('POST', '/v1/tool', { token, body: { tool: 'oauth_start', args: { provider: 'youtube' } } }));
  const body = JSON.parse(out.body);
  assert.equal(body.ok, false);
  assert.match(body.error, /client id/i);
});

test('oauth start uses S256 PKCE and the configured redirect', async () => {
  process.env.GOOGLE_CLIENT_ID = 'google-client';
  process.env.GOOGLE_CLIENT_SECRET = 'google-secret';
  process.env.OAUTH_REDIRECT_URL = 'https://gateway.example/oauth/callback';
  const token = mintInstallToken('oauth-pkce');
  const out = await handle(req('POST', '/v1/tool', { token, body: { tool: 'oauth_start', args: { provider: 'youtube' } } }));
  const body = JSON.parse(out.body);
  assert.equal(body.ok, true);
  assert.match(body.url, /code_challenge_method=S256/);
  assert.match(body.url, /gateway.example/);
  assert.equal(body.url.includes('google-secret'), false);
  delete process.env.GOOGLE_CLIENT_ID;
  delete process.env.GOOGLE_CLIENT_SECRET;
});

test('adapter failure asks for consent before switching', async () => {
  const token = mintInstallToken('adapter-test');
  const held = await handle(req('POST', '/v1/tool', { token, body: { tool: 'adapter_render', args: { simulateFailure: true } } }));
  const heldBody = JSON.parse(held.body);
  assert.equal(heldBody.needsConsent, true);
  const switched = await handle(req('POST', '/v1/tool', { token, body: { tool: 'adapter_render', args: { simulateFailure: true, consentSwitch: true } } }));
  assert.equal(JSON.parse(switched.body).switched, true);
});

test('pairing and worker complete a queued brief', async () => {
  const token = mintInstallToken('pair-test');
  const started = JSON.parse((await handle(req('POST', '/v1/tool', { token, body: { tool: 'pair_start', args: { device: 'windows' } } }))).body);
  assert.equal(started.ok, true);
  const phone = mintInstallToken('pair-phone');
  const paired = JSON.parse((await handle(req('POST', '/v1/tool', { token: phone, body: { tool: 'pair_complete', args: { code: started.code, device: 'android' } } }))).body);
  assert.equal(paired.ok, true);
  await handle(req('POST', '/v1/tool', { token, body: { tool: 'job_enqueue', args: { kind: 'brief' } } }));
  const tick = JSON.parse((await handle(req('POST', '/v1/tool', { token, body: { tool: 'worker_tick', args: {} } }))).body);
  assert.equal(tick.ran >= 1, true);
});

test('sync keeps the newer version and reports a conflict', async () => {
  const token = mintInstallToken('sync-test');
  await handle(req('POST', '/v1/tool', { token, body: { tool: 'sync_push', args: { records: { note: { version: 2, hash: 'a', text: 'morning' } } } } }));
  const conflict = JSON.parse((await handle(req('POST', '/v1/tool', { token, body: { tool: 'sync_push', args: { records: { note: { version: 1, hash: 'b', text: 'night' } } } } }))).body);
  assert.equal(conflict.conflicts.length, 1);
  assert.equal(conflict.records.note.text, 'morning');
});

const call = async (token, tool, args = {}) =>
  JSON.parse((await handle(req('POST', '/v1/tool', { token, body: { tool, args } }))).body);

test('a paired phone reads the desktop records and a brief built from them', async () => {
  const pc = mintInstallToken('brief-pc');
  const phone = mintInstallToken('brief-phone');
  const stranger = mintInstallToken('brief-stranger');
  const { code } = await call(pc, 'pair_start');
  assert.equal((await call(pc, 'pair_complete', { code })).ok, false);
  assert.equal((await call(phone, 'pair_complete', { code })).ok, true);
  assert.equal((await call(stranger, 'pair_complete', { code })).ok, false);
  const now = Date.parse('2030-05-02T04:00:00Z');
  await call(pc, 'sync_push', { records: { 'brief/snapshot': { version: 1, hash: 'a', data: {
    enabled: true, dailyMinute: 540, utcOffsetMinutes: 330, syncedAt: '2030-05-01T16:30:00Z',
    counts: { projects: 1, tasks: 2, approvals: 1 },
    tasks: [{ text: 'Record opening', due: '2030-05-02' }, { text: 'Send invoice', due: '2030-05-01' }],
    projects: [{ name: 'Roads of Rome', status: '33% complete' }],
  } } } });
  assert.equal(workerTick({ now: Date.parse('2030-05-02T03:00:00Z') }).ran, 0);
  assert.equal(workerTick({ now }).ran, 1);
  assert.equal(workerTick({ now: now + 60000 }).ran, 0);
  const [job] = (await call(phone, 'job_list')).jobs;
  assert.equal(job.installId, undefined);
  assert.match(job.result.body, /Overdue\n• Send invoice/);
  assert.match(job.result.body, /Due today\n• Record opening/);
  assert.match(job.result.body, /Roads of Rome — 33% complete/);
  assert.match(job.result.body, /last sync · 2030-05-01 22:00/);
  assert.equal((await call(stranger, 'job_list')).jobs.length, 0);
  await call(phone, 'pair_remove');
  assert.equal((await call(phone, 'job_list')).jobs.length, 0);
});

test('disconnecting the PC cancels its unused pairing codes', async () => {
  const pc = mintInstallToken('cancel-pc');
  const phone = mintInstallToken('cancel-phone');
  const { code } = await call(pc, 'pair_start');
  await call(pc, 'pair_remove');
  assert.equal((await call(phone, 'pair_complete', { code })).ok, false);
});

test('a malformed snapshot does not stop briefs for other devices', async () => {
  const bad = mintInstallToken('bad-snapshot');
  const good = mintInstallToken('good-snapshot');
  const now = Date.parse('2031-05-02T12:00:00Z');
  const push = (token, data) => call(token, 'sync_push', {
    records: { 'brief/snapshot': { version: 1, hash: 'a', data: { enabled: true, dailyMinute: 540, ...data } } },
  });
  await push(bad, { utcOffsetMinutes: 'soon', syncedAt: '+275760-09-13T00:00:00Z', tasks: [null], projects: 'x' });
  await push(good, { utcOffsetMinutes: 0, syncedAt: '2031-05-02T08:00:00Z' });
  workerTick({ now });
  assert.equal((await call(good, 'job_list')).jobs[0].status, 'completed');
});

test('a brief without synced data fails instead of inventing one', async () => {
  const token = mintInstallToken('brief-empty');
  await call(token, 'job_enqueue', { kind: 'brief' });
  workerTick();
  const [job] = (await call(token, 'job_list')).jobs;
  assert.equal(job.status, 'failed');
  assert.match(job.result.error, /not synced/);
});

test('pairing stops guesses after ten wrong codes', async () => {
  const pc = mintInstallToken('guess-pc');
  const guesser = mintInstallToken('guess-phone');
  const { code } = await call(pc, 'pair_start');
  for (let i = 0; i < 10; i += 1) await call(guesser, 'pair_complete', { code: 'nope' });
  assert.match((await call(guesser, 'pair_complete', { code })).error, /Too many/);
});

test('quota refuses after the cap', () => {
  resetForTests();
  const id = 'quota-test';
  const cap = remaining(id).caps.search;
  consume(id, 'search', cap);
  assert.throws(() => consume(id, 'search', 1), /quota/i);
});

test('ssrf blocks loopback', async () => {
  await assert.rejects(() => assertPublicHttpUrl('http://127.0.0.1/'), /non-public|Local/);
});

test('the PC-off brief keeps its local time through a clock change', async () => {
  const token = mintInstallToken('pc-clock-change');
  const { status } = await handle(req('POST', '/v1/tool', {
    token,
    body: { tool: 'sync_push', args: { records: { 'brief/snapshot': { version: 1, hash: 'c', data: {
      enabled: true, dailyMinute: 540, utcOffsetMinutes: -300, syncedAt: '2032-03-13T20:00:00Z', tasks: [],
      clockChanges: [{ at: Date.parse('2032-03-14T07:00:00Z'), utcOffsetMinutes: -240 }],
    } } } } },
  }));
  assert.equal(status, 200);
  const mine = (now) => workerTick({ now }).jobs.filter((j) => j.installId === 'pc-clock-change').length;
  assert.equal(mine(Date.parse('2032-03-14T12:59:00Z')), 0);
  assert.equal(mine(Date.parse('2032-03-14T13:01:00Z')), 1);
});

test('two devices exchange changes without overwriting or reviving anything', async () => {
  const pc = mintInstallToken('share-pc');
  const phone = mintInstallToken('share-phone');
  const { code } = await call(pc, 'pair_start');
  await call(phone, 'pair_complete', { code });
  const swap = (token, args) => call(token, 'sync_exchange', args);

  const first = await swap(pc, { push: { 'task/a': { data: { text: 'Film' } }, 'approval/p': { data: { status: 'pending' } } } });
  assert.deepEqual(first.accepted, { 'task/a': 1, 'approval/p': 2 });
  assert.deepEqual(first.changes, {});
  const seen = await swap(phone, { since: 0 });
  assert.equal(seen.changes['task/a'].data.text, 'Film');

  // A phone cannot rewrite an approval, only answer it.
  const forged = await swap(phone, { epoch: seen.epoch, since: 2, push: { 'approval/p': { base: 2, data: { status: 'approved' } } } });
  assert.deepEqual(forged.refused, ['approval/p']);

  const edit = { epoch: seen.epoch, since: 2, push: { 'task/a': { base: 1, data: { text: 'Film indoors' } } } };
  assert.equal((await swap(phone, edit)).accepted['task/a'], 3);
  assert.equal((await swap(phone, edit)).accepted['task/a'], 3, 'the same change twice stays one');
  const late = await swap(pc, { epoch: seen.epoch, since: 2, push: { 'task/a': { base: 1, data: { text: 'Film outside' } } } });
  assert.equal(late.conflicts['task/a'].data.text, 'Film indoors');

  const gone = await swap(pc, { epoch: seen.epoch, since: 3, push: { 'task/a': { base: 3, deleted: true } } });
  const revive = await swap(phone, { epoch: seen.epoch, since: 3, push: { 'task/a': { base: 3, data: { text: 'Back' } } } });
  assert.deepEqual(revive.conflicts['task/a'], { rev: gone.accepted['task/a'], deleted: true });

  assert.equal((await call(phone, 'sync_erase')).ok, false);
  assert.equal((await call(pc, 'sync_erase')).ok, true);
  const after = await swap(phone, { epoch: seen.epoch, since: 4, push: { 'task/b': { data: { text: 'Old' } } } });
  assert.equal(after.reset, true);
  assert.deepEqual(after.changes, {});

  await call(phone, 'pair_remove');
  assert.deepEqual((await swap(phone, { since: 0 })).changes, {}, 'an unlinked phone reads nothing');
});

async function withModel(run) {
  const keep = { fetch: globalThis.fetch, key: process.env.OPENAI_API_KEY, xai: process.env.XAI_API_KEY };
  let calls = 0;
  let fail = false;
  delete process.env.XAI_API_KEY;
  process.env.OPENAI_API_KEY = 'test-key';
  globalThis.fetch = async (_url, init) => {
    calls += 1;
    if (fail) return { ok: false, status: 500, json: async () => ({ error: { message: 'model down' } }) };
    await new Promise((r) => setTimeout(r, 5));
    const prompt = JSON.parse(init.body).messages[0].content;
    return { ok: true, json: async () => ({ choices: [{ message: { content: `reply ${calls} to ${prompt}` } }] }) };
  };
  resetRequestsForTests();
  resetForTests();
  try {
    await run({ calls: () => calls, fail: (v) => { fail = v; } });
  } finally {
    globalThis.fetch = keep.fetch;
    if (keep.key === undefined) delete process.env.OPENAI_API_KEY; else process.env.OPENAI_API_KEY = keep.key;
    if (keep.xai !== undefined) process.env.XAI_API_KEY = keep.xai;
  }
}

const chat = async (token, body) => {
  const out = await handle(req('POST', '/v1/chat', { token, body }));
  return { status: out.status, ...JSON.parse(out.body) };
};

test('a chat request delivered twice is answered once and charged once', async () => {
  await withModel(async (model) => {
    const token = mintInstallToken('idem-a');
    const before = remaining('idem-a').remaining.chat;
    const first = await chat(token, { prompt: 'hello', requestId: 'req-00000001' });
    const again = await chat(token, { requestId: 'req-00000001', prompt: 'hello' });
    assert.equal(first.text, again.text);
    assert.equal(again.repeated, true);
    assert.equal(first.requestId, 'req-00000001');
    assert.equal(model.calls(), 1);
    assert.equal(before - remaining('idem-a').remaining.chat, 1);
  });
});

test('two deliveries at the same moment share one run', async () => {
  await withModel(async (model) => {
    const token = mintInstallToken('idem-b');
    const [a, b] = await Promise.all([
      chat(token, { prompt: 'hello', requestId: 'req-00000002' }),
      chat(token, { prompt: 'hello', requestId: 'req-00000002' }),
    ]);
    assert.equal(a.text, b.text);
    assert.equal(model.calls(), 1);
  });
});

test('the same id with other input, or from another install, never reuses a result', async () => {
  await withModel(async (model) => {
    const a = mintInstallToken('idem-c');
    const b = mintInstallToken('idem-d');
    const first = await chat(a, { prompt: 'hello', requestId: 'req-00000003' });
    const changed = await chat(a, { prompt: 'something else', requestId: 'req-00000003' });
    assert.equal(changed.status, 409);
    assert.equal(changed.text, undefined);
    const other = await chat(b, { prompt: 'hello', requestId: 'req-00000003' });
    assert.equal(other.status, 200);
    assert.notEqual(other.text, first.text);
    assert.equal(other.repeated, undefined);
    assert.equal(model.calls(), 2);
  });
});

test('a known failure can be tried again with the same id, and a bad id is refused', async () => {
  await withModel(async (model) => {
    const token = mintInstallToken('idem-e');
    model.fail(true);
    const failed = await chat(token, { prompt: 'hello', requestId: 'req-00000004' });
    assert.equal(failed.ok, false);
    model.fail(false);
    const ok = await chat(token, { prompt: 'hello', requestId: 'req-00000004' });
    assert.equal(ok.ok, true);
    assert.equal((await chat(token, { prompt: 'hello', requestId: 'x y' })).status, 400);
    const plain = await chat(token, { prompt: 'hello' });
    assert.equal(plain.requestId, undefined);
  });
});

// The tool route, with a stand-in for the platform. Nothing real is posted.
async function withPlatform(run) {
  const keepFetch = globalThis.fetch;
  let posts = 0;
  let mode = 'ok';
  globalThis.fetch = async () => {
    if (mode === 'refuse') return { ok: false, status: 403, json: async () => ({ detail: 'Not allowed.' }) };
    posts += 1;
    if (mode === 'drop') throw new TypeError('socket closed');
    return { ok: true, json: async () => ({ data: { id: `post-${posts}` } }) };
  };
  resetRequestsForTests();
  try {
    await run({ posts: () => posts, mode: (v) => { mode = v; } });
  } finally {
    globalThis.fetch = keepFetch;
  }
}

const tool = async (token, body) => {
  const out = await handle(req('POST', '/v1/tool', { token, body }));
  return { status: out.status, ...JSON.parse(out.body) };
};
const post = (requestId, text = 'Hello') => ({
  tool: 'publish',
  requestId,
  args: { provider: 'x', accessToken: 'synthetic-token', body: text },
});

test('a tool call that posts, delivered twice, posts once and returns the same receipt', async () => {
  await withPlatform(async (platform) => {
    const token = mintInstallToken('tool-a');
    const first = await tool(token, post('publish-0001'));
    const again = await tool(token, post('publish-0001'));
    assert.equal(first.receipt.id, 'post-1');
    assert.equal(again.receipt.id, 'post-1');
    assert.equal(again.repeated, true);
    assert.equal(platform.posts(), 1);
    // Positive control: a new id is a new post.
    assert.equal((await tool(token, post('publish-0002'))).receipt.id, 'post-2');
  });
});

test('the same tool id with other input, another install or another owner reuses nothing', async () => {
  await withPlatform(async (platform) => {
    const a = mintInstallToken('tool-b');
    const b = mintInstallToken('tool-c');
    await tool(a, post('publish-0003'));
    const changed = await tool(a, post('publish-0003', 'Other words'));
    assert.equal(changed.status, 409);
    assert.equal(changed.receipt, undefined);
    const other = await tool(b, post('publish-0003'));
    assert.equal(other.receipt.id, 'post-2');
    assert.equal(other.repeated, undefined);
    // The install becomes a linked phone of another PC: its old id is no longer its own.
    const code = (await tool(mintInstallToken('tool-pc'), { tool: 'pair_start', args: {} })).code;
    assert.equal((await tool(a, { tool: 'pair_complete', args: { code } })).ok, true);
    const moved = await tool(a, post('publish-0003'));
    assert.equal(moved.status, 409);
    assert.equal(platform.posts(), 2);
    await tool(a, { tool: 'pair_remove', args: {} });
  });
});

test('a post with no answer from the platform is unknown and is not sent again under its id', async () => {
  await withPlatform(async (platform) => {
    const token = mintInstallToken('tool-d');
    platform.mode('drop');
    const lost = await tool(token, post('publish-0004'));
    assert.equal(lost.ok, false);
    assert.equal(lost.outcomeUnknown, true);
    platform.mode('ok');
    const again = await tool(token, post('publish-0004'));
    assert.equal(again.outcomeUnknown, true);
    assert.equal(platform.posts(), 1);
  });
});

test('a post the platform refused did nothing and may be tried again with the same id', async () => {
  await withPlatform(async (platform) => {
    const token = mintInstallToken('tool-e');
    platform.mode('refuse');
    const refused = await tool(token, post('publish-0005'));
    assert.equal(refused.ok, false);
    assert.equal(refused.outcomeUnknown, undefined);
    platform.mode('ok');
    assert.equal((await tool(token, post('publish-0005'))).receipt.id, 'post-1');
    assert.equal(platform.posts(), 1);
  });
});

test('after a gateway restart a finished post returns its receipt and an unfinished one is unknown', async () => {
  await withPlatform(async (platform) => {
    const token = mintInstallToken('tool-f');
    await tool(token, post('publish-0006'));
    let release;
    const keepFetch = globalThis.fetch;
    globalThis.fetch = () => new Promise((resolve) => { release = () => resolve({ ok: true, json: async () => ({ data: { id: 'late' } }) }); });
    const hanging = tool(token, post('publish-0007'));
    await new Promise((r) => setTimeout(r, 5));
    resetRequestsForTests(); // The process forgets everything it held in memory.
    globalThis.fetch = keepFetch;
    const done = await tool(token, post('publish-0006'));
    assert.equal(done.receipt.id, 'post-1');
    assert.equal(done.repeated, true);
    const cut = await tool(token, post('publish-0007'));
    assert.equal(cut.outcomeUnknown, true);
    assert.equal((await tool(token, post('publish-0007', 'Other words'))).status, 409);
    assert.equal(platform.posts(), 1);
    release();
    await hanging;
  });
});

test('a tool call without an id runs as before, and a read with an id is answered once', async () => {
  await withPlatform(async () => {
    const token = mintInstallToken('tool-g');
    const one = await tool(token, { tool: 'pair_start', args: {} });
    const two = await tool(token, { tool: 'pair_start', args: {} });
    assert.notEqual(one.code, two.code);
    const first = await tool(token, { tool: 'pair_start', args: {}, requestId: 'pairing-0001' });
    const again = await tool(token, { tool: 'pair_start', args: {}, requestId: 'pairing-0001' });
    assert.equal(first.code, again.code);
  });
});

test('a chat id is not reused after the install is linked to another owner', async () => {
  await withModel(async (model) => {
    const token = mintInstallToken('idem-f');
    await chat(token, { prompt: 'hello', requestId: 'req-00000009' });
    const code = (await tool(mintInstallToken('idem-pc'), { tool: 'pair_start', args: {} })).code;
    await tool(token, { tool: 'pair_complete', args: { code } });
    const moved = await chat(token, { prompt: 'hello', requestId: 'req-00000009' });
    assert.equal(moved.status, 409);
    assert.equal(moved.text, undefined);
    assert.equal(model.calls(), 1);
    await tool(token, { tool: 'pair_remove', args: {} });
  });
});
