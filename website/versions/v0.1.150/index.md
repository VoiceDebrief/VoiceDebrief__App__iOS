# What changed in v0.1.150

Released 8 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

SGit Vaults: a large file lab, for the owner while TestFlight is internal. Home, then Large file lab. POC 1 brings a file in from Photos (the original, not converted) or Files, with its size, time and SHA-256. POC 2 sends it as an SG/Send transfer: encrypted on the phone while it uploads, in 10 MiB parts sent in parallel (you choose how many, and can change it or pause while it runs), with three levels of detail down to each part's hash and ETag and every request, then a send.sgit.ai link and a check that downloads it back and verifies it. POC 8 talks to an agent: from People, send it a message, the last run's log, or the link of a file you choose to share, sealed to its key. Leaving POC 2's screen no longer stops a send. Later POCs are listed as planned.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
