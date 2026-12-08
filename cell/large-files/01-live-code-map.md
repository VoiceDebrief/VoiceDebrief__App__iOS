# SG/Send large file upload: code-verified map

Source: shallow clone of `the-cyber-boardroom/SGraph-AI__App__Send` at `/home/user/ext/send`, commit
`522192cdb262551bd495452b4503869ce306690c` (25 Nov 2026), server version file `sgraph_ai_app_send/version` = `v0.34.6`.
Every claim below carries a `file:line` reference. Where the code does not say something, this map says so.

Path abbreviations used throughout:

| Short | Full path (relative to repo root) |
|---|---|
| `U/` | `sgraph_ai_app_send/lambda__user/` |
| `UI3/` | `sgraph_ai_app_send__ui__user/v0/v0.3/` |
| `SHARE/` | `sgraph_ai_app_send__ui__share/v0/v0.4/v0.4.0/en-gb/` |
| `OPEN/` | `sgraph_ai_app_send__ui__open/v0/v0.4/v0.4.0/en-gb/` |
| `VLT/` | `sgraph_ai_app_send__ui__vault/v0/v0.2/v0.2.3/_common/js/lib/` |

---

## 0. Which browser client is live

- The user UI is deployed as an overlay chain: all `v0.3.x` directories are discovered, sorted, and deployed in order onto `latest/`; `v0.3.0` is the base (`.github/workflows/deploy-ui-user.yml:3-9`, `:74-81`, `:141-180`). So the live user tree is `v0.3.0` + `v0.3.1` + `v0.3.2` + `v0.3.3` overlays. `v0.3.3` only adds `send-browse--v0.3.2.js` (a viewer), so the upload engine, constants and API client come from `v0.3.0`, patched by `v0.3.2` (`UI3/v0.3.2/en-gb/index.html:84`, `:112-119`, `:149-156`).
- A newer sender tree exists: `v0.4.0` "share" at `/en-gb/share/` (`.github/workflows/deploy-ui-share.yml:3-18`) and a receiver tree "open" at `/en-gb/open/` (`deploy-ui-user.yml:158-162`). These share the same `latest/` prefix. The code does not show which URL a user lands on by default.
- The server-side constants `APP_SEND__UI__USER__MAJOR__VERSION = "v0/v0.2"` / `LATEST__VERSION = "v0.2.0"` (`U/user__config.py:16-17`) are stale relative to what the workflow deploys.
- The large-file logic in `SHARE/` is a copy of `UI3/v0.3.0` with the v0.3.2 secret-mode patch merged inline; the multipart code is byte-for-byte the same (verified by `diff`; see `SHARE/_common/js/components/send-upload/upload-engine.js:90-93`, `:164-195`; `SHARE/_common/js/api-client.js:210-280`). `OPEN/_common/js/api-client.js` is identical to `SHARE/_common/js/api-client.js`.

So, for transfers, there is effectively one client algorithm in two copies. It is described below from `UI3/v0.3.0`.

---

## 1. Transfers: full large-file sequence

### 1.1 Threshold and the capabilities check

- On load the upload component calls `GET /api/presigned/capabilities` and, if `multipart_upload` is true, raises the max file size from 5 MB to 10 GB; on any error it silently stays on direct upload (`UI3/v0.3.0/_common/js/components/send-upload/send-upload.js:83-92`).
- Constants: `MAX_FILE_SIZE_DIRECT = 5 * 1024 * 1024`, `MAX_FILE_SIZE_PRESIGNED = 10 * 1024 * 1024 * 1024`, `PARALLEL_UPLOADS = 5` (`UI3/v0.3.0/_common/js/components/send-upload/upload-constants.js:29-32`).
- The pre-upload size check is against the *plaintext* file (or folder total) size (`send-upload.js:477-482`).
- The switch to multipart is made on the *encrypted* byte length: `encrypted.byteLength > MAX_FILE_SIZE_DIRECT && capabilities && capabilities.multipart_upload` (`upload-engine.js:71-77`). Strictly greater than 5,242,880 bytes of ciphertext. Otherwise the whole ciphertext goes to `POST /api/transfers/upload/{id}`.
- The single presigned PUT route `GET /api/presigned/upload-url/{transfer_id}` exists on the server (`U/fast_api/routes/Routes__Presigned.py:127-136`) but no browser client calls it (grep of `UI3/`, `SHARE/`, `OPEN/` finds no caller).

`GET /api/presigned/capabilities` (no auth check; `Routes__Presigned.py:59-60`) returns exactly (`U/service/Service__Presigned_Urls.py:252-259`):

```json
{ "presigned_upload": bool, "multipart_upload": bool, "presigned_download": bool,
  "direct_upload": true, "max_part_size": 10485760, "min_part_size": 5242880, "max_parts": 10000 }
```

The three booleans are all `is_s3_mode()` = storage mode is S3 and an S3 client is wired (`Service__Presigned_Urls.py:37-38`). Pinned by `tests/unit/lambda__user/fast_api/routes/test_Routes__Presigned.py:23-34`, `:118-133` (memory mode only).

### 1.2 Sequence (S3 mode, ciphertext > 5 MB)

| # | Call | Auth | Request | Response |
|---|---|---|---|---|
| 1 | `POST /api/transfers/create` | `x-sgraph-access-token` | JSON `{file_size_bytes, content_type_hint}` plus optional `transfer_id` (token mode), `max_downloads`, `auto_delete`, `expires_at`, `delete_auth_hash`, `allow_recreate` | `{transfer_id, upload_url}` where `upload_url = "/api/transfers/upload/{id}"` |
| 2 | `POST /api/presigned/initiate` | `x-sgraph-access-token` | JSON `{transfer_id, file_size_bytes, num_parts}` | `{transfer_id, upload_id, part_urls:[{part_number, upload_url}], part_size}` |
| 3 | `PUT {part_urls[i].upload_url}` direct to S3, up to 5 at once | none (presigned) | raw bytes of slice i, no headers set by the client | S3 response; client reads `ETag` header |
| 4 | `POST /api/presigned/complete` | `x-sgraph-access-token` | JSON `{transfer_id, upload_id, parts:[{part_number, etag}]}` | `{transfer_id, status:"assembled", etag}` |
| 5 | `POST /api/transfers/complete/{id}` | `x-sgraph-access-token` | no body | `{transfer_id, download_url:"/d/{id}", transparency:{...}}` |
| on error in 3 or 4 | `POST /api/presigned/cancel/{transfer_id}/{upload_id}` | `x-sgraph-access-token` | no body | `{transfer_id, status:"cancelled"}` |

References:

- Step 1 client: `UI3/v0.3.0/_common/js/api-client.js:85-102`, patched with secret fields at `UI3/v0.3.2/_common/js/api-client-v032.js:24-45`; token mode posts its own body with `transfer_id` (`upload-engine.js:101-120`). Server route and schema: `U/fast_api/routes/Routes__Transfers.py:87-107`, `U/schemas/Schema__Transfer.py:16-24`. Server creates `meta.json` with `status:"pending"` (`U/service/Transfer__Service.py:57-91`). A client-supplied id must match `^[a-f0-9]{12}$` and be unused, else 400 / 409 (`Transfer__Service.py:44`, `:64-68`; `Routes__Transfers.py:101-105`). Note: `file_size_bytes` sent here is the size of the SGMETA-wrapped *plaintext*, not the ciphertext (`upload-engine.js:44-45`, `:64-66`), so the stored record is 28 bytes smaller than the S3 object (12-byte IV + 16-byte tag; the tag length is Web Crypto's AES-GCM default, not stated in this repo).
- Step 2 client: `api-client.js:189-204`; part count `numParts = Math.ceil(encrypted.byteLength / partSize)` with `partSize = capabilities.max_part_size || 10 MiB` (`upload-engine.js:124-127`). Server: `Routes__Presigned.py:66-85`, `Schema__Presigned.py` `Schema__Presigned__Initiate` fields `transfer_id: Safe_Str__Id`, `num_parts: Safe_UInt`, `file_size_bytes: Safe_UInt__FileSize` (`U/schemas/Schema__Presigned.py:13-16`; complete body schema `:36-39`). Errors: 404 `transfer_not_found`, 409 `transfer_not_pending`, 400 `presigned_not_available` / `too_many_parts` / other (`Routes__Presigned.py:75-84`).
- Step 3 client: `upload-engine.js:131-151`, `api-client.js:206-213` (`fetch(url, {method:'PUT', body:data})`, throws on non-2xx, returns `res.headers.get('ETag')` verbatim, quotes included). No `Content-Type`, no checksum header, no `Content-MD5`.
- Step 4 client: `api-client.js:215-230`; server `Routes__Presigned.py:91-104`, `Service__Presigned_Urls.py:115-157`. The server sorts parts by `part_number` before calling S3 (`:129-130`), so the client may send them in any order, but every element must have `etag` and `part_number` keys (`:125-127`; a missing key raises a Python `KeyError`, which is not caught, so a 500).
- Step 5: `api-client.js:120-130`, `Routes__Transfers.py:129-151`, `Transfer__Service.py:106-125`. Succeeds only if the payload object exists (`has_payload` = `file__exists` on the payload key, `:41-42`, `:110-111`). It also records a token use `upload_completed` when an admin service is configured (`Routes__Transfers.py:140-149`).
- Abort client: `upload-engine.js:153-156`, `api-client.js:232-239` (best effort, errors swallowed, `upload_id` not URL-encoded). Server: `Routes__Presigned.py:110-121`, `Service__Presigned_Urls.py:163-183`.

### 1.3 Part sizing

- Client: fixed 10 MiB slices from the capabilities value, last part shorter (`upload-engine.js:125`, `:136-138`). It ignores the `part_size` the server returns.
- Server: if `num_parts` is 0/absent, `part_size = 10 MiB` and `num_parts = ceil(size / 10 MiB)`; if the client gives `num_parts`, the server keeps that count and computes `part_size = max(5 MiB, ceil(size / num_parts))` (`Service__Presigned_Urls.py:60-64`). It then pre-signs exactly `num_parts` URLs, `PartNumber` 1..N (`:80-90`). Over 10,000 parts is refused (`:66-67`).
- Consequence: for, say, 25 MiB the client asks for 3 parts and slices 10/10/5, the server records `part_size` ≈ 8.33 MiB. S3 does not care (only non-last parts must be at least 5 MiB), so this is harmless but the stored `part_size` is wrong.

### 1.4 Concurrency, retries, expiry

- Pool of `PARALLEL_UPLOADS = 5` using a `Set` and `Promise.race` (`upload-engine.js:144-151`).
- **Likely bug:** the pool callback is `var p = uploadOnePart(i).then(function() { active.delete(p); });` (`upload-engine.js:147`, same in `SHARE/.../upload-engine.js:187`). `p` is function-scoped (`var`), so each completion deletes whichever promise `p` currently names, not its own. Once the first part completes, a resolved promise stays in the set, every later `Promise.race` resolves at once, and the remaining parts all start together (the cap of 5 stops holding). A still-pending promise can also be dropped from the set before `await Promise.all(active)` (`:151`), so `completeMultipart` can run with a hole in `completedParts` (serialised as `null`), which the server would turn into a 500 (see 1.2). This is from reading the code; no test exercises it.
- No per-part retry anywhere: one failed PUT rejects the pool, the client calls cancel and rethrows (`upload-engine.js:153-156`). No resume.
- Part URLs and the download URL expire after 3600 s (`Service__Presigned_Urls.py:26-27`, `:88`). All URLs are minted at initiate time and there is no route to re-sign a part, so an upload that runs past an hour fails.
- Retrying a failed upload in token (friendly key) mode reuses the same derived `transfer_id` (`upload-engine.js:62-64`, `UI3/v0.3.0/_common/js/components/send-upload/upload-crypto.js:121-130`), which the server refuses with 409 because the pending record still exists (`Transfer__Service.py:67-68`); the client message is "Transfer ID collision - please retry" (`upload-engine.js:116`).

### 1.5 Access token rules

- Header name `x-sgraph-access-token` (`U/user__config.py:26`). Browser stores it in `localStorage['sgraph-send-token']` and only sends it if it matches `/^[a-z0-9_-]+$/i` (`api-client.js:47-73`).
- `Routes__Presigned.check_access_token` reads only the header (`Routes__Presigned.py:29-53`). With an admin service configured: missing token 401, lookup 404 401, status not `active` 401, lookup failure 503. Without one: if env `SGRAPH_SEND__ACCESS_TOKEN` is unset, anything passes; otherwise exact match or 401.
- `Routes__Transfers.check_access_token` also accepts an `access_token` argument or `?access_token=` query and sanitises with `Safe_Str__Id` (`Routes__Transfers.py:37-71`). The presigned routes do not sanitise.
- Checked on: create, upload, complete (transfers); initiate, complete, cancel, upload-url (presigned). Not checked on: capabilities, download-url, transfers info/download/download-base64 (`Routes__Presigned.py:59-60`, `:142-155`; `Routes__Transfers.py:153-217`).
- CORS: `allow_origins=["*"]`, methods GET/POST/PUT/DELETE/HEAD/OPTIONS, the custom headers are allowed (`U/fast_api/Fast_API__SGraph__App__Send__User.py:131-138`). Irrelevant to a native client.
- The S3 bucket's own CORS (which must expose `ETag` for a browser to read it) is not configured anywhere in this repo; it is only discussed in docs (e.g. `library/sgraph-send/file-transfer-engine/research/01-s3-multipart-and-presigned-urls.md:261-271`). Irrelevant to URLSession, which always sees `ETag`.

---

## 2. Encryption versus parts

**The whole file is encrypted once, then the ciphertext is sliced. Parts are not separately encrypted.**

Byte layout (`upload-engine.js:42-57`, `upload-constants.js:35`, `:76-89`, `UI3/v0.3.0/_common/js/crypto.js:58-69`):

```
plaintext  = "SGMETA" (53 47 4D 45 54 41) | metaLen (u32 big-endian) | UTF-8 JSON {"filename": "<name>"} | file bytes
payload    = IV (12 random bytes) | AES-256-GCM(key, IV, plaintext)   // Web Crypto output = ciphertext | 16-byte tag
S3 object  = payload, split at 10 MiB boundaries into parts 1..N
```

- The JSON metadata only carries `filename` (`upload-engine.js:44`). The content type goes to the server in clear as `content_type_hint` (`upload-engine.js:43`, `api-client.js:94`).
- No associated data is used (`crypto.js:60-64`).
- For iOS: CryptoKit `AES.GCM.seal(plaintext, using: key, nonce: 12 random bytes).combined` is exactly `nonce | ciphertext | tag`, the same layout. Decryption is one `AES.GCM.open` over the whole payload.
- Keys: random mode generates a 256-bit AES-GCM key and exports it raw as base64url without padding (`crypto.js:35-46`, `:82-92`). Friendly-key ("token") mode: PBKDF2-SHA-256, 600,000 iterations, salt UTF-8 `"sgraph-send-v1"`, over the token string `word-word-NNNN` (`upload-crypto.js:88-94`, `:107-119`); transfer id = first 6 bytes of SHA-256(token) as 12 lowercase hex (`:121-130`).
- Share URL: `{origin}/{locale}/{download|delivery}/#{transferId}/{keyString}` (`upload-engine.js:166-175`); secret mode instead `/{locale}/s/{transferId}#{keyString}` (`UI3/v0.3.2/.../upload-engine-secret.js:35-43`).
- Folders, and single files with gallery delivery, are first zipped with JSZip, then go through the same path (`send-upload.js:489-518`, `upload-folder.js:106-136`).

Memory: the browser holds everything. `FileReader.readAsArrayBuffer` loads the whole file (`upload-engine.js:16-23`), `packageWithMetadata` copies it (`upload-constants.js:80-88`), `encrypt` produces another full buffer and `encryptFile` copies that into a new buffer with the IV (`crypto.js:60-68`), and each part is an `ArrayBuffer.slice` copy (`upload-engine.js:138`). Peak is roughly three to four times the file size; the 10 GB ceiling is a constant, not something the pipeline can stream. The download side is the same (section 3).

---

## 3. Download of a large transfer

- `_downloadPayload` always tries presigned first: `GET /api/presigned/download-url/{id}` (sends the access token header, though the server does not check it), then `fetch(download_url)` and `arrayBuffer()`; on any failure or non-OK it falls back to `GET /api/transfers/download/{id}` (`UI3/v0.3.0/_common/js/components/send-download/send-download.js:352-361`; same in `OPEN/_common/js/components/send-download/send-download.js:352-360`).
- Response of download-url: `{transfer_id, download_url, expires_in: 3600}` (`Service__Presigned_Urls.py:220-222`). The URL is a plain `get_object` presign with no response-header overrides (`:213-218`).
- No Range requests anywhere in the clients (grep for `Range` / `bytes=` in `UI3/`, `SHARE/`, `OPEN/`, `VLT/` finds none relevant).
- Decryption: whole buffer, one `crypto.subtle.decrypt` (`send-download.js:286-288`, `crypto.js:71-80`), then the SGMETA envelope is parsed, accepting both the current length-prefixed form and an old v0.1 `SGMETA\0{json}` form discriminated by bytes 6 and 7 (`send-download.js:211-266`).
- Direct download refuses, on Lambda only, any transfer whose recorded `file_size_bytes > 5 MiB` with 413 pointing at the presigned route (`Routes__Transfers.py:161-179`); base64 download refuses above 3,750,000 bytes (`:193-204`).
- Server bookkeeping on presigned download: requires `status == "completed"` (else 409; so an `exhausted` transfer is 409, not 410), increments `download_count` and logs a `download_presigned` event (`Service__Presigned_Urls.py:194-209`). It does **not** check `expires_at`, does **not** enforce `max_downloads`, and does **not** apply `auto_delete`; the direct path does all three (`Transfer__Service.py:142-174`). If the S3 fetch fails after the URL was issued, the client falls back to direct download and the count goes up twice.

---

## 4. Vault large files

### 4.1 Format

- Threshold `SGVault.LARGE_BLOB_THRESHOLD = 4 * 1024 * 1024` encrypted bytes, said to mirror sgit-ai `Vault__Sub_Tree.LARGE_BLOB_THRESHOLD` (`VLT/sg-vault/sg-vault.js:24`).
- A file is one blob: the whole plaintext encrypted once with a random IV, `IV(12) | ciphertext+tag` (`VLT/sg-send/sg-send-crypto.js:96-108`; called from `VLT/sg-vault/sg-vault--file-ops.js:20`). No chunking of vault blobs in the browser.
- Object id: `"obj-cas-imm-" + hex(SHA-256(ciphertext))[:12]` on a format-1 vault, `[:32]` on format 2 (`VLT/sg-vault/sg-vault-object-store.js:4-7`, `:72-82`, `:232-239`). Server file id `bare/data/{objectId}` (`:186-191`).
- Tree entry: `{blob_id, tree_id:null, name_enc, size_enc, content_hash_enc, content_type_enc, large}`, the `*_enc` fields encrypted with a deterministic HMAC-derived IV, `large` a plain boolean (`VLT/sg-vault/sg-vault-commit.js:14-21`, `:163-189`). `large = encrypted.byteLength > LARGE_BLOB_THRESHOLD` (`sg-vault--file-ops.js:31`, `:69`, `:108`).

### 4.2 Browser write: no presigned path

- `store()` either stages the blob into a `POST /api/vault/batch/{vault_id}` (base64 inside JSON, chunked 50 ops per request) or does `PUT /api/vault/write/{vault_id}/{file_id}` (`sg-vault-object-store.js:104-125`, `:188-199`; `VLT/sg-send/sg-send.js:146-156`, `:220-252`). Nothing in `VLT/` calls `/api/vault/presigned/initiate|complete|cancel` (grep finds only `read-url`).
- The vault app shell refuses `sg.vfs.write` above 3 MiB with `EFBIG` because the batch carries everything base64 in JSON under Lambda's 6 MB request cap (`sgraph_ai_app_send__ui__vault/v0/v0.2/v0.2.3/_common/js/components/app-shell/app-shell.js:3742-3762`). A presigned write path is recorded as PROPOSED, `P-269` (`team/roles/librarian/reality/ui/index.md:245`, `:924`).
- So in the browser, large vault blobs are flagged `large: true` but still uploaded through Lambda; above about 3 to 4.4 MB on Lambda this fails. Only the sgit CLI (not in this repo) uses the presigned multipart routes, per its spec (`team/humans/dinis_cruz/briefs/03/28/from-team__cli/spec--large-blob-support.md:320-360`, a design document, not code).

### 4.3 Browser read

- `getFile` uses `loadLarge` when `entry.large` or `entry.size > threshold` (`sg-vault--file-ops.js:124-134`). `vaultReadLarge` calls `GET /api/vault/presigned/read-url/{vaultId}/{filePath}` without auth, fetches `url` from the JSON, and falls back to `GET /api/vault/read/...` on any failure (`sg-send.js:180-203`).

### 4.4 Server vault presigned routes (`U/fast_api/routes/Routes__Vault__Presigned.py`)

| Route | Auth | Body | Response |
|---|---|---|---|
| `POST /api/vault/presigned/initiate/{vault_id}` | `x-sgraph-access-token` + `x-sgraph-vault-write-key` | `{file_id, num_parts, file_size_bytes}` | `{upload_id, part_urls:[{part_number, upload_url}], part_size}` |
| `POST /api/vault/presigned/complete/{vault_id}` | same | `{file_id, upload_id, parts:[{part_number, etag}]}` | `{status:"ok", etag}` |
| `POST /api/vault/presigned/cancel/{vault_id}` | same | `{upload_id, file_id}` | `{status:"cancelled"}` |
| `GET /api/vault/presigned/read-url/{vault_id}/{file_id:path}` | none | none | `{url, expires_in: 3600}` |

References: routes and errors `Routes__Vault__Presigned.py:16-21`, `:71-163` (missing write key 400, mismatch 403, memory mode 400); schemas `U/schemas/Schema__Vault__Presigned.py` (initiate, complete, cancel classes); service `U/service/Service__Vault__Presigned.py:24-27` (10 MiB, 3600 s, 3600 s, 10,000), `:56-99`, `:105-130`, `:136-150`, `:156-170`. `vault_id` must match `^[a-z0-9]{8,24}$` (`U/service/Service__Vault__Pointer.py:22`). Part arithmetic is identical to transfers (`Service__Vault__Presigned.py:65-72`). The S3 key is `path__vault_payload(vault_id, file_id)` (`:39-40`), the same key `/api/vault/read` serves, so a completed object is readable through either path.

---

## 5. Server side: S3 calls, keys, limits, state

### 5.1 S3 calls per route

| Route | S3 call(s) | Ref |
|---|---|---|
| presigned/initiate (transfer and vault) | `create_multipart_upload(Bucket, Key, ContentType='application/octet-stream')`, then `generate_presigned_url('upload_part', {Bucket, Key, UploadId, PartNumber}, ExpiresIn=3600)` per part | `Service__Presigned_Urls.py:72-90`; `Service__Vault__Presigned.py:77-95` |
| presigned/complete | `complete_multipart_upload(Bucket, Key, UploadId, MultipartUpload={Parts:[{ETag, PartNumber}]})` | `Service__Presigned_Urls.py:132-137`; `Service__Vault__Presigned.py:122-127` |
| presigned/cancel | `abort_multipart_upload(Bucket, Key, UploadId)` | `Service__Presigned_Urls.py:168-172`; `Service__Vault__Presigned.py:144-148` |
| presigned/download-url, vault read-url | osbot `S3.create_pre_signed_url(..., operation='get_object', expiration=3600)` | `Service__Presigned_Urls.py:213-218`; `Service__Vault__Presigned.py:162-167` |
| presigned/upload-url | `create_pre_signed_url(..., 'put_object', 3600)` | `Service__Presigned_Urls.py:237-242` |

The S3 client comes from `osbot_aws` and is constructed fresh per service (`Fast_API__SGraph__App__Send__User.py:69-77`, `:118-126`). Signature version, addressing style and the host in the presigned URLs are decided by `osbot_aws`, which is not in this repo. The CLI debrief shows example URLs of the form `https://s3.amazonaws.com/...?partNumber=1&...` (`team/humans/dinis_cruz/debriefs/03/28/v0.19.5__debrief__vault-presigned-endpoints-for-cli-team.md:47-56`), but that is a document, not output.

S3 errors (`ClientError`) in these services are not caught, so they surface as HTTP 500.

### 5.2 Bucket and keys

- Bucket: env `SEND__S3_BUCKET`, else `{account_id}--sgraph-send-transfers--{region}` (`U/storage/Send__Config.py:16-18`, `:60-66`).
- Storage mode: env `SEND__STORAGE_MODE`, else S3 if AWS credentials are present, else DISK if `SEND__DISK_PATH`, else MEMORY (`Send__Config.py:37-47`).
- Root `{SEND__STORAGE_BASE|sg-send__data}/{SEND__STORAGE_VERSION|sg-send-api__v1.0}/{SEND__DEPLOYMENT_ID|shared}` (`U/storage/Storage__Paths.py:11-15`).
- Transfer: `{root}/transfers/{id[:2]}/{id}/meta.json` and `.../payload` (`Storage__Paths.py:18-22`). Vault blob: `{root}/vault/{vault_id[:2]}/{vault_id}/{file_id}/payload` (`:33-34`), so a vault object lives at `.../bare/data/obj-cas-imm-.../payload`.
- `Storage_FS__S3` supports an `s3_prefix` (`U/storage/Storage_FS__S3.py:41`, `:60-65`) that the presigned services do not apply (they use `Storage__Paths` directly). Nothing sets `s3_prefix` today (grep), so it is latent only.

### 5.3 Size limits

- Client: 10 GB constant (`upload-constants.js:30`). Server: no maximum on `file_size_bytes` beyond the type (`Safe_UInt__FileSize` max `2**63-1` in the locally installed osbot-utils 3.75.0; the repo pins `osbot-utils = "*"`, `pyproject.toml:20`); only `num_parts <= 10000`. The server does not compare the assembled object size with the declared size.
- Direct transfer upload has no server-side size check (`Routes__Transfers.py:109-127`); the practical cap is the Lambda request limit. The code elsewhere states that 4,400,000 raw bytes is what fits Lambda's 6 MB request once base64-encoded (`U/service/Service__Vault__Append.py:37`). The transfer client sends up to 5 MiB of ciphertext directly, so transfers whose ciphertext lands between about 4.4 and 5 MiB may hit a Lambda 413. This is an inference; no test covers it.

### 5.4 Transfer record state

- Status values written by code: `pending` (create), `completed` (complete), `exhausted` (auto-delete after last download), `deleted` (tombstone) (`Transfer__Service.py:75`, `:112`, `:171`, `:193`). The enum only lists `pending`, `completed`, `expired` (`U/schemas/Enum__Transfer__Status.py:10-12`); `expired` is never written, it is computed as `is_expired`.
- initiate requires `pending` and writes `upload_id`, `num_parts`, `part_size`, `upload_mode:"presigned_multipart"` and a `multipart_initiated` event (`Service__Presigned_Urls.py:54-57`, `:93-104`).
- complete appends `multipart_completed` and a synthetic `upload` event; status stays `pending` (`:140-153`). It does not check the status, the `upload_id` against meta, or the part count.
- cancel appends `multipart_cancelled`; status stays `pending` (`:174-181`). It does not check the transfer exists before calling S3.
- `/api/transfers/complete/{id}` flips to `completed` (`Transfer__Service.py:106-115`).

### 5.5 Memory / disk versus S3

- Presigned services only work in S3 mode; in MEMORY and DISK every presigned call returns `presigned_not_available` (400) and capabilities report false (`Service__Presigned_Urls.py:37-49`; `Service__Vault__Presigned.py:36-37`, `:58-59`). Clients fall back to direct upload (transfers) and direct read (vault). The tests only exercise these memory-mode paths: `tests/unit/lambda__user/service/test_Service__Presigned_Urls.py:23-107`, `tests/unit/lambda__user/fast_api/routes/test_Routes__Presigned.py`, `tests/unit/lambda__user/service/test_Service__Vault__Presigned.py:23-83`, `tests/unit/lambda__user/fast_api/routes/test_Routes__Vault__Presigned.py:34-105`. **There is no test of a real multipart upload, complete or presigned download for transfers or vault blobs**, on LocalStack or otherwise (`tests/unit/lambda__user/storage/test_Storage_FS__S3__LocalStack.py` covers listing, copy, conditional writes and append blobs only).
- The Lambda size guards on direct download apply only when `AWS_LAMBDA_FUNCTION_NAME` or `LAMBDA_TASK_ROOT` is set (`Routes__Transfers.py:163-179`).

---

## 6. A third, newer presigned path: append-lane blobs (relevant to an append-token client)

Not the transfer flow, but it is the newest and most carefully specified presigned upload in the codebase, and it is what an append-token holder can use.

- `POST /api/vault/append/blob-upload/{vault_id}` with JSON `{append_token, size, sha256}` (no headers) (`U/fast_api/routes/Routes__Vault__Append.py:14`, `:23`, `:275-283`). `sha256` must be 64 lowercase hex = SHA-256 of the ciphertext, which becomes the blob id (`U/schemas/Safe_Str__Vault__Append__Blob_Id.py:12`; `VLT/sg-append/sg-append.js:143-145`).
- Response `{status:"ok", blob_id, method:"PUT", upload_url, headers, expires_in:300}` (`U/service/Service__Vault__Append.py:675-716`). One single PUT, not multipart. The signed headers are `Content-Length`, `Content-Type: application/octet-stream`, `If-None-Match: *`, `x-amz-checksum-sha256` (base64 of the raw hash), plus `x-amz-tagging` when the lane has retention (`U/storage/Storage_FS__S3.py:322-339`). The client must send them exactly; S3 answers 412 if the blob already exists (treated as success) and 400 on size or hash mismatch (`VLT/sg-append/sg-append.js:114-128`).
- Limits: lane must have `blobs` enabled; per-blob ceiling defaults to 25 MiB (`U/service/Vault__Append__Config.py:26`, `:59-60`); 5,000 blobs and 100 outstanding reservations per lane; PUT and GET URLs live 300 s (`Service__Vault__Append.py:47-53`). Errors: 400 `invalid_input`/`blobs_disabled`, 401, 413 `blob_too_large` with `limit` and `received`, 501 `presigned_not_available`, 507 `at_capacity` (`Routes__Vault__Append.py:257-273`). `GET /api/vault/append/limits` reports `presigned_blobs`, `token_lane_blob_ceiling`, `blob_put_expiry` and more (`Service__Vault__Append.py:294-312`).
- Tested on LocalStack, including a wrong hash refused by S3 (`test_Storage_FS__S3__LocalStack.py:197-224`).

---

## 7. Inconsistencies, skew and probable bugs

1. Concurrency pool closure bug in both live sender copies (section 1.4): the cap of 5 stops holding after the first part, and a dropped promise can lead to `complete` with a missing part.
2. No per-part retry, no URL refresh, all part URLs minted up front with a 1-hour life (sections 1.4, 5.1).
3. Token-mode retry after a failed upload gets 409 because the derived id is already taken (section 1.4).
4. Presigned download bypasses expiry, `max_downloads` and `auto_delete`, and returns 409 for `exhausted` where the direct path returns 410 (section 3).
5. Recorded `file_size_bytes` is the plaintext-envelope size, the S3 object is 28 bytes larger; `part_size` in meta can disagree with what the client actually sent (sections 1.2, 1.3).
6. Server `complete` does not validate status, `upload_id` or completeness; a malformed part list is a 500 (sections 1.2, 5.4).
7. Direct-upload threshold (5 MiB ciphertext) sits above the Lambda base64 ceiling the code itself states (4.4 MB) (section 5.3).
8. `/api/presigned/upload-url` exists but is unused and does not check `pending` or log an upload event (`Service__Presigned_Urls.py:228-246`).
9. Vault: the browser flags `large` but never uses the presigned write routes; writes over about 3 MiB are refused or fail; the presigned write fix is proposed only (section 4.2).
10. Vault presigned `initiate` does not create the vault manifest (`Service__Vault__Presigned.py:56-99` versus `Service__Vault__Pointer.py:75-96`), so a vault whose first write is a presigned upload has no write-key record yet; any write key passes `_check_vault_write_key` until a normal write creates one (`Service__Vault__Pointer.py:67-73`).
11. Vault presigned routes always sign against the private bucket; the pointer routes switch to a public-vault bucket on `x-vault-public: true` (`Routes__Vault__Pointer.py:68-71`), the presigned routes do not.
12. `file_id` in vault presigned bodies is a free string with no pattern check (`Schema__Vault__Presigned.py`, `Service__Vault__Presigned.py:39-40`).
13. Transfer status enum and written statuses disagree (section 5.4). `Schema__Transfer.py` has several `todo` notes about raw dict returns (`Routes__Transfers.py:85-90`, `:106`, `:125-126`).
14. `api-client-v032.js:13-17` says the backend declares `expires_at` as an ISO string; the current schema declares `int` ms (`Schema__Transfer.py:22`). The comment is stale.
15. UI version constants on the server (`user__config.py:16-17`) say v0.2.0 while v0.3.x and v0.4.0 are what deploy.

## 8. Notes for a URLSession / CryptoKit client (derived from the above, not from code)

- Build the SGMETA plaintext, seal once, upload `combined`. Use 10 MiB parts; send `num_parts` (or 0 and use the server's `part_size`); keep the two consistent yourself.
- PUT each part with no extra headers; record the `ETag` header exactly as returned (with quotes); send `parts` sorted, with every part present.
- Add what the browser lacks: per-part retry with backoff, a real concurrency limit, abort on give-up, and a time budget under 3600 s from `initiate` (or restart with a fresh transfer, remembering the token-mode 409).
- Call `/api/transfers/complete/{id}` after `/api/presigned/complete`, or the transfer stays `pending` and downloads get 409.
- For download, `GET /api/presigned/download-url/{id}` then `URLSession.download` of the S3 URL to a file; decryption still needs the whole payload in one `AES.GCM.open` because the format has a single tag.
