# Agent notes (moved out of CLAUDE.md)

Longer material that agents need only sometimes. `.claude/CLAUDE.md` links here.

## Secrets and the public builds

- `node website/admin/validate.mjs` scans the whole repository and CI runs it on every push. The fixture
  vaults under `Packages/SGitVault/Tests/` are throwaway.
- One thing that looks like a secret is committed on purpose: the developer lane link in
  `DeveloperLane.swift` (a vault id, an append token that can only write, a public key).
- Both apps are public (anyone with the TestFlight link can install them, from 14 November 2026), so
  nothing in an app may be a secret. The developer lane's append token can only write to that inbox;
  treat it as public and expect the owner's own inbox to replace it. Secrets reach a device only as
  sealed messages to its key, into its secrets store.

## Releases and TestFlight

- Every push to `dev` is a release. CI takes the latest tag, adds one, writes `version` and the README
  badge, tags, and stamps the site. The app's TestFlight version is that tag.
- Describe a change in a row headed `next` at the top of `website/versions/index.md`. CI
  (`website/admin/release.mjs`) turns the `next` rows into the new version's rows and writes
  `website/versions/<version>/`, which the app's version badge opens.
- `testflight-external.yml` sends every green dev build to each app's external group, unless the commit
  message contains `[internal]`, replacing one still waiting for review. It can also be run by hand.

## Repository layout traps

- `Packages/SGitVault` is a copy from `PrompTugal__App__iOS`. Record every change in
  `Packages/SGitVault/SOURCE.md`.
- The Xcode project is hand-written with folder-synchronised groups: a new Swift file needs no project
  edit; a new target or package does. Resource file names must be unique.
- Site pages are `website/<path>/index.md`. A page added, moved or removed updates `website/llms.txt`
  in the same commit.
- Work tracking is `issues/open/NNN-slug.md` and `issues/done/`, one file each.

## Cost

- `docs/hand-over.md` says where the work stands and what is next, so a batch can start in a fresh
  session. Update it when a batch ends.
- Reviews go to `vd-reviewer` (the smaller model). Fixed checks do not need the top model.
