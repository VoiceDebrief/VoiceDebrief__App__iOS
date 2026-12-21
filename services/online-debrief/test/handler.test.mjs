// No mocks and no patches: a real HTTP server on localhost replays a response recorded from a real
// OpenRouter call (test/fixtures), and the handler is driven over real HTTP.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { readFileSync } from 'node:fs';
import { debriefHandler } from '../src/handler.mjs';
import { memoryStore } from '../src/store.mjs';

const fixture = (n) => readFileSync(new URL(`./fixtures/${n}`, import.meta.url), 'utf8');
const PROMPT = 'Summarise my voice note: [00:00] Priya wants the draft contract by Wednesday and a venue is needed.';
const ID = '3f2b8c1e-5a4d-4e8a-9b7c-1d2e3f4a5b6c';

async function listen(handler) {
  const s = http.createServer(handler);
  await new Promise((r) => s.listen(0, '127.0.0.1', r));
  return { s, url: `http://127.0.0.1:${s.address().port}` };
}

// An upstream that replays the recorded answer and remembers what it was sent.
async function upstream(body = fixture('openrouter-haiku-en.json'), status = 200) {
  const seen = [];
  const u = await listen((req, res) => {
    let b = ''; req.on('data', (c) => (b += c));
    req.on('end', () => { seen.push({ headers: req.headers, body: JSON.parse(b) }); res.statusCode = status; res.setHeader('Content-Type', 'application/json'); res.end(body); });
  });
  return { ...u, seen };
}

async function app(opts = {}) {
  const store = opts.store ?? memoryStore();
  const logs = [];
  const orig = console.log; console.log = (...a) => logs.push(a.join(' '));
  const a = await listen((req, res) => debriefHandler(req, res, { store, now: opts.now }));
  return { ...a, store, logs, restore: () => (console.log = orig) };
}

async function post(url, body, headers = { 'Content-Type': 'application/json' }) {
  const r = await fetch(url, { method: 'POST', headers, body: typeof body === 'string' ? body : JSON.stringify(body) });
  return { status: r.status, json: await r.json() };
}

async function setup(env = {}, up) {
  const u = up ?? await upstream();
  Object.assign(process.env, { OPENROUTER_API_KEY: 'test-key-not-real', OPENROUTER_URL: u.url, ...env });
  const a = await app();
  const stop = () => { a.restore(); a.s.close(); u.s.close(); for (const k of Object.keys(env)) delete process.env[k]; };
  return { a, u, stop };
}

test('answers with the recorded text and forces model, ZDR, answer size and reasoning', async () => {
  const { a, u, stop } = await setup();
  try {
    const r = await post(a.url, { installId: ID, prompt: PROMPT, model: 'openai/gpt-5', max_tokens: 99999, provider: { zdr: false } });
    assert.equal(r.status, 200);
    assert.match(r.json.text, /## Key points/);
    assert.equal(r.json.used, 1);
    const sent = u.seen[0].body;
    assert.equal(sent.model, 'anthropic/claude-haiku-5.5');
    assert.equal(sent.max_tokens, 800);
    assert.deepEqual(sent.provider, { zdr: true, data_collection: 'deny' });
    assert.deepEqual(sent.reasoning, { enabled: false });
    assert.equal(sent.messages.length, 1);
    assert.equal(u.seen[0].headers.authorization, 'Bearer test-key-not-real');
  } finally { stop(); }
});

test('portuguese recording replays too and keeps its three headings', async () => {
  const { a, stop } = await setup({}, await upstream(fixture('openrouter-haiku-pt-PT.json')));
  try {
    const r = await post(a.url, { installId: ID, prompt: PROMPT });
    assert.equal(r.status, 200);
    for (const h of ['## Key points', '## Actions', '## In one sentence']) assert.ok(r.json.text.includes(h));
  } finally { stop(); }
});

test('a device past its monthly allowance is refused with reason allowance, other devices are not', async () => {
  const { a, stop } = await setup({ LIMIT_PER_INSTALL_MONTH: '2' });
  try {
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 200);
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 200);
    const third = await post(a.url, { installId: ID, prompt: PROMPT });
    assert.equal(third.status, 429); assert.equal(third.json.reason, 'allowance');
    const other = '9a8b7c6d-1111-4222-8333-444455556666';
    assert.equal((await post(a.url, { installId: other, prompt: PROMPT })).status, 200); // another device is unaffected
  } finally { stop(); }
});

test('a day ceiling for all devices turns the feature off with reason busy', async () => {
  const { a, stop } = await setup({ LIMIT_PER_DAY: '1' });
  try {
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 200);
    const r = await post(a.url, { installId: '9a8b7c6d-1111-4222-8333-444455556666', prompt: PROMPT });
    assert.equal(r.status, 429); assert.equal(r.json.reason, 'busy');
  } finally { stop(); }
});

test('refuses without calling the model: bad id, short prompt, too long, wrong type, bad json, GET', async () => {
  const { a, u, stop } = await setup({ LIMIT_PROMPT_CHARS: '500' });
  try {
    assert.equal((await post(a.url, { installId: 'nope', prompt: PROMPT })).status, 400);
    assert.equal((await post(a.url, { installId: ID, prompt: 'hi' })).status, 400);
    assert.equal((await post(a.url, { installId: ID, prompt: 'x'.repeat(501) })).status, 413);
    assert.equal((await post(a.url, 'not json')).status, 400);
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT }, { 'Content-Type': 'text/plain' })).status, 415);
    assert.equal((await fetch(a.url)).status, 405);
    assert.equal(u.seen.length, 0);
  } finally { stop(); }
});

test('a body over the size limit is 413', async () => {
  const { a, stop } = await setup({ LIMIT_BODY_BYTES: '1000' });
  try {
    const r = await post(a.url, { installId: ID, prompt: 'x'.repeat(5000) });
    assert.equal(r.status, 413);
  } finally { stop(); }
});

test('kill switch and missing key refuse', async () => {
  const off = await setup({ DEBRIEF_ENABLED: '0' });
  try { assert.equal((await post(off.a.url, { installId: ID, prompt: PROMPT })).json.reason, 'disabled'); } finally { off.stop(); }
  const nokey = await setup();
  try {
    delete process.env.OPENROUTER_API_KEY;
    assert.equal((await post(nokey.a.url, { installId: ID, prompt: PROMPT })).json.reason, 'not_configured');
  } finally { nokey.stop(); }
});

test('an upstream failure is 502 and gives the allowance back', async () => {
  const { a, stop } = await setup({ LIMIT_PER_INSTALL_MONTH: '1' }, await upstream('{"error":{"message":"No endpoints"}}', 404));
  try {
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 502);
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 502); // still has its one debrief left
  } finally { stop(); }
});

test('logs hold status, time and tokens, never the prompt, the answer or the install id', async () => {
  const { a, stop } = await setup();
  try {
    const r = await post(a.url, { installId: ID, prompt: PROMPT });
    const all = a.logs.join('\n');
    assert.ok(all.includes('"status":200'));
    assert.ok(!all.includes('Priya'));
    assert.ok(!all.includes(ID));
    assert.ok(!all.includes(r.json.text.slice(0, 20)));
  } finally { stop(); }
});

test('no source file logs the body, the prompt or the install id', () => {
  for (const f of ['../src/handler.mjs', '../api/debrief.mjs']) {
    const src = readFileSync(new URL(f, import.meta.url), 'utf8');
    for (const m of src.matchAll(/console\.\w+\(([^)]*)\)|\blog\(([^)]*)\)/g)) {
      assert.ok(!/(prompt|installId|body|text|raw)\b/.test(m[1] ?? m[2] ?? ''), `${f}: ${m[0]}`);
    }
  }
});

test('if the daily counter fails, the monthly count is given back', async () => {
  const inner = memoryStore();
  const flaky = { incr: async (k, t) => { if (k.startsWith('d:')) throw new Error('down'); return inner.incr(k, t); }, decr: (k) => inner.decr(k) };
  const u = await upstream();
  Object.assign(process.env, { OPENROUTER_API_KEY: 'test-key-not-real', OPENROUTER_URL: u.url, LIMIT_PER_INSTALL_MONTH: '1' });
  const a = await app({ store: flaky });
  try {
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 503);
    assert.equal(await inner.incr('m:probe'), 1);
    flaky.incr = (k, t) => inner.incr(k, t); // the store is back
    assert.equal((await post(a.url, { installId: ID, prompt: PROMPT })).status, 200); // its one debrief was not lost
  } finally { a.restore(); a.s.close(); u.s.close(); delete process.env.LIMIT_PER_INSTALL_MONTH; delete process.env.OPENROUTER_URL; delete process.env.OPENROUTER_API_KEY; }
});
