import { limits, model, upstreamUrl } from './limits.mjs';
import { defaultStore, hashId } from './store.mjs';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const reply = (res, status, body) => {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify(body));
};

async function readBody(req, max) {
  const chunks = []; let size = 0;
  for await (const c of req) {
    size += c.length;
    if (size > max) return null;
    chunks.push(c);
  }
  return Buffer.concat(chunks).toString('utf8');
}

// Logs: status, time, tokens. Never the prompt, the answer, the install id or an address.
const log = (o) => console.log(JSON.stringify(o));

export async function debriefHandler(req, res, { store = defaultStore(), now = new Date() } = {}) {
  const t0 = Date.now(); const L = limits();
  const done = (status, body, extra = {}) => { log({ status, ms: Date.now() - t0, ...extra }); reply(res, status, body); };
  if (req.method !== 'POST') return done(405, { reason: 'method' });
  if (!L.enabled) return done(403, { reason: 'disabled' });
  const key = process.env.OPENROUTER_API_KEY;
  if (!key || !store) return done(503, { reason: 'not_configured' });
  if (!(req.headers['content-type'] || '').startsWith('application/json')) return done(415, { reason: 'type' });
  const raw = await readBody(req, L.maxBodyBytes);
  if (raw === null) return done(413, { reason: 'too_long' });
  let body;
  try { body = JSON.parse(raw); } catch { return done(400, { reason: 'bad_request' }); }
  const { installId, prompt } = body ?? {};
  if (typeof installId !== 'string' || !UUID.test(installId) || typeof prompt !== 'string' || prompt.length < 20)
    return done(400, { reason: 'bad_request' });
  if (prompt.length > L.maxPromptChars) return done(413, { reason: 'too_long' });

  const month = now.toISOString().slice(0, 7), day = now.toISOString().slice(0, 10);
  const mKey = `m:${month}:${hashId(installId)}`, dKey = `d:${day}`;
  let used, today, countedMonth = false;
  try {
    used = await store.incr(mKey, 35 * 86400);
    countedMonth = true;
    if (used > L.perInstallPerMonth) { await store.decr(mKey); return done(429, { reason: 'allowance', limit: L.perInstallPerMonth }); }
    today = await store.incr(dKey, 2 * 86400);
    if (today > L.perDay) { await store.decr(mKey); await store.decr(dKey); return done(429, { reason: 'busy' }); }
  } catch {
    if (countedMonth) { try { await store.decr(mKey); } catch { /* best effort */ } }
    return done(503, { reason: 'not_configured' });
  }

  const refund = async () => { try { await store.decr(mKey); await store.decr(dKey); } catch { /* best effort */ } };
  let up;
  try {
    up = await fetch(upstreamUrl(), {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', 'X-Title': 'VoiceDebrief online debrief' },
      body: JSON.stringify({
        model: model(), // fixed here, whatever the app sent
        messages: [{ role: 'user', content: prompt }],
        max_tokens: L.maxAnswerTokens,
        temperature: 0.3,
        provider: { zdr: true, data_collection: 'deny' }, // only zero-data-retention endpoints
        reasoning: { enabled: false },
      }),
      signal: AbortSignal.timeout(40_000),
    });
  } catch { await refund(); return done(502, { reason: 'upstream' }); }
  let data;
  try { data = await up.json(); } catch { data = null; }
  const text = data?.choices?.[0]?.message?.content;
  if (!up.ok || typeof text !== 'string' || !text.trim()) { await refund(); return done(502, { reason: 'upstream' }, { upstream: up.status }); }
  const usage = data.usage ?? {};
  return done(200, {
    text, model: data.model ?? model(), provider: data.provider ?? null,
    inTokens: usage.prompt_tokens ?? null, outTokens: usage.completion_tokens ?? null,
    used, of: L.perInstallPerMonth,
  }, { model: data.model, inTokens: usage.prompt_tokens, outTokens: usage.completion_tokens });
}
