import { randomBytes } from 'node:crypto';
import { loadStore, saveStore } from './store.mjs';
import { ownerOf } from './sync.mjs';
import { removeChecks } from './research.mjs';

const tombstoneMs = 90 * 86400000;
const maxPush = 500;
const maxRecords = 3000;
const maxBytes = 16384;
const keyPattern = /^(task|project|approval|reply|decision|ask)\/[\w-]{1,64}$/;
/** A linked phone may change tasks, answer approvals and ask. Everything else belongs to the PC. */
const peerKinds = new Set(['task', 'decision', 'ask']);

const fresh = () => ({ epoch: randomBytes(8).toString('hex'), seq: 0, pruned: 0, records: {} });

function view({ rev, data, deleted }) {
  return deleted ? { rev, deleted: true } : { rev, data };
}

/** Forgets deletions every device has had time to see. A device away longer starts over. */
function prune(shared, now) {
  for (const [key, row] of Object.entries(shared.records)) {
    if (row.deleted && now - row.at > tombstoneMs) {
      shared.pruned = Math.max(shared.pruned, row.rev);
      delete shared.records[key];
    }
  }
}

/**
 * Takes this device's changes and returns everyone else's in one step.
 * A change carries the revision it was made from; if that is no longer current
 * the stored record is kept and returned as a conflict.
 */
export function syncExchange(args, deviceId, now = Date.now()) {
  const store = loadStore();
  const owner = ownerOf(store, deviceId);
  const group = (store.sync[owner] ??= { version: 0, records: {} });
  const shared = (group.shared ??= fresh());
  prune(shared, now);
  const since = Math.max(0, Number(args.since) || 0);
  const stale = (args.epoch && args.epoch !== shared.epoch) || (since > 0 && since < shared.pruned) || since > shared.seq;
  if (stale) {
    saveStore(store);
    return {
      ok: true,
      reset: true,
      epoch: shared.epoch,
      cursor: shared.seq,
      accepted: {},
      conflicts: {},
      changes: Object.fromEntries(
        Object.entries(shared.records).filter(([, r]) => !r.deleted).map(([k, r]) => [k, view(r)]),
      ),
    };
  }
  const accepted = {};
  const conflicts = {};
  const refused = [];
  const push = args.push && typeof args.push === 'object' ? Object.entries(args.push).slice(0, maxPush) : [];
  let count = Object.keys(shared.records).length;
  for (const [key, change] of push) {
    const kind = keyPattern.exec(key)?.[1];
    const deleted = change?.deleted === true;
    const text = deleted ? '' : JSON.stringify(change?.data ?? null);
    const known = Object.hasOwn(shared.records, key) ? shared.records[key] : null;
    if (
      !kind || (owner !== deviceId && !peerKinds.has(kind)) || text.length > maxBytes ||
      (!deleted && (typeof change?.data !== 'object' || change.data === null)) ||
      (!known && count >= maxRecords)
    ) {
      refused.push(key);
      continue;
    }
    if (known && (deleted ? known.deleted : !known.deleted && JSON.stringify(known.data) === text)) {
      accepted[key] = known.rev;
      continue;
    }
    if ((known?.rev ?? 0) !== (Number(change.base) || 0)) {
      conflicts[key] = known ? view(known) : { rev: 0, deleted: true };
      continue;
    }
    if (!known) count += 1;
    shared.seq += 1;
    shared.records[key] = deleted ? { rev: shared.seq, deleted: true, at: now } : { rev: shared.seq, data: change.data, at: now };
    accepted[key] = shared.seq;
  }
  const changes = {};
  for (const [key, row] of Object.entries(shared.records)) {
    if (row.rev > since && accepted[key] !== row.rev) changes[key] = view(row);
  }
  saveStore(store);
  return { ok: true, epoch: shared.epoch, cursor: shared.seq, accepted, conflicts, refused, changes };
}

/** Removes everything the owner synced. Other devices start over, so nothing old comes back. */
export function syncErase(deviceId) {
  const store = loadStore();
  if (ownerOf(store, deviceId) !== deviceId) {
    return { ok: false, error: 'Only the PC that shares this work can erase it.' };
  }
  store.sync[deviceId] = { version: 0, records: {}, shared: fresh() };
  removeChecks(store, j => j.installId === deviceId);
  store.jobs = store.jobs.filter((j) => j.installId !== deviceId);
  saveStore(store);
  return { ok: true };
}
