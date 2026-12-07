# Spec: send and receive files from SGit Vaults (proposed)

Status: proposed, 7 December 2026, cl-1.ios.sgit gen 2. Backlog F1. Nothing here is built.

Asked by Dinis on 7 December 2026 (as recorded in cell/restart.md by gen 1): send and receive files using the revised
send.sgit.ai infrastructure, still leveraging dev.vault.sgraph.ai.

## What send.sgit.ai is today (read 7 December 2026)

- **send.sgit.ai** v0.1.4 (20 October 2026) is the product site: send, open, vaults, keys, settings. It runs the
  client code **api.send.sgit.ai v0.1.1**, a pinned JavaScript release. Its server is unchanged: the SG/Send API at
  `send.sgraph.ai` and `dev.send.sgraph.ai`. A split into `send.api.sgit.ai` and `vault.api.sgit.ai` is decided, not
  deployed: "new hosts, old paths", so a client only changes an endpoint string.
- **Open question:** "revised" may mean a version newer than v0.1.4 that is not live yet. Confirm with Dinis
  before building against v0.1.4's contracts.

### The contracts (api.send.sgit.ai/docs/contracts, /docs/server)

- Ciphertext: `IV (12) || AES-256-GCM ciphertext || tag (16)`. Key: 32 random bytes, shared as 43-character
  unpadded base64url. CryptoKit's `AES.GCM.SealedBox.combined` is this exact layout.
- Envelope, inside the plaintext: `"SGMETA\0"`, `uint32 big-endian meta_len`, `{"filename": "..."}`, file bytes. The
  file name never reaches the server.
- Transfers: `POST /api/transfers/create` (token) with `{file_size_bytes, content_type_hint, max_downloads,
  auto_delete, expires_at, transfer_id?, delete_auth_hash?}` returns `{transfer_id}`; `POST /api/transfers/upload/{id}`
  (token, raw bytes); `POST /api/transfers/complete/{id}` (token); `GET /api/transfers/info/{id}` and
  `GET /api/transfers/download/{id}` (no token; 410 expired or exhausted, 404 unknown or deleted);
  `DELETE /api/transfers/delete/{id}` (token and `x-sgraph-transfer-delete-auth`).
- Access token: header `x-sgraph-access-token`, never the `?access_token=` query form.
- Links: `https://send.sgit.ai/open/#<transfer_id>/<key>`; link only (`#<transfer_id>`, key by another channel);
  friendly token `word-word-DDDD` (id = first 12 hex of SHA-256(token), key = PBKDF2-HMAC-SHA256(token, salt
  "sgraph-send-v1", 600000), 256 bits); vault credentials by prefix (`sgit_private_vault_`, `sgit_private_read_`,
  `sgit_public_read_`). The app already parses vault links (`VaultNaming`, `Gallery`).

### Measured from this cell, 7 December 2026 (read-only GETs, no token)

- `GET https://dev.send.sgraph.ai/api/info/health` 200 `{"status":"ok"}`; `/api/info/version` 200 `{"version":"v1.35.0"}`.
- `GET /api/transfers/info/<unknown>` 404 `{"detail":"Transfer not found"}`.
- `GET /api/presigned/capabilities` 200: presigned upload, multipart upload and presigned download all true, parts
  5 MiB to 10 MiB, up to 10000 parts. api.send.sgit.ai v0.1.1 does not use multipart for transfers.

## What the app already has

- Vaults on `dev.send.sgraph.ai` through `Packages/SGitVault` (push, pull, large files in parts:
  `VaultSync.transferWithLargeFiles`), with the access token kept as a shared secret ("Vault server").
- The web Vault UI from `dev.vault.sgraph.ai` embedded (`WebVaultView`).
- File intake: photo, video and Files pickers, copied file to file (`PickedFile`), never loaded whole into memory.
- People lanes on `dev.send.sgraph.ai` (`SGitPeople/LaneClient`), with responses recorded on 14 November 2026.
- Not there: any `/api/transfers/` call, the SGMETA envelope, friendly tokens, a QR code for a transfer.

## Proposal

Two things the person does, in this order:

1. **Receive** (no token needed, smallest step): open a send.sgit.ai or send.sgraph.ai transfer link, a link plus a
   key, or a friendly token, from a paste, a QR scan (the People screen already scans) or a universal link later.
   Download, decrypt with CryptoKit, unwrap the envelope, then save to Files or **keep it in a vault** (the vault is
   the point: a file received is never lost).
2. **Send**: pick a file or a file already in a vault, choose an expiry (default seven days, `max_downloads` 0),
   encrypt with the envelope, create, upload, complete, show the link and its QR code with the share sheet. The
   transfer's id and delete secret go into the device's keyring (Keychain, ThisDeviceOnly) so it can be deleted
   later. The key is shown once and never logged (decision 005).
3. Later, not in F1: friendly tokens (PBKDF2 at 600000 rounds is about a second on a phone), presigned multipart for
   files over the single-upload limit, `send.api.sgit.ai` once it exists.

The vault side stays as it is on dev.vault.sgraph.ai and dev.send.sgraph.ai; "send to a vault" is the existing push.

## Code shape

- `Packages/SGitSend` (new local package, Apple SDK only): `Envelope`, `TransferCrypto`, `SendLink` (parse and build,
  the contract's table as tests), `TransferClient` (URLSession; token in the header; bodies never logged).
  Adding a package is a project-file edit: one session at a time.
- App: a Send and Receive screen under the vault, the QR drawn with CoreImage (already used in `Intake.swift`).

## Tests (decision 004: no invented server responses)

- Crypto and envelope: round trip, and interop with bytes produced by api.send.sgit.ai's own tests
  (`node --test` in its release) checked in as fixtures with their source named.
- Link grammar: the contract's examples.
- Client: replay responses **recorded from dev.send.sgraph.ai**. Recording needs one real create, upload, complete,
  info, download, delete round trip with an access token. The proxy here holds a credential for dev.send.sgraph.ai;
  the round trip writes a small throwaway transfer and deletes it. Not done yet: it waits for a yes on this spec.

## Questions for Dinis (through cl-8.decisions)

1. "Revised send.sgit.ai": v0.1.4 as live today, or a newer revision? If newer, where is it?
2. Links the app makes: `https://send.sgit.ai/open/#...` (so a recipient without the app can open it) or a link the
   app owns? Recommendation: send.sgit.ai's open page, so the web and the app read the same links.
3. Receive first, then send (recommended), or both in one branch?

## Branch

`work/sgit-app-send` once the questions are answered; the recording first, then receive, then send.
