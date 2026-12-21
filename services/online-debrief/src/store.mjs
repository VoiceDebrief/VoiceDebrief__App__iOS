// Counters for the two limits. Redis over REST (Upstash, as Vercel's Marketplace sells it): INCR is atomic.
// Nothing about a note is ever stored: only a count under a hash of the install id and a month, and a day count.
import { createHash } from 'node:crypto';

export const hashId = (id) => createHash('sha256').update(id).digest('hex').slice(0, 32);

export function memoryStore() {
  const m = new Map();
  return {
    async incr(key) { const v = (m.get(key) ?? 0) + 1; m.set(key, v); return v; },
    async decr(key) { m.set(key, Math.max(0, (m.get(key) ?? 0) - 1)); },
  };
}

export function redisStore(url, token) {
  const call = async (cmd) => {
    const r = await fetch(url, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: JSON.stringify(cmd) });
    if (!r.ok) throw new Error('store ' + r.status);
    return (await r.json()).result;
  };
  return {
    async incr(key, ttlSeconds) {
      const v = await call(['INCR', key]);
      if (v === 1) await call(['EXPIRE', key, String(ttlSeconds)]);
      return v;
    },
    async decr(key) { await call(['DECR', key]); },
  };
}

let shared;
export function defaultStore() {
  if (shared) return shared;
  const url = process.env.KV_REST_API_URL || process.env.UPSTASH_REDIS_REST_URL;
  const token = process.env.KV_REST_API_TOKEN || process.env.UPSTASH_REDIS_REST_TOKEN;
  if (url && token) return (shared = redisStore(url, token));
  if (process.env.STORE === 'memory') return (shared = memoryStore()); // tests and local runs only
  return null; // no store: the function refuses, so a limit can never be silently missing
}
