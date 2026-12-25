const DEFAULTS = {
  search: 1500,
  extract: 1500,
  youtube: 800,
  image: 80,
  tts: 100000,
  transcribeMinutes: 300,
  chat: 400,
};

const memory = new Map();

function monthKey() {
  const d = new Date();
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}

export function caps() {
  return {
    search: Number(process.env.QUOTA_SEARCH || DEFAULTS.search),
    extract: Number(process.env.QUOTA_EXTRACT || DEFAULTS.extract),
    youtube: Number(process.env.QUOTA_YOUTUBE || DEFAULTS.youtube),
    image: Number(process.env.QUOTA_IMAGE || DEFAULTS.image),
    tts: Number(process.env.QUOTA_TTS_CHARS || DEFAULTS.tts),
    transcribeMinutes: Number(process.env.QUOTA_TRANSCRIBE_MIN || DEFAULTS.transcribeMinutes),
    chat: Number(process.env.QUOTA_CHAT || DEFAULTS.chat),
  };
}

export function remaining(installId) {
  const key = `${installId}:${monthKey()}`;
  const used = memory.get(key) || {};
  const limit = caps();
  const left = {};
  for (const [meter, cap] of Object.entries(limit)) {
    left[meter] = Math.max(0, cap - (used[meter] || 0));
  }
  return { month: monthKey(), used, remaining: left, caps: limit };
}

export function consume(installId, meter, units = 1) {
  const key = `${installId}:${monthKey()}`;
  const used = memory.get(key) || {};
  const limit = caps()[meter];
  const next = (used[meter] || 0) + units;
  if (limit != null && next > limit) {
    const err = new Error(`Monthly ${meter} quota reached.`);
    err.status = 429;
    throw err;
  }
  used[meter] = next;
  memory.set(key, used);
  return remaining(installId);
}

export function resetForTests() {
  memory.clear();
}
