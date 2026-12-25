import dns from 'node:dns/promises';
import net from 'node:net';

export async function assertPublicHttpUrl(raw) {
  let parsed;
  try {
    parsed = new URL(String(raw || '').trim());
  } catch {
    throw new Error('Invalid URL.');
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new Error('Only http and https URLs are allowed.');
  }
  const host = parsed.hostname.toLowerCase();
  if (!host || host === 'localhost' || host.endsWith('.local') || host.endsWith('.internal')) {
    throw new Error('Local hostnames are blocked.');
  }
  const lookup = await dns.lookup(host, { all: true });
  for (const item of lookup) {
    if (isPrivate(item.address)) {
      throw new Error(`Blocked non-public address for ${host}.`);
    }
  }
  return parsed.toString();
}

function isPrivate(ip) {
  if (net.isIP(ip) === 4) {
    const p = ip.split('.').map(Number);
    return (
      p[0] === 10 ||
      p[0] === 127 ||
      (p[0] === 192 && p[1] === 168) ||
      (p[0] === 172 && p[1] >= 16 && p[1] <= 31) ||
      (p[0] === 169 && p[1] === 254) ||
      p[0] === 0
    );
  }
  const n = ip.toLowerCase();
  return n === '::1' || n.startsWith('fc') || n.startsWith('fd') || n.startsWith('fe80');
}
