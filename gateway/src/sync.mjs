import { randomBytes } from 'node:crypto';
import { loadStore, saveStore } from './store.mjs';
import { queueResearch, researchTick, researchEnabled, removeChecks } from './research.mjs';

const pairTtlMs = 600000;
const maxPairAttempts = 10;
const attempts = new Map();

/** Paired devices read and write the records of the device that made the code. */
export function ownerOf(store, installId) {
  return store.links[installId] || installId;
}

export function pairStart(args, installId) {
  const code = randomBytes(4).toString('hex');
  const store = loadStore();
  if (store.links[installId]) return {ok:false, error:'Only the original owner can pair another device.'};
  for (const [key, row] of Object.entries(store.pairs)) {
    if (Date.now() - row.createdAt > pairTtlMs) delete store.pairs[key];
  }
  store.pairs[code] = {
    installId,
    device: String(args.device || 'windows'),
    createdAt: Date.now(),
    complete: false,
  };
  saveStore(store);
  return { ok: true, code, expiresInSec: 600 };
}

export function pairComplete(args, installId) {
  const recent = attempts.get(installId);
  const tries = recent && Date.now() - recent.since < pairTtlMs ? recent : { count: 0, since: Date.now() };
  if (tries.count >= maxPairAttempts) {
    return { ok: false, error: 'Too many wrong codes. Try again in 10 minutes.' };
  }
  const code = String(args.code || '').trim().toLowerCase();
  const store = loadStore();
  const row = Object.hasOwn(store.pairs, code) ? store.pairs[code] : null;
  if (!row || row.complete || Date.now() - row.createdAt > pairTtlMs) {
    tries.count += 1;
    attempts.set(installId, tries);
    return { ok: false, error: 'Pairing code is missing or expired.' };
  }
  if (row.installId === installId) {
    return { ok: false, error: 'Enter this code on the other device.' };
  }
  if (store.links[installId] || store.links[row.installId] || Object.values(store.links).includes(installId)) {
    return {ok:false, error:'Disconnect the old pairing before switching workspaces.'};
  }
  attempts.delete(installId);
  row.complete = true;
  row.peerInstallId = installId;
  row.peerDevice = String(args.device || 'android');
  store.links[installId] = ownerOf(store, row.installId);
  saveStore(store);
  return { ok: true, device: row.device };
}

export function pairStatus(installId) {
  const store = loadStore();
  const owner = ownerOf(store, installId);
  const grants = store.sync[owner]?.researchPhones ?? [];
  return {
    ok: true,
    linkedToOther: owner !== installId,
    phoneResearch: owner === installId ? grants.length > 0 : grants.includes(installId),
    ...(owner === installId ? {researchPeers: grants.length} : {}),
    peers: Object.values(store.links).filter((x) => x === owner).length,
  };
}

// Authorize only already paired devices. A later pairing never inherits access.
export function allowPhoneResearch(owner, enabled) {
  const store = loadStore();
  const peers = Object.keys(store.links).filter(id => store.links[id] === owner);
  if (store.links[owner] || typeof enabled !== 'boolean' ||
      (enabled && (!researchEnabled() || !peers.length))) {
    return {ok:false, error:'Enable the gateway worker and pair a phone from the desktop first.'};
  }
  const group = (store.sync[owner] ??= {version:0, records:{}});
  group.researchPhones = enabled ? peers : [];
  if (!enabled) removeChecks(store, j => j.installId === owner && !!j.phone);
  saveStore(store);
  return pairStatus(owner);
}

/** Unlinks this device, or every device linked to it when it owns the records. */
export function pairRemove(installId) {
  const store = loadStore();
  removeChecks(store, j => j.installId === installId || j.phone === installId);
  const group = store.sync[ownerOf(store, installId)];
  if (group?.researchPhones) {
    group.researchPhones = store.links[installId] ? group.researchPhones.filter(id => id !== installId) : [];
  }
  if (store.links[installId]) {
    delete store.links[installId];
  } else {
    for (const [peer, owner] of Object.entries(store.links)) {
      if (owner === installId) delete store.links[peer];
    }
    for (const [code, row] of Object.entries(store.pairs)) {
      if (row.installId === installId) delete store.pairs[code];
    }
  }
  saveStore(store);
  return { ok: true };
}

export function syncPush(args, deviceId) {
  const store = loadStore();
  const installId = ownerOf(store, deviceId);
  if (installId !== deviceId) return {ok:false,error:'Only the desktop can update brief snapshots.'};
  const incoming = args.records && typeof args.records === 'object' ? args.records : {};
  const current = store.sync[installId] || { version: 0, records: {} };
  const conflicts = [];
  for (const [key, record] of Object.entries(incoming)) {
    const existing = current.records[key];
    const nextVersion = Number(record.version || 0);
    if (existing && Number(existing.version || 0) > nextVersion) {
      conflicts.push({ key, kept: existing, rejected: record });
      continue;
    }
    if (existing && Number(existing.version || 0) === nextVersion && existing.hash !== record.hash) {
      conflicts.push({ key, kept: existing, rejected: record });
      continue;
    }
    current.records[key] = record;
  }
  current.version += 1;
  current.updatedAt = Date.now();
  store.sync[installId] = current;
  saveStore(store);
  return { ok: true, version: current.version, conflicts, records: current.records };
}

export function syncPull(deviceId) {
  const store = loadStore();
  const installId = ownerOf(store, deviceId);
  const current = store.sync[installId] || { version: 0, records: {} };
  return { ok: true, version: current.version, records: current.records };
}

export function enqueueJob(args, deviceId) {
  const store = loadStore();
  const installId = ownerOf(store, deviceId);
  if (args.kind === 'research') {
    const phone = installId !== deviceId;
    if (phone !== (args.fromPhone === true) ||
        (phone && !store.sync[installId]?.researchPhones?.includes(deviceId))) {
      return {ok:false, error:'Check phone access on the desktop.'};
    }
    return queueResearch(store, installId, args, Date.now(), phone ? deviceId : null);
  }
  if (args.kind && args.kind !== 'brief') return { ok: false, error: 'Unsupported job.' };
  const job = {
    id: randomBytes(6).toString('hex'),
    installId,
    kind: String(args.kind || 'brief'),
    payload: args.payload || {},
    status: 'queued',
    createdAt: Date.now(),
  };
  store.jobs.push(job);
  saveStore(store);
  return { ok: true, job: publicJob(job) };
}

/** The offset in force at a moment, following the clock changes the PC sent. */
function offsetAt(snapshot, at) {
  let offset = snapshot.utcOffsetMinutes;
  for (const change of Array.isArray(snapshot.clockChanges) ? snapshot.clockChanges : []) {
    if (change && Number(change.at) <= at) offset = change.utcOffsetMinutes;
  }
  return offset;
}

/** Local calendar day and minute for a given UTC offset. */
function localClock(now, offsetMinutes) {
  const given = Number(offsetMinutes);
  const offset = Math.abs(given) <= 840 ? given : 0;
  const iso = new Date(now + offset * 60000).toISOString();
  return { day: iso.slice(0, 10), minute: Number(iso.slice(11, 13)) * 60 + Number(iso.slice(14, 16)) };
}

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

/** Builds a brief only from what the desktop synced. Returns null without data. */
export function composeBrief(snapshot, now) {
  if (!snapshot) return null;
  const today = localClock(now, offsetAt(snapshot, now)).day;
  const syncedAt = Date.parse(snapshot.syncedAt) || now;
  const synced = localClock(syncedAt, offsetAt(snapshot, syncedAt));
  const syncedTime = `${String(Math.floor(synced.minute / 60)).padStart(2, '0')}:${String(synced.minute % 60).padStart(2, '0')}`;
  const list = (value) => (Array.isArray(value) ? value.filter((x) => x && typeof x === 'object') : []);
  const tasks = list(snapshot.tasks);
  const overdue = tasks.filter((t) => t.due && t.due < today);
  const dueToday = tasks.filter((t) => t.due === today);
  const rest = tasks.filter((t) => !t.due || t.due > today);
  const counts = snapshot.counts || {};
  const head = [
    plural(Number(counts.projects || 0), 'active project'),
    plural(Number(counts.tasks || 0), 'open task'),
  ];
  if (counts.approvals) head.push(`${plural(Number(counts.approvals), 'approval')} waiting`);
  if (counts.drafts) head.push(plural(Number(counts.drafts), 'private draft'));
  const lines = [head.join(' · ')];
  const section = (title, rows) => {
    if (rows.length) lines.push('', title, ...rows);
  };
  section('Overdue', overdue.slice(0, 5).map((t) => `• ${t.text} · ${t.due}`));
  section('Due today', dueToday.slice(0, 5).map((t) => `• ${t.text}`));
  section('Projects', list(snapshot.projects).slice(0, 5).map((p) => `• ${p.name} — ${p.status}`));
  if (!overdue.length && !dueToday.length) {
    section('Next tasks', rest.slice(0, 3).map((t) => `• ${t.text}${t.due ? ` · ${t.due}` : ''}`));
  }
  lines.push('', `From your PC's last sync · ${synced.day} ${syncedTime}`);
  return { title: 'Daily brief', body: lines.join('\n'), day: today, at: now };
}

function scheduleBriefs(store, now) {
  let added = 0;
  for (const [installId, group] of Object.entries(store.sync)) {
    const snapshot = group.records?.['brief/snapshot']?.data;
    if (!snapshot?.enabled) continue;
    const clock = localClock(now, offsetAt(snapshot, now));
    if (clock.minute < Number(snapshot.dailyMinute ?? 540) || group.lastBriefDay === clock.day) continue;
    group.lastBriefDay = clock.day;
    store.jobs.push({
      id: randomBytes(6).toString('hex'),
      installId,
      kind: 'brief',
      payload: {},
      status: 'queued',
      createdAt: now,
    });
    added += 1;
  }
  return added;
}

export function workerTick({ now = Date.now() } = {}) {
  const store = loadStore();
  const ran = [];
  const added = scheduleBriefs(store, now);
  for (const job of store.jobs) {
    if (job.status !== 'queued' || job.kind === 'research') continue;
    if (job.kind === 'brief') {
      let brief = null;
      let error = 'Your PC has not synced any work yet.';
      try {
        brief = composeBrief(store.sync[job.installId]?.records?.['brief/snapshot']?.data, now);
      } catch {
        error = 'The synced work could not be read.';
      }
      job.status = brief ? 'completed' : 'failed';
      job.result = brief || { error, at: now };
    } else {
      job.status = 'failed';
      job.result = { error: `The gateway cannot run "${job.kind}" jobs.`, at: now };
    }
    ran.push(job);
  }
  if (ran.length || added) {
    const recent = new Set(store.jobs.filter(j => j.kind !== 'research').slice(-200));
    store.jobs = store.jobs.filter(j => j.kind === 'research' || recent.has(j));
    saveStore(store);
  }
  return { ok: true, ran: ran.length, jobs: ran };
}

/** Install ids act as credentials, so a linked device never sees another one. */
const publicJob = ({ installId, phone, ...job }) => phone ? {...job, fromPhone:true} : job;

export function listJobs(deviceId) {
  const store = loadStore();
  const installId = ownerOf(store, deviceId);
  return { ok: true, jobs: store.jobs.filter(j => j.installId === installId &&
    (j.kind !== 'research' || deviceId === installId ||
      (j.phone === deviceId && store.sync[installId]?.researchPhones?.includes(deviceId)))).map(publicJob) };
}

export async function runWorker() {
  const { ran } = workerTick();
  return { ran: ran + await researchTick() };
}
