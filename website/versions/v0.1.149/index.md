# What changed in v0.1.149

Released 7 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

SGit Vaults: a Sign-ins screen beside Gallery and Settings, for what the app will hold for GitHub and AWS. In this version both say "Not set up yet": signing in is being built and nothing is held or sent. Underneath, the groundwork: the GitHub device-flow sign-in with no secret of its own, AWS requests signed on the device and checked against AWS's own test suite, and short role sessions that refuse the admin roles and keep no change credentials. Also a test fix: the People tests no longer expire with the real clock.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
