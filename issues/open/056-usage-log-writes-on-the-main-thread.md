# 056: The usage log rewrites up to 0.5 MB on the main thread on every tap

**Status:** open. From the Reviewer's audit of 9 December 2026 (audit L6). **Owner:** the main session (`UsageLog`).

`UsageLog.swift:65-76` re-encodes all events (up to `limit = 5000`) and writes them atomically on the main actor on every
action, about 0.5 MB of JSON per tap. That causes small hitches, sometimes during a recording.

Proposed: keep appending in memory on the main actor, and write on a background queue after a short delay (for example
2 s) so several actions become one write; flush when the app goes to the background.

Done when: actions no longer write on the main thread, and a test shows events added in quick succession all reach the
file after the delay.
