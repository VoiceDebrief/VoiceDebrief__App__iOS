# What changed in v0.1.200

Released 23 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

One set of engine objects (batch 4 of the review). The note store, the recording session and the vault book were built by the main view, so the system could build them again while the app was running; each new store re-read the library and repaired what looked cut off. They are now built once and shared by every window. Not yet tried on a device.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
