import { randomUUID } from 'node:crypto';
import { loadStore, saveStore } from './store.mjs';
import { consume } from './quota.mjs';

// One durable gateway process owns this queue. Never turn an interactive
// provider connection into permission to use paid search while unattended.
const hour = 3600000;
const active = new Set(['queued', 'running']);
const running = new Map();
const failure = error => ({ ok: false, error });
export const researchEnabled = () => process.env.GATEWAY_RESEARCH === '1' &&
  !!process.env.GATEWAY_DATA_DIR && process.env.GATEWAY_WORKER !== '0';

export function queueResearch(store, installId, args, now = Date.now(), phone = null) {
  if (!researchEnabled()) return failure('Enable research on a persistent gateway with its worker running.');
  const q = args.payload?.query;
  const due = args.payload?.runAt;
  const request = args.requestId;
  if (args.consent !== 'public-wikipedia' || typeof q !== 'string' ||
      !q.trim() || q.length > 160 || /[\x00-\x1f@]|https?:|www\.|(?:token|key|password)\s*[:=]|\w+_live_/i.test(q) ||
      typeof request !== 'string' || !/^[\w-]{12,80}$/.test(request) ||
      !Number.isSafeInteger(due)) return failure('Confirm a short public topic and a time.');
  const query = q.trim();
  const mine = store.jobs.filter(j => j.installId === installId && j.kind === 'research');
  const prior = mine.find(j => j.request === request && (j.phone ?? null) === phone);
  if (prior) {
    if (prior.payload.query !== query || prior.runAt !== due) return failure('Request already used.');
    return { ok: true, id: prior.id, jobStatus: prior.status };
  }
  if (due < now - 60000 || due > now + 24 * hour) return failure('Choose a time in the next 24 hours.');
  if (mine.filter(j => active.has(j.status)).length >= 5 ||
      mine.filter(j => j.createdAt > now - 24 * hour).length >= 12) {
    return failure('Limit reached. Up to five pending checks and twelve requests per day.');
  }
  const job = {
    id: randomUUID(), installId, kind: 'research', request,
    ...(phone ? {phone} : {}),
    payload: { query }, runAt: due, createdAt: now,
    status: 'queued', attempts: 0, consent: 'public-wikipedia',
  };
  store.jobs.push(job);
  saveStore(store);
  return { ok: true, id: job.id, jobStatus: job.status };
}

export function removeChecks(store, match) {
  store.jobs = store.jobs.filter(j => {
    if (j.kind !== 'research' || !match(j)) return true;
    running.get(j.id)?.abort();
    return false;
  });
}

export function cancelResearch(installId, id) {
  const store = loadStore();
  const owner = store.links[installId] || installId;
  const job = store.jobs.find(j => j.id === id && j.installId === owner && j.kind === 'research' &&
      (owner === installId || (j.phone === installId && store.sync[owner]?.researchPhones?.includes(installId))));
  if (!job || !active.has(job.status)) return failure('Check the current status before cancelling.');
  job.status = 'cancelled';
  job.finishedAt = Date.now();
  saveStore(store);
  running.get(job.id)?.abort();
  return { ok: true };
}

async function publicLookup(query, signal) {
  const params = new URLSearchParams({
    action: 'query', list: 'search', srsearch: query, srlimit: '5', format: 'json',
  });
  const res = await fetch('https://en.wikipedia.org/w/api.php?' + params,
    { signal, redirect: 'error', headers: { 'user-agent': 'CreatorAgentGateway/0.17 (private research)' } });
  if (!res.ok) throw new Error('Source unavailable');
  const raw = (await res.json())?.query?.search;
  if (!Array.isArray(raw)) throw new Error('Unexpected response');
  const clean = s => String(s ?? '').replace(/<[^>]*>/g, '').replace(/\s+/g, ' ').trim();
  const results = [];
  for (const row of raw.slice(0, 5)) {
    const title = clean(row?.title).slice(0, 160);
    if (!title || !Number.isSafeInteger(row?.pageid) || row.pageid <= 0) continue;
    const url = 'https://en.wikipedia.org/?curid=' + row.pageid;
    if (!results.some(r => r.url === url)) results.push({ title, url, excerpt: clean(row.snippet).slice(0, 450) });
  }
  if (raw.length && !results.length) throw new Error('Invalid entries');
  return results;
}

// Claim synchronously before yielding. Re-read after I/O so a cancellation,
// unlink, erasure, or newer attempt wins over any late network response.
export async function researchTick({ now = Date.now() } = {}) {
  if (!researchEnabled()) return 0;
  const store = loadStore();
  let changed = false;
  store.jobs = store.jobs.filter(j => {
    if (j.kind !== 'research' || !j.finishedAt || now - j.finishedAt < 7 * 24 * hour) return true;
    changed = true;
    return false;
  });
  let job;
  for (const j of store.jobs) {
    if (j.kind !== 'research' || !active.has(j.status)) continue;
    if (j.status === 'running' && (running.has(j.id) || j.leaseUntil > now)) continue;
    if (j.consent !== 'public-wikipedia' || !Number.isSafeInteger(j.runAt) ||
        typeof j.payload?.query !== 'string' || j.attempts >= 2 || j.runAt + hour < now) {
      Object.assign(j, { status: 'failed', finishedAt: now, result: { error: 'Expired or interrupted. Review and request again.' } });
      changed = true;
    } else if (!job && (j.retryAt ?? j.runAt) <= now) job = j;
  }
  if (!job) {
    if (changed) saveStore(store);
    return 0;
  }
  const attempt = ++job.attempts;
  const controller = new AbortController();
  Object.assign(job, { status: 'running', leaseUntil: now + 60000 });
  saveStore(store);
  running.set(job.id, controller);
  let outcome;
  try {
    consume(job.installId, 'search', 1);
    const results = await publicLookup(job.payload.query,
      AbortSignal.any([controller.signal, AbortSignal.timeout(15000)]));
    outcome = { status: 'completed', finishedAt: now,
      result: { source: 'Wikipedia', untrusted: true, at: now, results } };
  } catch {
    outcome = attempt < 2 ? { status: 'queued', retryAt: now + 60000 } :
      { status: 'failed', finishedAt: now, result: { error: 'Source unavailable or limit reached. No results were confirmed.' } };
  } finally {
    running.delete(job.id);
  }
  const latest = loadStore();
  const saved = latest.jobs.find(j => j.id === job.id && j.installId === job.installId);
  if (saved?.status === 'running' && saved.attempts === attempt) {
    delete saved.leaseUntil;
    delete saved.retryAt;
    Object.assign(saved, outcome);
    saveStore(latest);
  }
  return 1;
}
