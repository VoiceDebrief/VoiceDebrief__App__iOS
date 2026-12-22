# What changed in v0.1.197

Released 22 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

Vault commit race (batch 3 of the review). When a commit landed on a vault's branch between the moment the app read the branch head and the moment it read the branch's ref to move it, the new commit could be built on the old head. The two readings are now compared, and a difference is a push conflict (pull and try again); nothing is written. Not yet tried against a real server.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
