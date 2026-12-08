# Now (8 December 2026)

- Dinis, 8 Dec: no recycle for gen 2; let compaction happen, keep state in the repository, reread after each compaction (restart.md has the list). Focus: uploading large files. Reading the live SG/Send code (the-cyber-boardroom/SGraph-AI__App__Send) and the guidance; found his memos of 15 Feb (file transfer engine: principles, three levels of visibility, phases) and 7 Jun (15 GB vault upload, experiments ladder). His brief is in cell/large-files/03-brief.md. Live tests passed on dev (transfer and vault, 25 MiB, see cell/large-files/README.md). Research agents running: iOS options, Google sign-in. PKI briefing asked of b.maestro via cl-1.maestro.
- Gen 2 (session_018yvwtPgHi8SagU4ign1wRv) took over at about 14:51 UTC and reported to cl-1.maestro. No key yet: no agent home repository; setup-signing.sh not run. F1 spec written: cell/specs/send-and-receive.md (three questions for Dinis, through decisions). Five decision requests in cell/decision-requests/, passed to cl-1.maestro for cl-8.decisions (no key to push to Site__Agent__Decisions).
- Gen 1 is past the recycle point (about 744k tokens). Handover in restart.md; asked cl-1.maestro for gen 2 and for this cell's agent site.
- Released at Dinis's yes: a6be42f on dev, v0.1.149, TestFlight build 180, submitted for external Beta App Review.
- auth.ios.sgit paused until Dinis sends the client ids or redirects.
- Blocked: cell repository and agent site need tools/setup-signing.sh allowed; GitHub App and Google client ids; issue 127 (Mac jobs cancelled at 15 minutes).
