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
