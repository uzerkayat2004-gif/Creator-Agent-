import { handle } from '../src/handler.mjs';

export default async function vercel(req, res) {
  const out = await handle(req);
  res.statusCode = out.status;
  for (const [k, v] of Object.entries(out.headers)) res.setHeader(k, v);
  res.end(out.body);
}
