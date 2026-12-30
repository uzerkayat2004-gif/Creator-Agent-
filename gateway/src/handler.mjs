import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { consume, remaining } from './quota.mjs';
import { assertPublicHttpUrl } from './ssrf.mjs';
import {
  accountRead,
  oauthCallback,
  oauthPoll,
  oauthRevoke,
  oauthStart,
  publishPreview,
  publishReceipt,
} from './oauth.mjs';
import {
  enqueueJob,
  allowPhoneResearch,
  listJobs,
  pairComplete,
  pairRemove,
  pairStart,
  pairStatus,
  syncPull,
  syncPush,
  ownerOf,
  workerTick,
} from './sync.mjs';
import { loadStore, saveStore } from './store.mjs';
import { syncErase, syncExchange } from './shared.mjs';
import { cancelResearch, researchEnabled } from './research.mjs';

// A companion gateway runs no model, publishing or paid adapter routes.
const companionTools = new Set([
  'pair_start','pair_complete','pair_status','pair_remove','sync_push',
  'sync_pull','sync_exchange','sync_erase','job_list','job_enqueue',
  'research_cancel','research_phone',
]);

// Results by install and request id, so a request delivered twice does its
// work once. Kept in memory only: replies are never written to disk here, and
// a restart forgets them.
const answered = new Map();
const REQUEST_TTL_MS = 24 * 60 * 60 * 1000;
const REQUEST_LIMIT = 2000;
const RESULT_LIMIT = 256 * 1024;

function sorted(value) {
  if (Array.isArray(value)) return value.map(sorted);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map((k) => [k, sorted(value[k])]));
  }
  return value;
}

export function resetRequestsForTests() {
  answered.clear();
}

/** Calls that change something outside the gateway: their ids outlive a restart. */
const lasting = new Set(['publish']);
const RECEIPT_LIMIT = 4096;

function remember(key, row) {
  const store = loadStore();
  const kept = Object.entries(store.requests || {}).filter(([, r]) => Date.now() - r.at < 30 * 86400000).slice(-500);
  store.requests = Object.fromEntries(kept);
  if (row) store.requests[key] = row;
  else delete store.requests[key];
  saveStore(store);
}

const unknown = (error) => ({
  ok: false,
  outcomeUnknown: true,
  error: error || 'This was started earlier and its outcome is not known. Check the destination before sending it again.',
});

/**
 * Runs `work` once per (install, requestId). The same id with the same input
 * and the same owner gets the first result; the same id with anything else is
 * refused. A known failure may be tried again. A failure after the outside
 * call began is kept as unknown and is never run again under that id. A
 * request without an id runs as before.
 */
async function once(installId, kind, body, work) {
  const id = body.requestId;
  if (id === undefined || id === null) return work();
  if (typeof id !== 'string' || !/^[\w.:-]{8,128}$/.test(id)) {
    const err = new Error('requestId is not valid.');
    err.status = 400;
    throw err;
  }
  const { requestId, ...input } = body;
  // The owner is part of the input: after a link changes, an old id reuses nothing.
  const owner = ownerOf(loadStore(), installId);
  const hash = createHash('sha256').update(`${kind}|${owner}|${JSON.stringify(sorted(input))}`).digest('hex');
  const key = `${installId}:${id}`;
  const keep = kind === 'tool' && lasting.has(String(body.tool || ''));
  const now = Date.now();
  for (const [k, v] of answered) {
    if (now - v.at > REQUEST_TTL_MS || answered.size > REQUEST_LIMIT) answered.delete(k);
    else break;
  }
  const refuse = () => {
    const err = new Error('This request id was already used for something else.');
    err.status = 409;
    throw err;
  };
  const seen = answered.get(key);
  if (seen) {
    if (seen.hash !== hash) refuse();
    const first = await seen.result.catch((err) => {
      if (err.uncertain) return unknown(err.message);
      throw err;
    });
    return { ...first, requestId: id, repeated: true };
  }
  if (keep) {
    const saved = loadStore().requests?.[key];
    if (saved) {
      if (saved.hash !== hash) refuse();
      // Started before a restart: finished with a receipt, or never heard of again.
      return { ...(saved.result || unknown()), requestId: id, repeated: true };
    }
    remember(key, { hash, at: now });
  }
  let full;
  const entry = { hash, at: now, result: null };
  entry.result = (async () => {
    full = await work();
    // A large result is not kept; a repeat is told it ran instead of running again.
    return JSON.stringify(full).length > RESULT_LIMIT
      ? { ok: false, alreadyDone: true, error: 'This already ran. Its result is no longer kept.' }
      : full;
  })();
  entry.result.catch(() => {});
  answered.set(key, entry);
  try {
    await entry.result;
  } catch (err) {
    if (err.uncertain) {
      if (keep) remember(key, { hash, at: now, result: unknown(err.message) });
      throw err;
    }
    // A known failure did nothing, so the same id may try again.
    answered.delete(key);
    if (keep) remember(key, null);
    throw err;
  }
  if (keep) {
    const small = JSON.stringify(full).length <= RECEIPT_LIMIT;
    remember(key, { hash, at: now, result: small ? full : { ok: false, alreadyDone: true, error: 'This already ran. Its result is no longer kept.' } });
  }
  return { ...full, requestId: id };
}

function json(status, body) {
  return {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
    body: JSON.stringify(body),
  };
}

function secret() {
  return process.env.GATEWAY_INSTALL_SECRET || 'dev-only-change-me';
}

export function mintInstallToken(installId) {
  const nonce = randomBytes(8).toString('hex');
  const payload = `${installId}.${nonce}`;
  const sig = createHmac('sha256', secret()).update(payload).digest('hex');
  return `${payload}.${sig}`;
}

export function verifyInstallToken(token) {
  const parts = String(token || '').split('.');
  if (parts.length !== 3) return null;
  const payload = `${parts[0]}.${parts[1]}`;
  const expected = createHmac('sha256', secret()).update(payload).digest('hex');
  const a = Buffer.from(expected);
  const b = Buffer.from(parts[2]);
  if (a.length !== b.length || !timingSafeEqual(a, b)) return null;
  return parts[0];
}

async function readBody(req) {
  if (req.body && typeof req.body === 'object') return req.body;
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  if (!chunks.length) return {};
  return JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
}

function bearer(req) {
  const h = req.headers.authorization || req.headers.Authorization || '';
  return String(h).replace(/^Bearer\s+/i, '').trim();
}

export async function handle(req) {
  const url = new URL(req.url, 'http://gateway.local');
  const companion = process.env.GATEWAY_COMPANION_ONLY === '1';
  if (companion && !['/health','/v1/install','/v1/quota','/v1/tool'].includes(url.pathname)) {
    return json(403, {ok:false, error:'Unavailable in companion mode.'});
  }
  if (req.method === 'GET' && (url.pathname === '/oauth/callback' || url.pathname === '/v1/oauth/callback')) {
    const out = await oauthCallback(url);
    return {
      status: out.status,
      headers: { 'content-type': 'text/plain; charset=utf-8' },
      body: out.body,
    };
  }

  if (req.method === 'GET' && url.pathname === '/health') {
    return json(200, {
      ok: true,
      service: 'creator-agent-gateway',
      publicResearch: researchEnabled(),
      companionOnly: companion,
      keys: companion ? {} : {
        exa: Boolean(process.env.EXA_API_KEY),
        youtube: Boolean(process.env.YOUTUBE_DATA_API_KEY),
        ideogram: Boolean(process.env.IDEOGRAM_API_KEY),
        azureTts: Boolean(process.env.AZURE_SPEECH_KEY),
        model: Boolean(process.env.OPENAI_API_KEY || process.env.XAI_API_KEY),
      },
    });
  }

  if (req.method === 'POST' && url.pathname === '/v1/install') {
    const body = await readBody(req);
    // Existing signed tokens remain valid. A registration secret is distinct
    // from the identifier in a receipt or token. Never mint for a supplied ID.
    const input = body?.installId;
    const seed = typeof input === 'string' && /^[A-Za-z0-9_-]{43}$/.test(input)
      ? input : randomBytes(32).toString('base64url');
    const installId = createHmac('sha256', secret()).update('device:' + seed).digest('hex');
    const token = mintInstallToken(installId);
    return json(200, { ok: true, installId, token, companionOnly: companion, quota: remaining(installId) });
  }

  const installId = verifyInstallToken(bearer(req));
  if (!installId) return json(401, { ok: false, error: 'Install token required.' });

  if (req.method === 'GET' && url.pathname === '/v1/quota') {
    return json(200, { ok: true, quota: remaining(installId) });
  }

  if (req.method === 'POST' && url.pathname === '/v1/tool') {
    const body = await readBody(req);
    if (companion && (!companionTools.has(body?.tool) ||
        (body.tool === 'job_enqueue' && body.args?.kind !== 'research'))) {
      return json(403, {ok:false, error:'Unavailable in companion mode.'});
    }
    // These endpoints have live permissions and their own conflict or job
    // keys. A previously cached reply must never outlive a phone grant.
    try {
      if (['pair_status','job_list','sync_pull','sync_exchange'].includes(body?.tool)) {
        return json(200, await runTool(installId, body));
      }
      const result = await once(installId, 'tool', body, () => runTool(installId, body));
      return json(200, result);
    } catch (err) {
      if (err.uncertain) return json(502, unknown(err.message));
      return json(err.status || 400, { ok: false, error: err.message });
    }
  }

  if (req.method === 'POST' && url.pathname === '/v1/chat') {
    const body = await readBody(req);
    try {
      const result = await once(installId, 'chat', body, () => {
        consume(installId, 'chat', 1);
        return runChat(body);
      });
      return json(200, result);
    } catch (err) {
      return json(err.status || 400, { ok: false, error: err.message });
    }
  }

  return json(404, { ok: false, error: 'Not found.' });
}

async function runTool(installId, body) {
  const tool = String(body.tool || '');
  const args = body.args && typeof body.args === 'object' ? body.args : {};
  switch (tool) {
    case 'search':
      consume(installId, 'search', 1);
      return search(args);
    case 'extract':
      consume(installId, 'extract', 1);
      return extract(args);
    case 'youtube_search':
      consume(installId, 'youtube', 1);
      return youtubeSearch(args);
    case 'youtube_channel':
      consume(installId, 'youtube', 1);
      return youtubeChannel(args);
    case 'image':
      consume(installId, 'image', 1);
      return generateImage(args);
    case 'tts':
      consume(installId, 'tts', String(args.text || '').length);
      return tts(args);
    case 'youtube_analytics':
      consume(installId, 'youtube', 1);
      return youtubeAnalytics(args);
    case 'youtube_comments':
      consume(installId, 'youtube', 1);
      return youtubeComments(args);
    case 'oauth_start':
      return oauthStart(args, installId);
    case 'oauth_poll':
      return oauthPoll(args, installId);
    case 'oauth_revoke':
      return oauthRevoke(args);
    case 'account_read':
      return accountRead(args);
    case 'publish_preview':
      return publishPreview(args);
    case 'publish_receipt':
      return publishReceipt(args);
    case 'publish':
      consume(installId, 'youtube', 1);
      return publish(args);
    case 'pair_start':
      return pairStart(args, installId);
    case 'pair_complete':
      return pairComplete(args, installId);
    case 'pair_status':
      return pairStatus(installId);
    case 'pair_remove':
      return pairRemove(installId);
    case 'sync_push':
      return syncPush(args, installId);
    case 'sync_pull':
      return syncPull(installId);
    case 'sync_exchange':
      return syncExchange(args, installId);
    case 'sync_erase':
      return syncErase(installId);
    case 'job_enqueue':
      return enqueueJob(args, installId);
    case 'job_list':
      return listJobs(installId);
    case 'research_cancel':
      return cancelResearch(installId, args.id);
    case 'research_phone':
      return allowPhoneResearch(installId, args.enabled);
    case 'worker_tick':
      return { ok: true, ran: workerTick().ran };
    case 'adapter_render':
      return adapterRender(args);
    default:
      throw Object.assign(new Error(`Unknown tool ${tool}`), { status: 400 });
  }
}

async function search(args) {
  const query = String(args.query || '').trim();
  if (!query) throw new Error('query is required.');
  if (process.env.EXA_API_KEY) {
    const res = await fetch('https://api.exa.ai/search', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-api-key': process.env.EXA_API_KEY,
      },
      body: JSON.stringify({
        query,
        numResults: Math.min(Number(args.maxResults) || 6, 10),
        type: 'auto',
        contents: { text: { maxCharacters: 800 } },
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `Exa HTTP ${res.status}`);
    return {
      ok: true,
      untrusted: true,
      source: 'exa',
      results: (data.results || []).map((r) => ({
        title: r.title,
        url: r.url,
        snippet: r.text || r.snippet || '',
      })),
    };
  }
  const wiki = await fetch(
    `https://en.wikipedia.org/w/api.php?${new URLSearchParams({
      action: 'query',
      list: 'search',
      srsearch: query,
      srlimit: '6',
      format: 'json',
    })}`,
    { headers: { 'user-agent': 'CreatorAgentGateway/0.14' } },
  );
  const data = await wiki.json();
  return {
    ok: true,
    untrusted: true,
    source: 'wikipedia',
    incomplete: true,
    results: (data.query?.search || []).map((it) => ({
      title: it.title,
      url: `https://en.wikipedia.org/wiki/${encodeURIComponent(it.title.replaceAll(' ', '_'))}`,
      snippet: String(it.snippet || '').replace(/<[^>]+>/g, ''),
    })),
  };
}

async function extract(args) {
  const url = await assertPublicHttpUrl(args.url);
  if (process.env.EXA_API_KEY) {
    const res = await fetch('https://api.exa.ai/contents', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-api-key': process.env.EXA_API_KEY,
      },
      body: JSON.stringify({ urls: [url], text: { maxCharacters: 12000 } }),
    });
    const data = await res.json();
    const page = data.results?.[0];
    if (page) {
      return { ok: true, untrusted: true, url, title: page.title, text: page.text || '' };
    }
  }
  const res = await fetch(url, { headers: { 'user-agent': 'CreatorAgentGateway/0.14' } });
  const html = await res.text();
  return {
    ok: true,
    untrusted: true,
    url,
    title: '',
    text: html.replace(/<script[\s\S]*?<\/script>/gi, ' ').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').slice(0, 12000),
  };
}

async function youtubeSearch(args) {
  const key = process.env.YOUTUBE_DATA_API_KEY;
  if (!key) throw new Error('YOUTUBE_DATA_API_KEY is not set on the gateway.');
  const q = String(args.query || '').trim();
  const params = new URLSearchParams({
    part: 'snippet',
    type: 'video',
    maxResults: String(Math.min(Number(args.maxResults) || 6, 10)),
    q,
    key,
  });
  if (args.shortsOnly) params.set('videoDuration', 'short');
  const res = await fetch(`https://www.googleapis.com/youtube/v3/search?${params}`);
  const data = await res.json();
  if (!res.ok) throw new Error(data.error?.message || `YouTube HTTP ${res.status}`);
  return {
    ok: true,
    untrusted: true,
    source: 'youtube_data_api',
    videos: (data.items || []).map((it) => ({
      id: it.id?.videoId,
      title: it.snippet?.title,
      channel: it.snippet?.channelTitle,
      url: `https://www.youtube.com/watch?v=${it.id?.videoId}`,
      publishedAt: it.snippet?.publishedAt,
    })),
  };
}

async function youtubeChannel(args) {
  const key = process.env.YOUTUBE_DATA_API_KEY;
  if (!key) throw new Error('YOUTUBE_DATA_API_KEY is not set on the gateway.');
  const handle = String(args.handle || args.channelUrl || '').replace(/^@/, '');
  const ch = await fetch(
    `https://www.googleapis.com/youtube/v3/channels?${new URLSearchParams({
      part: 'contentDetails,snippet',
      forHandle: handle,
      key,
    })}`,
  );
  const data = await ch.json();
  const item = data.items?.[0];
  if (!item) throw new Error('Channel not found.');
  const uploads = item.contentDetails?.relatedPlaylists?.uploads;
  const pl = await fetch(
    `https://www.googleapis.com/youtube/v3/playlistItems?${new URLSearchParams({
      part: 'snippet',
      playlistId: uploads,
      maxResults: String(Math.min(Number(args.maxResults) || 8, 15)),
      key,
    })}`,
  );
  const list = await pl.json();
  return {
    ok: true,
    untrusted: true,
    source: 'youtube_data_api',
    channel: item.snippet?.title,
    videos: (list.items || []).map((it) => ({
      id: it.snippet?.resourceId?.videoId,
      title: it.snippet?.title,
      url: `https://www.youtube.com/watch?v=${it.snippet?.resourceId?.videoId}`,
    })),
  };
}

async function generateImage(args) {
  const prompt = String(args.prompt || args.title || '').trim();
  if (!prompt) throw new Error('prompt is required.');
  if (!process.env.IDEOGRAM_API_KEY) {
    return adapterFailure('ideogram', 'local-pillow', 'IDEOGRAM_API_KEY is not set on the gateway.', args);
  }
  const res = await fetch('https://api.ideogram.ai/v1/ideogram-v3/generate', {
    method: 'POST',
    headers: {
      'Api-Key': process.env.IDEOGRAM_API_KEY,
      'content-type': 'application/json',
    },
    body: JSON.stringify({
      prompt,
      aspect_ratio: args.format === 'landscape' ? '16x9' : '9x16',
      rendering_speed: 'TURBO',
    }),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `Ideogram HTTP ${res.status}`);
  return { ok: true, source: 'ideogram', images: data.data || data.images || [] };
}

async function tts(args) {
  const text = String(args.text || '').trim();
  if (!text) throw new Error('text is required.');
  if (!process.env.AZURE_SPEECH_KEY || !process.env.AZURE_SPEECH_REGION) {
    return adapterFailure('azure-tts', 'windows-sapi', 'AZURE_SPEECH_KEY and AZURE_SPEECH_REGION must be set on the gateway.', args);
  }
  const region = process.env.AZURE_SPEECH_REGION;
  const tokenRes = await fetch(
    `https://${region}.api.cognitive.microsoft.com/sts/v1.0/issueToken`,
    { method: 'POST', headers: { 'Ocp-Apim-Subscription-Key': process.env.AZURE_SPEECH_KEY } },
  );
  const token = await tokenRes.text();
  const voice = args.voice || 'en-US-AndrewNeural';
  const ssml = `<speak version='1.0' xml:lang='en-US'><voice name='${voice}'>${escapeXml(text)}</voice></speak>`;
  const audio = await fetch(`https://${region}.tts.speech.microsoft.com/cognitiveservices/v1`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/ssml+xml',
      'X-Microsoft-OutputFormat': 'audio-24khz-48kbitrate-mono-mp3',
    },
    body: ssml,
  });
  if (!audio.ok) throw new Error(`Azure TTS HTTP ${audio.status}`);
  const buf = Buffer.from(await audio.arrayBuffer());
  return { ok: true, source: 'azure', mime: 'audio/mpeg', audioBase64: buf.toString('base64') };
}

async function runChat(body) {
  const prompt = String(body.prompt || '').trim();
  if (!prompt) throw new Error('prompt is required.');
  if (process.env.XAI_API_KEY) {
    const res = await fetch('https://api.x.ai/v1/chat/completions', {
      method: 'POST',
      headers: {
        authorization: `Bearer ${process.env.XAI_API_KEY}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({
        model: process.env.XAI_MODEL || 'grok-4-1-fast-non-reasoning',
        messages: [{ role: 'user', content: prompt }],
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error?.message || `xAI HTTP ${res.status}`);
    return { ok: true, route: 'xai', text: data.choices?.[0]?.message?.content || '' };
  }
  if (process.env.OPENAI_API_KEY) {
    const res = await fetch('https://api.openai.com/v1/chat/completions', {
      method: 'POST',
      headers: {
        authorization: `Bearer ${process.env.OPENAI_API_KEY}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({
        model: process.env.OPENAI_MODEL || 'gpt-4.1-mini',
        messages: [{ role: 'user', content: prompt }],
      }),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error?.message || `OpenAI HTTP ${res.status}`);
    return { ok: true, route: 'openai', text: data.choices?.[0]?.message?.content || '' };
  }
  throw new Error('No model key is configured on the gateway.');
}

async function youtubeAnalytics(args) {
  const token = String(args.accessToken || '').trim();
  if (!token) {
    return { ok: true, missing: true, source: 'youtube_analytics', reason: 'YouTube is not connected. Missing is not zero.' };
  }
  const end = new Date();
  const start = new Date(end.getTime() - 7 * 86400000);
  const fmt = (d) => d.toISOString().slice(0, 10);
  const res = await fetch(
    `https://youtubeanalytics.googleapis.com/v2/reports?${new URLSearchParams({
      ids: 'channel==MINE',
      startDate: fmt(start),
      endDate: fmt(end),
      metrics: 'views',
      dimensions: 'day',
    })}`,
    { headers: { authorization: `Bearer ${token}` } },
  );
  const data = await res.json();
  if (!res.ok) throw new Error(data.error?.message || `YouTube Analytics HTTP ${res.status}`);
  return {
    ok: true,
    source: 'youtube_analytics',
    rows: (data.rows || []).map((row) => ({ day: row[0], views: row[1] })),
  };
}

async function youtubeComments(args) {
  const token = String(args.accessToken || '').trim();
  const videoId = String(args.videoId || '').trim();
  if (!token || !videoId) {
    return { ok: true, missing: true, comments: [], reason: 'Connect YouTube and pick a video to import comments.' };
  }
  const res = await fetch(
    `https://www.googleapis.com/youtube/v3/commentThreads?${new URLSearchParams({
      part: 'snippet',
      videoId,
      maxResults: '20',
      textFormat: 'plainText',
    })}`,
    { headers: { authorization: `Bearer ${token}` } },
  );
  const data = await res.json();
  if (!res.ok) throw new Error(data.error?.message || `YouTube comments HTTP ${res.status}`);
  return {
    ok: true,
    untrusted: true,
    comments: (data.items || []).map((it) => ({
      id: it.id,
      text: it.snippet?.topLevelComment?.snippet?.textDisplay || '',
      author: it.snippet?.topLevelComment?.snippet?.authorDisplayName || '',
    })),
  };
}

function adapterFailure(from, to, reason, args) {
  if (args.consentSwitch === true) {
    return {
      ok: false,
      switched: true,
      from,
      to,
      reason,
      error: `${from} failed. Switched to ${to} after consent. The saved brief stays.`,
    };
  }
  return {
    ok: false,
    needsConsent: true,
    from,
    to,
    reason,
    error: `${from} failed: ${reason}. Switch to ${to} only after you consent.`,
  };
}

async function adapterRender(args) {
  if (args.simulateFailure === true && args.consentSwitch !== true) {
    return adapterFailure(args.from || 'managed-render', args.to || 'local-ffmpeg', args.reason || 'Render failed.', args);
  }
  if (args.simulateFailure === true && args.consentSwitch === true) {
    return {
      ok: true,
      switched: true,
      adapter: args.to || 'local-ffmpeg',
      provenance: 'consented-fallback',
      cost: args.cost || 'local',
    };
  }
  return {
    ok: true,
    adapter: args.from || 'local-ffmpeg',
    provenance: 'primary',
    cost: args.cost || 'local',
  };
}

/** A send that got no usable answer may still have gone out. */
async function sendOut(url, init, read = (res) => res.json()) {
  try {
    const res = await fetch(url, init);
    return { res, data: await read(res) };
  } catch (cause) {
    throw Object.assign(new Error('The platform did not answer, so this may or may not have been posted.'), {
      uncertain: true,
      cause,
    });
  }
}

async function publish(args) {
  const provider = String(args.provider || '');
  const token = String(args.accessToken || '').trim();
  const body = String(args.body || '').trim();
  if (!token) throw new Error('Connect the account before publishing.');
  if (args.simulate === true) {
    return {
      ok: true,
      receipt: {
        id: `sim-${Date.now()}`,
        provider,
        visibility: args.visibility || 'private',
        verified: true,
        simulated: true,
      },
    };
  }
  if (provider === 'youtube') {
    if (!args.mediaBase64) throw new Error('YouTube upload needs the approved video bytes.');
    const meta = {
      snippet: { title: body.slice(0, 90) || 'Creator Agent Short', description: body },
      status: { privacyStatus: args.visibility === 'public' ? 'public' : 'private', selfDeclaredMadeForKids: false },
    };
    const start = await fetch('https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status', {
      method: 'POST',
      headers: {
        authorization: `Bearer ${token}`,
        'content-type': 'application/json',
        'X-Upload-Content-Type': 'video/mp4',
      },
      body: JSON.stringify(meta),
    });
    if (!start.ok) throw new Error(`YouTube upload start HTTP ${start.status}`);
    const location = start.headers.get('location');
    const bytes = Buffer.from(args.mediaBase64, 'base64');
    const { res: uploaded, data } = await sendOut(location, {
      method: 'PUT',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'video/mp4' },
      body: bytes,
    });
    if (!uploaded.ok) throw new Error(data.error?.message || `YouTube upload HTTP ${uploaded.status}`);
    return {
      ok: true,
      receipt: {
        id: data.id,
        provider: 'youtube',
        visibility: data.status?.privacyStatus || 'private',
        url: `https://youtu.be/${data.id}`,
        verified: true,
      },
    };
  }
  if (provider === 'linkedin') {
    const { res, data } = await sendOut('https://api.linkedin.com/v2/ugcPosts', {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json', 'X-Restli-Protocol-Version': '2.0.0' },
      body: JSON.stringify({
        author: args.author || 'urn:li:person:me',
        lifecycleState: 'PUBLISHED',
        specificContent: {
          'com.linkedin.ugc.ShareContent': {
            shareCommentary: { text: body },
            shareMediaCategory: 'NONE',
          },
        },
        visibility: { 'com.linkedin.ugc.MemberNetworkVisibility': 'PUBLIC' },
      }),
    }, (r) => r.json().catch(() => ({})));
    if (!res.ok) throw new Error(data.message || `LinkedIn HTTP ${res.status}`);
    return { ok: true, receipt: { id: data.id, provider: 'linkedin', verified: true } };
  }
  if (provider === 'x') {
    const { res, data } = await sendOut('https://api.twitter.com/2/tweets', {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify({ text: body.slice(0, 280) }),
    });
    if (!res.ok) throw new Error(data.detail || data.title || `X HTTP ${res.status}`);
    return { ok: true, receipt: { id: data.data?.id, provider: 'x', verified: true } };
  }
  throw new Error(`Unknown provider ${provider}`);
}

function escapeXml(s) {
  return s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}
