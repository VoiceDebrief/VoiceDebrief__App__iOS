# 059: the clock runs while paused, and who a recording is for is unclear

From the owner, 9 December 2026 (screen recording, TestFlight build v0.1.165).

1. Pausing a recording left the big clock counting (0:30, 0:31, 0:32 while the counter said "Paused 15.1 s"),
   and on Carry on it jumped back to 0:15. Cause: the header used `Text(since, style: .timer)`, which counts
   from `since` whatever the pause state; `resumeRecording()` then moves `since` on by the pause.
2. "Saved to this device as you speak." and "For Claude (developer): sent when you finish" were shown
   together, so it was not clear whether the note was for the owner or for the developer.

Fix: while paused the header says "Paused" and shows the recorded time, frozen. Who the note is for is said
once, under the clock: "Just for you" (kept on this device only) or "For <name>" (sent when you finish, a copy
stays on this device). The live card says "Paused: not listening".

Status: pushed on `work/pause-clock`; waiting for a green CI run and a check on a device.
