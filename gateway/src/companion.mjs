// Private review launcher. Keep the listener local. Use a private TLS tunnel
// or local port forwarding to test it from a second device.
import { randomBytes } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { homedir } from 'node:os';

const root = resolve(process.env.GATEWAY_DATA_DIR || join(homedir(), '.creator-agent-companion'));
mkdirSync(root, {recursive:true, mode:0o700});
const file = join(root, 'companion.key');
try {
  writeFileSync(file, randomBytes(48).toString('hex'), {flag:'wx', mode:0o600});
} catch (err) {
  if (err.code !== 'EEXIST') throw err;
}
const key = readFileSync(file,'utf8').trim();
if (!/^[a-f0-9]{96}$/.test(key)) throw new Error('Restore the original companion key before starting.');
Object.assign(process.env, {
  HOST:'127.0.0.1', GATEWAY_INSTALL_SECRET:key,
  GATEWAY_DATA_DIR:root, GATEWAY_COMPANION_ONLY:'1',
  GATEWAY_WORKER:'1', GATEWAY_RESEARCH:'1', WORKER_INTERVAL_MS:'5000',
});
await import('./server.mjs');
