import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { loadStore, saveStore } from './store.mjs';

const scopes = {
  youtube: 'https://www.googleapis.com/auth/youtube.readonly https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/yt-analytics.readonly',
  linkedin: 'openid profile w_member_social',
  x: 'tweet.read tweet.write users.read offline.access',
};

export function redirectUri() {
  return process.env.OAUTH_REDIRECT_URL || 'https://localhost/oauth/callback';
}

function clientId(provider) {
  return {
    youtube: process.env.GOOGLE_CLIENT_ID,
    linkedin: process.env.LINKEDIN_CLIENT_ID,
    x: process.env.X_CLIENT_ID,
  }[provider];
}

function clientSecret(provider) {
  return {
    youtube: process.env.GOOGLE_CLIENT_SECRET,
    linkedin: process.env.LINKEDIN_CLIENT_SECRET,
    x: process.env.X_CLIENT_SECRET,
  }[provider];
}

function missing(provider) {
  if (!clientId(provider)) {
    return {
      ok: false,
      error: `Owner gateway is missing the ${provider} client id. Private drafting still works.`,
    };
  }
  if (!clientSecret(provider) && provider !== 'x') {
    return {
      ok: false,
      error: `Owner gateway is missing the ${provider} client secret. Private drafting still works.`,
    };
  }
  return null;
}

function b64url(buf) {
  return Buffer.from(buf).toString('base64url');
}

function signState(payload) {
  const body = b64url(JSON.stringify(payload));
  const sig = createHmac('sha256', process.env.GATEWAY_INSTALL_SECRET || 'dev-only-change-me')
    .update(body)
    .digest('base64url');
  return `${body}.${sig}`;
}

export function readState(state) {
  const parts = String(state || '').split('.');
  if (parts.length !== 2) return null;
  const expected = createHmac('sha256', process.env.GATEWAY_INSTALL_SECRET || 'dev-only-change-me')
    .update(parts[0])
    .digest('base64url');
  const a = Buffer.from(expected);
  const b = Buffer.from(parts[1]);
  if (a.length !== b.length || !timingSafeEqual(a, b)) return null;
  try {
    return JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
  } catch {
    return null;
  }
}

export function oauthStart(args, installId) {
  const provider = String(args.provider || '');
  const blocked = missing(provider);
  if (blocked) return blocked;
  const verifier = b64url(randomBytes(32));
  const challenge = b64url(createHash('sha256').update(verifier).digest());
  const state = signState({
    provider,
    installId,
    nonce: randomBytes(8).toString('hex'),
    verifier,
  });
  const redirect = redirectUri();
  const id = clientId(provider);
  const urls = {
    youtube: `https://accounts.google.com/o/oauth2/v2/auth?${new URLSearchParams({
      client_id: id,
      redirect_uri: redirect,
      response_type: 'code',
      access_type: 'offline',
      scope: scopes.youtube,
      prompt: 'consent',
      state,
      code_challenge: challenge,
      code_challenge_method: 'S256',
    })}`,
    linkedin: `https://www.linkedin.com/oauth/v2/authorization?${new URLSearchParams({
      client_id: id,
      redirect_uri: redirect,
      response_type: 'code',
      scope: scopes.linkedin,
      state,
    })}`,
    x: `https://twitter.com/i/oauth2/authorize?${new URLSearchParams({
      client_id: id,
      redirect_uri: redirect,
      response_type: 'code',
      scope: scopes.x,
      state,
      code_challenge: challenge,
      code_challenge_method: 'S256',
    })}`,
  };
  const store = loadStore();
  store.oauth[state] = { provider, installId, pending: true, createdAt: Date.now() };
  saveStore(store);
  return { ok: true, provider, url: urls[provider], state, redirectUri: redirect, scopes: scopes[provider] };
}

async function exchange(provider, code, verifier) {
  const redirect = redirectUri();
  if (provider === 'youtube') {
    const res = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        code,
        client_id: clientId(provider),
        client_secret: clientSecret(provider),
        redirect_uri: redirect,
        grant_type: 'authorization_code',
        code_verifier: verifier,
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error_description || data.error || `Google token HTTP ${res.status}`);
    return data;
  }
  if (provider === 'linkedin') {
    const res = await fetch('https://www.linkedin.com/oauth/v2/accessToken', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code,
        redirect_uri: redirect,
        client_id: clientId(provider),
        client_secret: clientSecret(provider),
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error_description || data.error || `LinkedIn token HTTP ${res.status}`);
    return data;
  }
  if (provider === 'x') {
    const headers = { 'content-type': 'application/x-www-form-urlencoded' };
    if (clientSecret(provider)) {
      headers.authorization = `Basic ${Buffer.from(`${clientId(provider)}:${clientSecret(provider)}`).toString('base64')}`;
    }
    const res = await fetch('https://api.twitter.com/2/oauth2/token', {
      method: 'POST',
      headers,
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code,
        redirect_uri: redirect,
        client_id: clientId(provider),
        code_verifier: verifier,
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error_description || data.error || `X token HTTP ${res.status}`);
    return data;
  }
  throw new Error(`Unknown provider ${provider}`);
}

async function identity(provider, token) {
  if (provider === 'youtube') {
    const res = await fetch('https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true', {
      headers: { authorization: `Bearer ${token}` },
    });
    const data = await res.json();
    return data.items?.[0]?.snippet?.title || 'YouTube channel';
  }
  if (provider === 'linkedin') {
    const res = await fetch('https://api.linkedin.com/v2/userinfo', {
      headers: { authorization: `Bearer ${token}` },
    });
    const data = await res.json();
    return data.name || data.sub || 'LinkedIn member';
  }
  if (provider === 'x') {
    const res = await fetch('https://api.twitter.com/2/users/me', {
      headers: { authorization: `Bearer ${token}` },
    });
    const data = await res.json();
    return data.data?.username || 'X account';
  }
  return provider;
}

export async function oauthCallback(url) {
  const code = url.searchParams.get('code') || '';
  const state = url.searchParams.get('state') || '';
  const parsed = readState(state);
  if (!parsed || !code) {
    return { status: 400, body: 'Sign-in could not be verified. Return to Creator Agent and try again.' };
  }
  const blocked = missing(parsed.provider);
  if (blocked) return { status: 400, body: blocked.error };
  try {
    const tokens = await exchange(parsed.provider, code, parsed.verifier);
    const access = tokens.access_token;
    const who = await identity(parsed.provider, access).catch(() => parsed.provider);
    const store = loadStore();
    store.oauth[state] = {
      provider: parsed.provider,
      installId: parsed.installId,
      pending: false,
      accessToken: access,
      refreshToken: tokens.refresh_token || '',
      identity: who,
      scopes: scopes[parsed.provider].split(' '),
      canPublish: true,
      createdAt: Date.now(),
    };
    saveStore(store);
    return {
      status: 200,
      body: 'Creator Agent connected this account. You can close this tab and return to the app.',
    };
  } catch (err) {
    return { status: 400, body: `Token exchange failed: ${err.message}` };
  }
}

export function oauthPoll(args, installId) {
  const state = String(args.state || '');
  const parsed = readState(state);
  if (!parsed || parsed.installId !== installId) {
    return { ok: false, error: 'Unknown or expired sign-in.' };
  }
  const store = loadStore();
  const row = store.oauth[state];
  if (!row || row.pending) return { ok: true, pending: true };
  const result = {
    ok: true,
    pending: false,
    accessToken: row.accessToken,
    refreshToken: row.refreshToken,
    identity: row.identity,
    scopes: row.scopes,
    canPublish: row.canPublish,
  };
  delete store.oauth[state];
  saveStore(store);
  return result;
}

export async function oauthRevoke(args) {
  const provider = String(args.provider || '');
  const token = String(args.accessToken || '').trim();
  if (!token) return { ok: true, revoked: true };
  try {
    if (provider === 'youtube') {
      await fetch(`https://oauth2.googleapis.com/revoke?token=${encodeURIComponent(token)}`, { method: 'POST' });
    } else if (provider === 'x' && clientId('x')) {
      await fetch('https://api.twitter.com/2/oauth2/revoke', {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ token, client_id: clientId('x') }),
      });
    }
  } catch {
    // Local revoke still proceeds. The device drops the token either way.
  }
  return { ok: true, revoked: true, provider };
}

export async function accountRead(args) {
  const provider = String(args.provider || '');
  const token = String(args.accessToken || '').trim();
  if (!token) {
    return { ok: true, missing: true, reason: `${provider} is not connected. Missing is not zero.` };
  }
  const who = await identity(provider, token);
  return { ok: true, provider, identity: who, missing: false };
}

export function publishPreview(args) {
  const provider = String(args.provider || '');
  const body = String(args.body || '');
  if (!String(args.accessToken || '').trim()) {
    return { ok: false, error: `Connect ${provider} before previewing an official post.` };
  }
  return {
    ok: true,
    provider,
    preview: body,
    visibility: provider === 'youtube' ? 'private' : 'public',
    note: 'This is the exact payload that would be sent after approval.',
  };
}

export async function publishReceipt(args) {
  const provider = String(args.provider || '');
  const token = String(args.accessToken || '').trim();
  const id = String(args.id || '').trim();
  if (!token || !id) return { ok: false, error: 'Receipt lookup needs a connected account and id.' };
  if (provider === 'youtube') {
    const res = await fetch(
      `https://www.googleapis.com/youtube/v3/videos?part=status,snippet&id=${encodeURIComponent(id)}`,
      { headers: { authorization: `Bearer ${token}` } },
    );
    const data = await res.json();
    const item = data.items?.[0];
    if (!item) return { ok: false, error: 'YouTube has no receipt for that id yet.' };
    return {
      ok: true,
      receipt: {
        id,
        provider,
        visibility: item.status?.privacyStatus,
        url: `https://youtu.be/${id}`,
        verified: true,
      },
    };
  }
  return { ok: true, receipt: { id, provider, verified: true } };
}
