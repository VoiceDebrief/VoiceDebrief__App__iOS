# Large files: what exists, what we write next

Opened 8 December 2026 at Dinis's request (focus: uploading large files, first process to get right). Read in order:

1. `01-live-code-map.md`: how the live SG/Send code uploads and downloads large files (the-cyber-boardroom/SGraph-AI__App__Send, commit 522192c, server v0.34.6), with file:line references. Read from code, not run: the real S3 path has no test.
2. `02-docs-and-api.md`: what sgit.ai, sgraph.ai, api.send.sgit.ai and the live servers' own OpenAPI (`/api/openapi.json`) say. Read-only GETs, no token.
3. Dinis's earlier memos, in that repository: `team/humans/dinis_cruz/briefs/02/15/v0.3.12__briefs__file-transfer-engine-architecture-and-research.md` (principles, three levels of visibility from one event stream, transfer manifest, four phases) and `team/humans/dinis_cruz/briefs/06/07/v0.32.7__dev-brief__sg-send-large-file-sharing-chunked-upload-ui.md` (15 GB vault, experiments ladder: raw, split and hash, encrypt, video slices). Research: `library/sgraph-send/file-transfer-engine/`.
4. Our Swift today: `Packages/SGitVault/Sources/SGitVault/VaultLargeTransport.swift` (vault multipart as sgit does it: 10 MiB parts, 3 in flight, streamed from a file; read in 8 MiB ranges). Not yet run against the live server (issue 102).

Confirmed by reading (8 Dec): the live browser sender's pool (`upload-engine.js:146-151`, `var p` closure) does not hold its limit of 5 after the first five parts and can call complete before the last part ends.

Dinis's brief for this work: to come (`03-brief.md`).
