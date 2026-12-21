# Online debrief service

A Vercel function that writes a debrief from a transcript, for devices without Apple Intelligence. It is
opt-in in the app, and only the transcript text reaches it, never the recording.

`POST /api/debrief` with `{ "installId": "<uuid>", "prompt": "<the app's debrief prompt>" }`.
It forces the model (Claude Haiku 5.5), zero data retention routing, a short answer and no reasoning,
whatever the app sends. `GET /api/health` says whether it is switched on.

**Limits** (environment variables, defaults in `src/limits.mjs`): `LIMIT_PER_INSTALL_MONTH` 30,
`LIMIT_PER_DAY` 500, `LIMIT_BODY_BYTES` 65536, `LIMIT_PROMPT_CHARS` 40000, `LIMIT_ANSWER_TOKENS` 800.
`DEBRIEF_ENABLED=0` is the kill switch. The install id is a random id the app makes; it is not proof of
anything, so the daily ceiling and the OpenRouter key's own spend limit are the hard stops. App Attest
comes before external TestFlight.

**Needs** (never committed): `OPENROUTER_API_KEY`, and a Redis REST store for the counters
(`KV_REST_API_URL`, `KV_REST_API_TOKEN`, as the Vercel Marketplace Upstash integration names them). With
no store the function refuses (503) rather than run without limits.

**Privacy**: nothing about a note is stored, only counts under a hash of the install id. Logs hold
status, time and token counts. A test fails if a log call names the prompt, body or install id.

Tests: `node --test test/*.test.mjs` (no packages). Fixtures are real OpenRouter answers recorded from
invented notes.
