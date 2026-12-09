# What changed in v0.1.165

Released 9 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

Agent working rules enforced by the tools, not just by prose: a Stop hook runs the repository gate before an agent says it is done, `version` and force-push or rebase are denied, an opt-in guard blocks a push to `dev` without `[internal]`, and the reviewer is defined as a read-only agent. No change to the app.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
