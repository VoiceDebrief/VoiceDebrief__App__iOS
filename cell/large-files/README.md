# Large files: what exists, what we write next

Opened 8 December 2026 at Dinis's request (focus: uploading large files, first process to get right). Read in order:

1. `01-live-code-map.md`: how the live SG/Send code uploads and downloads large files (the-cyber-boardroom/SGraph-AI__App__Send, commit 522192c, server v0.34.6), with file:line references. Read from code, not run: the real S3 path has no test.
2. `02-docs-and-api.md`: what sgit.ai, sgraph.ai, api.send.sgit.ai and the live servers' own OpenAPI (`/api/openapi.json`) say. Read-only GETs, no token.
3. Dinis's earlier memos, in that repository: `team/humans/dinis_cruz/briefs/02/15/v0.3.12__briefs__file-transfer-engine-architecture-and-research.md` (principles, three levels of visibility from one event stream, transfer manifest, four phases) and `team/humans/dinis_cruz/briefs/06/07/v0.32.7__dev-brief__sg-send-large-file-sharing-chunked-upload-ui.md` (15 GB vault, experiments ladder: raw, split and hash, encrypt, video slices). Research: `library/sgraph-send/file-transfer-engine/`.
4. Our Swift today: `Packages/SGitVault/Sources/SGitVault/VaultLargeTransport.swift` (vault multipart as sgit does it: 10 MiB parts, 3 in flight, streamed from a file; read in 8 MiB ranges). Not yet run against the live server (issue 102).

Confirmed by reading (8 Dec): the live browser sender's pool (`upload-engine.js:146-151`, `var p` closure) does not hold its limit of 5 after the first five parts and can call complete before the last part ends.

Dinis's brief for this work: to come (`03-brief.md`).

## Live tests on dev.send.sgraph.ai (8 December 2026, with SG_SEND_ACCESS_TOKEN, given by Dinis for tests)

- **Transfer, 25 MiB, three parts**: create, presigned initiate, three bare S3 PUTs (1.5 to 2.8 s each from the container), complete ("assembled"), transfers/complete, download-url, a Range read (206), whole download, decrypt: identical. A part PUT twice returns the same ETag: a retry is safe. Recording: `recordings/2026-12-08__dev-transfer-multipart-25MiB.json`; tool: `tools/transfer_roundtrip.py`.
- **Vault, 25 MiB file, with sgit-ai 0.27.0**: init, commit, push (large blob in three parts, then the commit; 24.6 s), clone into a second folder (47.4 s), byte for byte identical. The throwaway vault was then deleted from the server. This is the same route our Swift `VaultLargeTransport` uses, so the server side is proven; the Swift side still is not (issue 102).

## Findings on the phone (Dinis, SGit Vaults 0.1.150 (184), 8 December 2026)

- **POC 1, Photos, a 20.3 MB .mov kept in iCloud**: Photos offered `com.apple.quicktime-movie` first (the original; also a mail export and two thumbnails). First copy 6.2 s (3 MiB/s): the original was downloaded from iCloud. Second and third copies of the same video 0.1 s (249 MiB/s): Photos then holds it on the phone. Same SHA-256 every time (429094de…f2ddeaf4d), so the original comes through unchanged. Hash speed 555 to 1003 MiB/s.
- So for a large video the cost is the iCloud download, not the copy or the hash. Next: show that download with progress (PHAssetResourceManager with network access), and spot a file already in the lab by its hash instead of keeping copies.
- **POC 2, first success (19:55 UTC)**: 20.3 MB .mov, 3 parts, 5 in flight, on a link Google's M-Lab test measured at 45.0 down / 38.2 up Mbit/s (latency 1 ms, London). Sent in 12.3 s from the press of the button, 13.8 Mbit/s average including opening the transfer (create took 8.2 s in the earlier slow-network run). Earlier on a slow link (about 1.1 Mbit/s measured on the small part) the two 10 MB parts showed no progress for minutes and switching away from the app looked like a hang: that build had no per-part progress and no lifecycle logging (fixed in the next build).
- **Phone to agent, end to end (19:57 UTC)**: Dinis's link for that transfer, opened here by `tools/receive.py` (download, AES-GCM, SGMETA): 21,317,565 bytes stored, file `IMG_1818 2.mov`, 21,317,497 bytes, SHA-256 `429094de…f2ddeaf4d`, the same hash POC 1 computed on the phone from the Photos original. Tag valid. 3.5 s from this container. The app's own verify: 20.3 MB back in 2.9 s, tag valid, plaintext SHA-256 matches.
- **POC 2, the 3.78 GB video (20:00 to 20:04 UTC, stopped by Dinis to save mobile data)**: POC 1 took it in 0.3 s (on the phone already; the copy looks like an APFS clone) and hashed 3.78 GB in 3.7 s (1057 MiB/s). Sending: 387 parts of 10 MiB; 67 sent in 4 min 23 s, 21.4 Mbit/s overall with 5 in flight (each part 13.8 to 21.5 s, about 5 to 6 Mbit/s per part), every ETag equal to the part's MD5, no retries; encryption ran a part or two ahead of the uploads (memory bounded). At that rate the whole file would take about 25 min, inside the 60 min part-URL limit. Stop sent the cancel: nothing of it can be opened. Seen: the keyboard came up over the screen (the Server field took focus).
