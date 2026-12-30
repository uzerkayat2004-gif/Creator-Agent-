import http from 'node:http';
import { handle } from './handler.mjs';
import { runWorker } from './sync.mjs';

const port = Number(process.env.PORT || 8787);
const host = process.env.HOST || '127.0.0.1';
if (host !== '127.0.0.1' && host !== 'localhost' && !process.env.GATEWAY_INSTALL_SECRET) {
  console.error('Set GATEWAY_INSTALL_SECRET before opening the gateway to other devices.');
  process.exit(1);
}
const server = http.createServer(async (req, res) => {
  try {
    const out = await handle(req);
    res.writeHead(out.status, out.headers);
    res.end(out.body);
  } catch (err) {
    res.writeHead(500, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: false, error: String(err.message || err) }));
  }
});
server.listen(port, host, () => {
  console.log(`Creator Agent gateway listening on http://${host}:${server.address().port}`);
});
if (process.env.GATEWAY_WORKER !== '0') {
  setInterval(async () => {
    try { await runWorker(); } catch { console.error('Background work paused. Check gateway storage.'); }
  }, Number(process.env.WORKER_INTERVAL_MS || 60000));
}
