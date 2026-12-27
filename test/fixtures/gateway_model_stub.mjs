// Loaded with `node --import` in front of the real gateway program. It stands in
// for the hosted model only: every call is written to STUB_MODEL_LOG, and while
// the file STUB_MODEL_HOLD exists a call is taken and never answered.
import { appendFileSync, existsSync } from 'node:fs';

const real = globalThis.fetch;
let calls = 0;
globalThis.fetch = async (url, init) => {
  if (!String(url).startsWith('https://api.openai.com/')) return real(url, init);
  calls += 1;
  appendFileSync(process.env.STUB_MODEL_LOG, `${JSON.stringify({ pid: process.pid, call: calls })}\n`);
  if (existsSync(process.env.STUB_MODEL_HOLD)) await new Promise(() => {});
  const prompt = JSON.parse(init.body).messages[0].content;
  return {
    ok: true,
    json: async () => ({ choices: [{ message: { content: `Stub reply to ${prompt.split('\n').pop()}` } }] }),
  };
};
