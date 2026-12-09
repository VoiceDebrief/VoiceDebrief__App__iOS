# 055: The 1 GB local model download fails when the screen locks, and restarts from zero

**Status:** open. From the Reviewer's audit of 9 December 2026 (audit L5). **Owner:** the local model spike (issue 054).

The local model download (`Packages/LocalLLM/Sources/LocalLLM/ModelDownload.swift`, `fetchOne`) uses `URLSession.shared`
in the foreground. If the iPad locks or the app is left during the roughly 1 GB download, the transfer fails, and the
single weights file then starts again from the first byte. There is no check for free space before it starts, and
nothing says it may use cellular data.

Proposed: use a background `URLSessionConfiguration` (or resume data on failure), check free space for the file's size
plus a margin before starting, and say the size and the network before the download begins. Longer term, the plan's
Apple-hosted asset packs replace this.

Done when: a download survives a screen lock (or resumes where it stopped), and starting without enough space says so
instead of failing part way.
