import { randomBytes } from 'node:crypto';
import { loadStore, saveStore } from './store.mjs';

export function pairStart(args, installId) {
  const code = randomBytes(3).toString('hex');
  const store = loadStore();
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
  const code = String(args.code || '').trim();
  const store = loadStore();
  const row = store.pairs[code];
  if (!row || Date.now() - row.createdAt > 600000) {
    return { ok: false, error: 'Pairing code is missing or expired.' };
  }
  row.complete = true;
  row.peerInstallId = installId;
  row.peerDevice = String(args.device || 'android');
  saveStore(store);
  return { ok: true, pairedWith: row.installId, device: row.device };
}

export function syncPush(args, installId) {
  const store = loadStore();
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

export function syncPull(installId) {
  const store = loadStore();
  const current = store.sync[installId] || { version: 0, records: {} };
  return { ok: true, version: current.version, records: current.records };
}

export function enqueueJob(args, installId) {
  const store = loadStore();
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
  return { ok: true, job };
}

export function workerTick({ now = Date.now() } = {}) {
  const store = loadStore();
  const ran = [];
  for (const job of store.jobs) {
    if (job.status !== 'queued') continue;
    if (job.kind === 'brief') {
      job.status = 'completed';
      job.result = {
        title: 'Daily brief',
        body: 'Windows was off. The gateway worker prepared the scheduled brief from synced records.',
        at: now,
      };
    } else {
      job.status = 'completed';
      job.result = { ok: true, note: 'Queued job ran on the gateway worker.', at: now };
    }
    ran.push(job);
  }
  saveStore(store);
  return { ok: true, ran: ran.length, jobs: ran };
}

export function listJobs(installId) {
  const store = loadStore();
  return { ok: true, jobs: store.jobs.filter((j) => j.installId === installId) };
}
