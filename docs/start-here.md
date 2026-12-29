# Start here: a brief for any agent joining this repository

Written 22 December 2026. If you are an agent that has just been pointed at this repository, possibly
from a different Claude account than the one that has been working here, read this page first, then
`.claude/CLAUDE.md` (the standing rules), then `website/built/index.md` (what exists). Everything is
in the repository; nothing important lives only in someone's chat. The repository is public, so
nothing here or in a PR may contain a key, token, or private detail.

## The goal

VoiceDebrief is an iPhone and iPad app. A voice note goes in; a transcript and a short debrief come
out, written by Apple's on-device models, and the result is kept in an encrypted sgit vault the user
owns. The app is a public beta on TestFlight. The five decisions in `.claude/CLAUDE.md` (Apple's
models only, no backend of ours, the passkey is a lock, Apple SDK only, the app is a laboratory) are
settled. Do not reopen them.

One decision has since moved: devices without Apple Intelligence get an opt-in, transcript-only
online debrief (`services/online-debrief`, issue 060, built in v0.1.195, off until the user switches
it on). Audio never leaves the device. The earlier idea of a 1 GB local model for older devices is
not the path; its code stays behind a flag.

## Current state (check it, this page can be a few days old)

- `dev` is the release branch. Every push to `dev` is a release and gets a version from CI. The latest
  at the time of writing is v0.1.195. Read `version` and `git log origin/dev -10`.
- Open pull request: 32, "Spoken help, picture sheet chips, one Home button on a note page", from
  `work/big-app-update-1`. Run `gh api repos/voicedebrief/voicedebrief__app__ios/pulls` for the live list.
- Mac runner shortage: the `ios` and `screens` jobs need an Apple-chip Mac (`macos-26`), and GitHub
  often cancels them after 15 minutes with none free. That is capacity, not a code failure.
  `retry-cancelled-mac.yml` re-runs a cancelled run once an hour. Do not poll or loop: push, end your
  session or move on, read the result later. The `macos-26-intel` option (hand-started run) checks that
  the code compiles, but it never uploads to TestFlight.
- Planned next, in this order. None of it is built until `website/built/index.md` says so.
  1. Done: PR 32 (batch 1 of the app update).
  2. Built, not yet tried on a device: the simpler app, an "Advanced" switch that hides the
     developer-facing parts (`issues/done/061-the-simpler-app-an-advanced-switch.md`).
  3. Portuguese (Portugal) and Spanish wording. Portuguese is done for the first screens, not checked by a
     native speaker (`Apps/VoiceDebrief/Resources/Localizable.xcstrings`). A new line on those screens needs
     its Portuguese in that table; without one it shows in English.
  4. Before any external TestFlight release of the online debrief: App Attest on the service, a tighter
     prompt check, and a low spend limit on the service's key. These are owner decisions to schedule.
- Other lists: `issues/README.md` and `issues/open/` (numbered, one file each), and `docs/hand-over.md`
  (an older list of cleanups: the vault commit race, one set of core objects, the Keychain write
  pattern for the SGit and CRM apps; its "Where things are" section is out of date).
- Not yet tried on a device: most recent versions say "Not yet tried on a device" in
  `website/versions/index.md`. Only the owner can try them. Do not write that something works on a
  device.

## Working rules (the short form)

Full text is in `.claude/CLAUDE.md`. The ones that cause trouble when missed:

1. Swift cannot be built here. CI is the compiler. Swift work is not done until the `ios` run on your
   branch is green. Read the job summary; artifacts cannot be downloaded from a cloud session.
2. Work on `work/<topic>` branches. One issue or one themed batch per PR. Batch small related code
   changes into one PR, because each app-code PR costs a Mac build. Docs, markdown and JSON-only
   changes need no Mac build.
3. When green: merge `origin/dev` into your branch (never rebase, never force-push), push, wait for
   green, then push the same commit to `dev`. Pull first: CI adds a commit to `dev` after every push.
4. Every merge to `dev` carries `[internal]` in the commit message. Without it
   `testflight-external.yml` sends the build to external testers. External TestFlight and App Store
   releases happen only when the repository owner says so, in words, in that session.
5. TestFlight builds come from Apple-chip (`macos-26`) runs only. If none is free, wait.
6. Do not edit `version`. Describe a change in a `next` row at the top of `website/versions/index.md`.
   Update `website/built/index.md` in the same commit as the code. Label anything unbuilt as proposed.
7. Run `node website/admin/validate.mjs` before you push, and `node website/admin/build.mjs` then
   commit the generated `index.html` if you changed site pages.
8. No third-party package, no new dependency, no backend. Never commit a key or token.
9. PR and commit text describes the change only: no names, no who-approved-what, no cost or
   usage talk, no mention of anyone's devices or photos.
10. Style: British English, no em-dashes, plain statements.
11. Keep your own session short and cheap: read the files a task names, not the repository. Reviews go to
    the `vd-reviewer` agent (`.claude/agents/vd-reviewer.md`). Use the smallest model that does the role.
12. At most two agents write code at the same time, across all accounts. One session at a time edits
    the Xcode project file.

## Roles

The role briefs already exist; reuse them, do not write new ones. Shared policy is in
`cells/vd-team/README.md`. Briefs: `cells/vd-coordinator`, `cells/vd-architect`, `cells/vd-developer`,
`cells/vd-reviewer`, `cells/vd-designer`, `cells/vd-qa-release` (each has a `brief.md`). A session
takes one role, says which in its first message, and stays in it. `cells/crm-ios` belongs to a
different team: leave it alone.

## Claiming a task, so two accounts never collide

Git is the lock. A new branch name can be pushed once; the second push is refused.

1. Fetch and look: `git fetch origin`, `git ls-remote --heads origin 'work/*'`, and the open PR list.
   If the topic, or a branch touching the same files, already exists, pick something else or read
   the owner's decision on which one continues.
2. Claim: create `work/<topic>` from the latest `origin/dev` and push it straight away, with one
   commit that adds `issues/claims/<topic>.md` (a few lines: the role, the task, the issue number if
   any, the files you expect to touch, today's date). A refused push means someone claimed it first.
3. Open a draft PR titled with the task as soon as you have a first commit, so the claim shows in the
   PR list as well as in branches.
4. A claim with no commit for three days is stale. Say so on the PR and ask the owner before taking it
   over. Never push to someone else's branch except a merge of `origin/dev` that they ask for.
5. When the PR merges, delete the claim file in the same PR (it is just a note) and move the issue to
   `issues/done/` if the task finished it.
6. Shared files are reconciled at merge time: the versions page, `website/built/index.md` and
   `issues/README.md`. Add your row and expect to resolve a small conflict there. If your task needs
   the Xcode project file, say so in the claim file so nobody else edits it meanwhile.

## What to do first, in order

1. Read this page, `.claude/CLAUDE.md`, `website/built/index.md`, then the one issue or section for your task.
2. Run `node website/admin/validate.mjs` to confirm your checkout is sound.
3. Claim a task as above. If the owner told you a task, claim that one.
4. Do the smallest change that reaches the goal. Test it. Push once per round of fixes.
5. Report in your session what merged, what waits (and for what), and what needs the owner.
