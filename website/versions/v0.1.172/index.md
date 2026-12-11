# What changed in v0.1.172

Released 11 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

CI: a pull request from a `work/` branch that changes app code anywhere in it is now always built on the Mac, even when its newest commit changed only the site. A small ubuntu job skips the Mac build when a push run already builds that commit, so nothing builds twice. Pushes to `dev` (TestFlight, `[internal]`) and docs-only pull requests are unchanged. No change to the app.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
