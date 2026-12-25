import test from 'node:test';
import assert from 'node:assert/strict';
import { handle, mintInstallToken, verifyInstallToken } from '../src/handler.mjs';
import { consume, remaining, resetForTests } from '../src/quota.mjs';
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
