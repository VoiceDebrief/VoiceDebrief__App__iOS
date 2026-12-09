# What changed in v0.1.159

Released 9 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

CI: a pull request or push that only changes the generated release-notes and idea JSON in `Apps/*/Resources/` no longer starts a Mac build. A newer push to a `work/` branch cancels the older run, and a `work/` branch is built once (by its push), not again for its pull request. On `dev` this means a push that changes only that generated JSON (for example a versions row on its own) no longer builds or uploads to TestFlight, so the app's What is new list updates with the next code push; otherwise `dev` still queues, builds and releases from `macos-26`.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
