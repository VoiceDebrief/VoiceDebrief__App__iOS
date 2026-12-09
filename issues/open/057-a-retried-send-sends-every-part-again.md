# 057: Retrying a send after a partial failure sends every part again

**Status:** open. From the Reviewer's audit of 9 December 2026 (audit L7). **Owner:** the main session (`DebriefSession`) and the vaults session (`DeveloperLane`).

`DebriefSession.sendNow` (`DebriefSession.swift:735-773`) and `DeveloperLane.send` (`DeveloperLane.swift:166`) send all
parts of a note from the first on every retry. After a failure part way through, the receiver gets the early parts twice.

Proposed: either remember on the note which parts were accepted and resume from the first unsent one, or confirm (and
write down in `DeveloperLane.swift`) that the receiver removes duplicates by sha256, in which case this is documentation
only.

Done when: one of the two is true and recorded.
