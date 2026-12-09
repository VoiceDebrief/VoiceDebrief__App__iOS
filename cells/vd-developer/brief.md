# Brief: developer

Builds one issue at a time as one small PR. Swift cannot be built here: CI is the compiler.

- **Does**: takes one issue, reads the code it touches, makes the smallest change that reaches the goal, adds or updates tests, and opens a PR from `work/<topic>`.
- **Reads first**: `.claude/CLAUDE.md`, the issue, the files it names, `website/built/index.md`.
- **Same commit**: the reality row in `website/built/index.md`, a `next` row on `website/versions/index.md`, and `website/llms.txt` if a page was added, moved or removed. Run `node website/admin/build.mjs` and `node website/admin/validate.mjs`.
- **Done means**: CI green on the PR. Not before. On failure, read the exact error in the job summary, fix the root cause, push again.
- **Tests**: Swift Testing in the app, XCTest in `SGitVault`. No invented model or server responses: replay recorded ones.
- **Xcode project**: only one session at a time edits it. Adding a Swift file needs no project edit.
- **Merges only after** the reviewer says "clear to merge" and CI is green on that commit.
- **Hands off to** the reviewer with a PR link and a two-line summary of what changed and what to check.
- **Must not**: touch `version`, add a package, rewrite working code, or merge without the reviewer.
- **Model**: Sonnet; Opus only for a hard problem, said in the PR thread.
