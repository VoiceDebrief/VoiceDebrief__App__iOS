# Large uploads on SG/Send and sgit vaults: what the published sources say

Collected 8 December 2026 for an iOS (Swift) client. Read-only GETs only, no access token sent, nothing created. Raw fetches are under `/tmp/claude-0/s/380687723254/scratchpad/docs/` (sgit.ai pages as `sgit_*.md`, the two OpenAPI files as `*_api_openapi.json`, the send.sgraph.ai and vault browser code under `web/`, the sgit-ai 0.27.0 wheel unpacked under `pypi/x/`).

Sources fall into three kinds, and they are marked as such below:

- **Docs**: prose pages written for people and agents (sgit.ai, api.send.sgit.ai, sgraph.ai).
- **Spec**: the live server's own OpenAPI document.
- **Code**: the clients that actually do large uploads today (the send.sgraph.ai browser client, the dev.vault.sgraph.ai vault library, and the `sgit-ai` Python CLI from PyPI). The docs do not give response shapes; only the code does. Code is evidence of what works, not a published contract.

## 1. The live server (spec and measured GETs)

### Where the API description lives

- `https://dev.send.sgraph.ai/openapi.json` returns **404** (an HTML "Page Not Found"). `https://send.sgraph.ai/openapi.json` returns **403** (S3 AccessDenied).
- The real one is at **`/api/openapi.json`** on both hosts (200, JSON), with Swagger UI at `/api/docs`. `/llms.txt` does not exist on either Send host (404 dev, 403 prod).
- `GET /api/info/version` returns `{"version":"v1.35.0"}` on **both** dev and prod. The OpenAPI `info.version` disagrees: dev says `v0.34.6`, prod says `v0.32.4`. The route lists also differ (dev has `/api/vault/append/*` including `blob-upload`, `blob-url`, `blob-delete`; prod still has `/api/vault/inbox/*`). Treat the OpenAPI `info.version` as stale.

### Capabilities (measured, no token needed)

`GET /api/presigned/capabilities`, identical on dev and prod:

```
{"presigned_upload":true,"multipart_upload":true,"presigned_download":true,"direct_upload":true,
 "max_part_size":10485760,"min_part_size":5242880,"max_parts":10000}
```

So parts are between 5 MiB (5242880) and 10 MiB (10485760), at most 10000 parts. No overall size cap and no URL expiry are reported here.

### Routes in the OpenAPI that concern large files

Every one of these declares its 200 response as an empty schema `{}`, so **the spec gives no response fields at all**. Request bodies:

**Transfers, presigned family** (`/api/presigned/...`)

| Method and path | Request (from the spec) |
|---|---|
| `GET /api/presigned/capabilities` | none |
| `POST /api/presigned/initiate` | `Schema__Presigned__Initiate__BaseModel`: `transfer_id` (string), `num_parts` (integer), `file_size_bytes` (integer) |
| `POST /api/presigned/complete` | `Schema__Presigned__Complete__BaseModel`: `transfer_id` (string), `upload_id` (string, default ""), `parts` (array of untyped items, default []) |
| `POST /api/presigned/cancel/{transfer_id}/{upload_id}` | path parameters only, no body |
| `GET /api/presigned/upload-url/{transfer_id}` | path only. A single presigned PUT, apparently; no doc or client describes it |
| `GET /api/presigned/download-url/{transfer_id}` | path only |

**Vault presigned family** (`/api/vault/presigned/...`)

| Method and path | Request (from the spec) |
|---|---|
| `POST /api/vault/presigned/initiate/{vault_id}` | `Schema__Vault__Presigned__Initiate__BaseModel`: `file_id` (string, default ""), `num_parts` (integer), `file_size_bytes` (integer) |
| `POST /api/vault/presigned/complete/{vault_id}` | `Schema__Vault__Presigned__Complete__BaseModel`: `file_id`, `upload_id` (strings, default ""), `parts` (array, default []) |
| `POST /api/vault/presigned/cancel/{vault_id}` | `Schema__Vault__Presigned__Cancel__BaseModel`: `upload_id`, `file_id` (strings, default "") |
| `GET /api/vault/presigned/read-url/{vault_id}/{file_id}` | path only |

**Transfers, direct family**: `POST /api/transfers/create` takes `Schema__Transfer__Create__BaseModel`: `file_size_bytes`, `content_type_hint`, `transfer_id`, `max_downloads`, `auto_delete` (default false), `expires_at` (integer, default 0), `delete_auth_hash`, `allow_recreate` (default false). `POST /api/transfers/upload/{transfer_id}` has no declared body (the docs say raw bytes). `POST /api/transfers/complete/{transfer_id}` has no body. Every token-gated route also lists an `access_token` query parameter.

**Append lane blobs (dev only)**: `POST /api/vault/append/blob-upload/{vault_id}`, `POST /api/vault/append/blob-url/{vault_id}`, `POST /api/vault/append/blob-delete/{vault_id}`, no declared body or response. No doc or client describes them.

The request schemas for all the presigned models are identical on dev and prod.

### Measured behaviour of the GET routes (no token)

- `GET /api/vault/presigned/read-url/{vault_id}/{file_id}` returned **200 with no token**, on dev and prod, even for a vault id and object id that do not exist: `{"url":"https://745506449035--sgraph-send-transfers--eu-west-2.s3.amazonaws.com/sg-send__data/sg-send-api__v1.0/shared/vault/ab/abcdefgh12345678/bare/data/obj-cas-imm-000000000000/payload?X-Amz-...&X-Amz-Expires=3600&X-Amz-SignedHeaders=host&...","expires_in":3600}` (signature and session token removed here). So the read URL expires after **3600 seconds**, it is a SigV4 URL signed for `host` only (a `Range` header is allowed), and the S3 key is `.../shared/vault/{first two chars of vault_id}/{vault_id}/{file_id}/payload`. The server does not check the object exists before signing.
- `GET /api/presigned/download-url/{id}` with no token: 404 `{"detail":"Transfer not found"}` on both (for an unknown id).
- `GET /api/presigned/upload-url/{id}` with no token: dev 404 `Transfer not found`, prod **401** `{"detail":"Access token required"}`. The two hosts gate this differently.
- `GET /api/vault/append/limits` (dev; 404 on prod) reports, among other things: `"max_inline_payload":4400000`, `"fetch_content_ceiling":5500000`, `"token_lane_blob_ceiling":26214400` (25 MiB), `"blob_put_expiry":300`, `"blob_get_expiry":300`, `"presigned_blobs":true`, and `"blobs"` in `features`. This is the only place a presigned **PUT** expiry is stated, and it is for append blobs, not for multipart parts.

## 2. sgit.ai (docs, site v0.7.87)

### `https://sgit.ai/api/vault-objects.html` (`.md` twin)

The only large-file sentence: "Large blobs go through presigned URLs rather than the request body: `POST /api/vault/presigned/initiate|complete|cancel/{vault_id}` and `GET /api/vault/presigned/read-url/{vault_id}/{file_id}`." It gives no threshold, fields, part size, expiry or completion detail. The direct routes are `PUT /api/vault/write/{vault_id}/{file_id}` (raw ciphertext body, access token plus write key) and `POST /api/vault/batch/{vault_id}` (max 100 operations). `read-base64` has an "around 3.75 MB ceiling". Storage layout: large blobs are ordinary `bare/data/obj-cas-imm-{hex}` objects.

### `https://sgit.ai/api/transfers.html`

- Three calls: `POST /api/transfers/create`, `POST /api/transfers/upload/{id}` ("Raw bytes: not base64, not multipart. `Content-Type: application/octet-stream`"), `POST /api/transfers/complete/{id}` ("Nothing is downloadable until this call lands").
- Size table: "Direct upload: keep the encrypted payload under ~4 MB". "Multipart / presigned: Larger. Needs the S3 backend, check `GET /api/presigned/capabilities` first."
- "The ~4 MB figure is a working limit rather than a published one: the Lambda URL caps a request body at 6 MB and the browser client switches to presigned at 5 MB." It adds that audio does not compress.
- It names no multipart route, field, part size, expiry or completion call. Downloads: `GET /api/transfers/download/{id}` (public) and `download-base64`; nothing on presigned download or ranges.
- Payload overhead: ciphertext is plaintext plus 28 bytes (12-byte IV prepended, 16-byte GCM tag). This is one AES-GCM operation over the whole SGMETA-wrapped file, so the docs describe no chunked encryption: a large upload is the single ciphertext cut into byte ranges.

### `https://sgit.ai/api/errors.html`

413 means "payload over 5 MB" (stated for append writes). `read-base64` response limit ~3.75 MB: "use presigned reads above this". Nothing on multipart.

### `https://sgit.ai/api/authentication.html`, `https://sgit.ai/api/index.html`

Nothing on large files. The index says the API section is from an audit at server v0.33.54.

### `https://sgit.ai/docs/vault/vault-from-javascript.html`

"Files over 4 MB are fetched through a presigned S3 URL automatically." The wire table lists `GET /api/vault/presigned/read-url/<vault_id>/<path>`, auth "none", for "files over 4 MB". It says nothing about how the JS library **writes** a large file (see section 5: it does not use presigned upload).

### Other sgit.ai pages (found by searching `llms-full.txt`)

- Performance page (`/demos/fractal-graphs/performance.md`) and the static-hosting page: "Anything over **4 MB** already takes it, because that is the safe margin under the serverless base64 response limit of about 4.7 MB. The client asks the API for a presigned URL and then fetches the bytes straight from storage." Also: the batch endpoint returns 502 on large responses; "The CLI chunks at 50, and on a 502 it splits the chunk and then falls back to presigned S3 reads per file." It suggests "ranged and parallel GETs, which is how a 100 MB or 500 MB object should be read", as a direction, not a documented route.
- A cross-team brief notes the CLI's presigned fallback was "untested under CORS from a browser origin". Not relevant to iOS, which has no CORS.
- No sgit.ai page documents a presigned upload request or response field, part size, or expiry. There is no `/api/presigned.md` (404).

## 3. api.send.sgit.ai (docs, client v0.1.1, 20 October 2026)

- Reality table: "Presigned or multipart uploads for payloads over 4 MB: **proposed**. `send-transfers.js` refuses with ETOOLARGE; the server route exists on send.sgraph.ai."
- "Direct uploads over 4 MB are refused with `ETOOLARGE`; presigned uploads are proposed." `ETOOLARGE` also covers a 413 from the server.
- Vault large reads: "`GET /api/vault/presigned/read-url/...` for files over 4 MB. The vendored library makes these calls."
- Its in-memory test server reports `GET /api/presigned/capabilities` as no presigned support.
- So this client has nothing usable for large uploads.

## 4. sgraph.ai (docs)

`https://sgraph.ai/llms.txt` is a library of articles and walkthroughs. Nothing in it is about the API, presigned URLs or large uploads.

## 5. The clients that do it (code)

### send.sgraph.ai browser client (transfers)

Files: `https://send.sgraph.ai/_common/js/api-client.js`, `.../components/send-upload/upload-engine.js`, `.../components/send-upload/upload-constants.js`, `.../components/send-download/send-download.js`.

- Threshold: `MAX_FILE_SIZE_DIRECT = 5 * 1024 * 1024` (5 MiB, measured on the **encrypted** length); `MAX_FILE_SIZE_PRESIGNED = 10 * 1024 * 1024 * 1024` (10 GiB, a UI limit); `PARALLEL_UPLOADS = 5`.
- Decision: presigned when `encrypted.byteLength > MAX_FILE_SIZE_DIRECT && capabilities.multipart_upload`.
- Flow: `POST /api/transfers/create` (as for a small file) gives `transfer_id`; then
  1. `partSize = capabilities.max_part_size || 10 MiB`; `numParts = ceil(size / partSize)`.
  2. `POST /api/presigned/initiate` with `{transfer_id, file_size_bytes, num_parts}` and the access token header. Response read: `upload_id`, `part_urls` (array of `{part_number, upload_url}`).
  3. For each part: `PUT` the byte slice to `upload_url` with no auth headers; read the `ETag` response header.
  4. `POST /api/presigned/complete` with `{transfer_id, upload_id, parts: [{part_number, etag}]}`.
  5. On any failure: `POST /api/presigned/cancel/{transfer_id}/{upload_id}`, best effort.
  6. Then `POST /api/transfers/complete/{transfer_id}` as for a small file.
- Download: `GET /api/presigned/download-url/{id}` with the auth headers; reads `download_url` from the response and GETs it whole; falls back to `GET /api/transfers/download/{id}`. No range reads.
- Note: the browser cuts parts at `max_part_size` (10 MiB), so it uses whatever the server's capabilities say rather than the part size in the initiate response.

### dev.vault.sgraph.ai vault library (`_common/js/lib/sg-send/sg-send.js`, `sg-vault/*.js`)

- `SGVault.LARGE_BLOB_THRESHOLD = 4 * 1024 * 1024` (encrypted bytes), marked as matching sgit's constant. Tree entries carry `large: true` for such blobs.
- Read: `vaultReadLarge` calls `GET /api/vault/presigned/read-url/{vaultId}/{filePath}` with no auth, reads `url` from the JSON, GETs it whole; falls back to `vaultRead` on any failure.
- Write: the library has **no** call to `/api/vault/presigned/initiate`. Large blobs written from the browser go through the ordinary batch or write path.

### sgit-ai 0.27.0 CLI (PyPI wheel; `sgit_ai/network/api/Vault__API.py`, `sgit_ai/core/actions/push/Vault__Batch.py`)

This is the one client that does vault multipart upload, and it is the best evidence for the response shapes.

- Constants: `LARGE_BLOB_THRESHOLD = 4 * 1024 * 1024` ("safe margin under Lambda base64 limit (~4.7 MB)"); `LARGE_PART_SIZE = 10 * 1024 * 1024` ("10 MB per part (server max)"); `PRESIGNED_PART = 8 * 1024 * 1024` (bytes per Range request on download); `PRESIGNED_WORKERS = 8`.
- Upload (`_upload_large`, used by push for any blob whose ciphertext is over 4 MiB):
  1. `num_parts = max(1, ceil(len / 10 MiB))`.
  2. `POST /api/vault/presigned/initiate/{vault_id}`, headers `x-sgraph-access-token` and `x-sgraph-vault-write-key`, body `{file_id, file_size_bytes, num_parts}` where `file_id` is the full path, for example `bare/data/obj-cas-imm-{hex}`. The docstring gives the response as `{ upload_id, part_urls: [{part_number, upload_url}], part_size }` and says "num_parts=0 lets the server auto-calculate (10 MB per part)". The code uses `result.get('part_size', 10 MiB)` and slices `ciphertext[(part_number-1)*part_size : +part_size]`.
  3. `PUT` each part to `upload_url` with `Content-Type: application/octet-stream`, all parts in parallel; reads the `ETag` header. Refuses any `upload_url` that is not https.
  4. `POST /api/vault/presigned/complete/{vault_id}` with `{file_id, upload_id, parts: [{part_number, etag}]}` sorted by part number.
  5. On failure: `POST /api/vault/presigned/cancel/{vault_id}` with `{upload_id, file_id}`, best effort.
  6. If initiate fails with a "no S3" signal (`presigned_not_available`, `S3 storage mode`, HTTP 400, 404 or 501), it puts the blob in the normal batch instead (base64 in JSON). The ref and tree still go through `POST /api/vault/batch/{vault_id}` afterwards: the large blob is uploaded first, then the commit that references it.
- Read: `GET /api/vault/presigned/read-url/{vault_id}/{file_id}` (file_id URL-encoded). The docstring says the response is `{ url: str, expires_in: int }` and "Auth is required at the gateway", but measured above it answers with no token. The code accepts `url` or `presigned_url`. It downloads in parallel `Range: bytes=start-end` requests of 8 MiB, 8 at a time, accepts a 200 (whole file) from a host that ignores Range, checks the total length, and caches the URL until 30 seconds before `expires_in` (default 300 if absent).

## 6. Where sources disagree

1. **Threshold.** sgit.ai transfers page: keep under "~4 MB", and "the browser client switches to presigned at 5 MB". Browser code: 5 MiB on encrypted bytes. Vault docs, the vault library and the CLI: 4 MiB (4194304) on encrypted bytes. api.send.sgit.ai: 4 MB. Server limits: `max_inline_payload` 4400000; Lambda body 6 MB (docs). A safe client choice is 4 MiB for both.
2. **Part size.** Capabilities: 5 to 10 MiB. CLI comment: 10 MB is the server maximum, and `num_parts=0` means the server picks 10 MB parts. The browser uses `max_part_size`. Nothing documents what happens when `num_parts` would make parts under the 5 MiB minimum (for example, an 8 MiB file in two parts). Both clients avoid it by using 10 MiB parts, so a file up to 10 MiB is one part.
3. **Read-url auth.** sgit.ai docs and the vault library: none. CLI docstring: required. Measured: none needed, on dev and prod.
4. **Download-url auth.** The browser sends auth headers to `/api/presigned/download-url/{id}`; the transfers docs say downloads are public. Unauthenticated GET for an unknown id gave 404, not 401, so it does not seem to need a token, but this was not tested on a real transfer.
5. **upload-url gating** differs between dev (404 without a token) and prod (401).
6. **Versions.** `/api/info/version` says v1.35.0 on both hosts; the OpenAPI says v0.34.6 (dev) and v0.32.4 (prod); the sgit.ai API pages were audited at v0.33.54.
7. **OpenAPI location.** The brief's `/openapi.json` does not exist; it is `/api/openapi.json`.
8. **Responses.** The OpenAPI declares no response schema for any of these routes. Every response field above (`upload_id`, `part_urls`, `part_number`, `upload_url`, `part_size`, `url`, `expires_in`, `download_url`) comes from client code or a measured GET, not from a published contract.

## 7. What no source says

- The expiry of the multipart part `upload_url`s (only read URLs, 3600 s measured, and append blob PUTs, 300 s from `limits`, are stated).
- The response of `/api/presigned/complete` and `/api/vault/presigned/complete`, and whether it returns a size or hash.
- Whether a part can be re-requested (no "get part URL" route exists; a lost part URL means cancel and start again).
- Whether completing a vault upload checks that the object id matches the SHA-256 of the ciphertext.
- Range download for transfers (only the CLI does ranges, and only for vault objects).
- A maximum object size on the server, apart from 10000 parts times 10 MiB, which is about 97.7 GiB, and the browser's 10 GiB UI limit.
- How to use the append blob routes (`blob-upload`, `blob-url`, `blob-delete`) beyond their names and the limits figures.
