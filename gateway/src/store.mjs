import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const memory = {
  oauth: {},
  pairs: {},
  links: {},
  sync: {},
  jobs: [],
  requests: {},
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
      requests: parsed.requests || {},
    };
  } catch (error) {
    if (!existsSync(path)) return { oauth: {}, pairs: {}, links: {}, sync: {}, jobs: [], requests: {} };
    // Starting empty here would overwrite every linked device's records.
    throw new Error(`The gateway store could not be read: ${error.message}`);
  }
}

export function saveStore(store) {
  Object.assign(memory, store);
  const path = filePath();
  if (!path) return;
  writeFileSync(`${path}.tmp`, JSON.stringify(store));
  renameSync(`${path}.tmp`, path);
}

export function resetStoreForTests() {
  memory.oauth = {};
  memory.pairs = {};
  memory.links = {};
  memory.sync = {};
  memory.jobs = [];
  memory.requests = {};
  saveStore(memory);
}
