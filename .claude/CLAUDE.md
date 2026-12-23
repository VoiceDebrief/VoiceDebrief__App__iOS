# VoiceDebrief iOS

iPhone and iPad app: voice note in, transcript and short debrief out, results in an sgit vault the user
owns. Read `website/built/index.md` (what exists) and `issues/open/` (what is next) at session start.
New to this repository, or working from another account? Read `docs/start-here.md` first.
Longer notes: `docs/agent-notes.md`. Read `website/articles/` before proposing anything large; also `website/design/`, `website/plan/`.

## Commands

- Validate (secrets scan, site checks): `node website/admin/validate.mjs`. A Stop hook runs it.
- Build the site: `node website/admin/build.mjs`, then commit the generated `index.html`.
- Swift cannot be built here. CI is the compiler: push, then read the `ios` workflow job summary.
  Swift work is not done until that run is green.

## Decisions not visible in the code

1. Apple's models only: `SpeechAnalyzer` for the transcript, Foundation Models for the debrief. No
   third-party inference, no API key in the app.
2. No backend of ours. The only server is the sgit vault server, which stores ciphertext.
3. The passkey is a lock, not an identity. It opens a door vault; the identity is a random key bundle
   in the master vault (same design as pki.sgit.ai).
4. Apple SDK only. No third-party Swift package without a written reason.
5. The app is a laboratory for now. The code owns the states and a model is asked one question at a
   time through function calls; what a model may touch goes through separate doors and is shown; a
   vault is local first and a server is a remote; never lose a recording.

## Rules

- Reality: if `website/built/index.md` does not list it as built, it does not exist. Update that file in
  the same commit as the code. Label anything unbuilt as proposed. No screen may claim what the app does not do.
- Secrets: never commit a vault key, access key, API key or private key, or anything that decrypts what
  is committed. Nothing in an app may be secret. The developer lane link in `DeveloperLane.swift` is
  public on purpose (see `docs/agent-notes.md`).
- `version` is owned by CI. Do not edit it (denied in `.claude/settings.json`). Describe a change in a
  `next` row at the top of `website/versions/index.md`.
- Merges to `dev` carry `[internal]` in the commit message. Without it, `testflight-external.yml` sends
  the green build to external testers. Pull before pushing: CI adds a commit to `dev` after every push.
- Work on `work/<topic>` branches. When green, merge `origin/dev` into the branch, push, wait for
  green, then push the same commit to `dev`. Never rebase or force-push.
- Keep to the files your brief names. Shared files (versions page, reality file, `issues/README.md`) are reconciled at merge time. One
  session at a time edits the Xcode project file.
- No third-party packages. Changes to `Packages/SGitVault` are recorded in its `SOURCE.md`.
- Tests: Swift Testing in the app, XCTest in `SGitVault`. Replay recorded real model and server
  responses; do not invent them.
- Style: British English, no em-dashes, plain statements. Code Apache 2.0, content CC BY 4.0.
