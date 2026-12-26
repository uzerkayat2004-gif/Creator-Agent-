import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const memory = {
  oauth: {},
  pairs: {},
  links: {},
  sync: {},
  jobs: [],
};

function dataDir() {
  return process.env.GATEWAY_DATA_DIR || '';
}

function filePath() {
  const dir = dataDir();
  if (!dir) return '';
  mkdirSync(dir, { recursive: true });
  return join(dir, 'gateway-store.json');
}

export function loadStore() {
  const path = filePath();
  if (!path) return memory;
  try {
    const parsed = JSON.parse(readFileSync(path, 'utf8'));
    return {
      oauth: parsed.oauth || {},
      pairs: parsed.pairs || {},
      links: parsed.links || {},
      sync: parsed.sync || {},
      jobs: parsed.jobs || [],
    };
  } catch {
    return { oauth: {}, pairs: {}, links: {}, sync: {}, jobs: [] };
  }
}

export function saveStore(store) {
  Object.assign(memory, store);
  const path = filePath();
  if (!path) return;
  writeFileSync(path, JSON.stringify(store));
}

export function resetStoreForTests() {
  memory.oauth = {};
  memory.pairs = {};
  memory.links = {};
  memory.sync = {};
  memory.jobs = [];
  saveStore(memory);
}
