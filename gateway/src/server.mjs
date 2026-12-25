import http from 'node:http';
import { handle } from './handler.mjs';
import { workerTick } from './sync.mjs';

const port = Number(process.env.PORT || 8787);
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
server.listen(port, '127.0.0.1', () => {
  console.log(`Creator Agent gateway listening on http://127.0.0.1:${port}`);
});
if (process.env.GATEWAY_WORKER !== '0') {
  setInterval(() => {
    try { workerTick(); } catch { /* keep the local gateway alive */ }
  }, Number(process.env.WORKER_INTERVAL_MS || 60000));
}
