import { runWorker } from './sync.mjs';

const intervalMs = Number(process.env.WORKER_INTERVAL_MS || 60000);

async function loop() {
  try {
    const result = await runWorker();
    if (result.ran) {
      console.log(`Gateway worker completed ${result.ran} job(s).`);
    }
  } catch (err) {
    console.error(`Gateway worker error: ${err.message}`);
  }
}

console.log('Creator Agent gateway worker is running.');
await loop();
setInterval(loop, intervalMs);
