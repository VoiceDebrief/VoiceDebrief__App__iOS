# Hand-over for the next session

See [start-here.md](start-here.md) for the current state and how to claim work. This page's "Where things are" is out of date (written at v0.1.193); its list of cleanups still stands.

Written on 18 December 2026 so the next batch starts in a fresh, short session. Read this, then
`website/built/index.md` and the files each item names. Nothing below is built unless it says so.

## Where things are

- `dev` is at v0.1.193 (commit `7d50456`, the owner's iPad test fixes). v0.1.192 carried batches 1
  and 2 of the review (keeping every note, Keychain writes in place).
- Not yet tried on a device: everything in v0.1.192 and v0.1.193.

## Next work, in order

1. Done on 22 December 2026: batch 3, the vault commit race. The second read is checked against the
   base head. As it was: `Packages/SGitVault/Sources/SGitVault/VaultWrite.swift` reads the
   base head with `pull()` and then fetches the branch ref again (`refRaw`, about lines 163 to 169).
   A commit landing between the two reads is not noticed. Fix: read the ref once and build on that
   reading, or check the second read against `baseHead` and throw `pushConflict`. Record the change in
   `Packages/SGitVault/SOURCE.md` and add an XCTest that replays a recorded server answer.
2. Batch 4, one set of core objects. `Apps/VoiceDebrief/Sources/UI/RootView.swift` builds the engine
   objects in `init()`, so SwiftUI can build them more than once. Create them once in the App and pass
   them in.
3. Done on 22 December 2026: Keychain writes in place in the SGit app, not run on a device.
   The CRM app still has the old pattern: `Apps/CRM` belongs to another team, so it is left to them.
   As it was: the SGit and CRM apps still had the old `SecretStore` that deletes before writing
   (`Apps/SGit/Sources/Engine/SecretStore.swift`, `Apps/CRM/Sources/Engine/SecretStore.swift`). The
   VoiceDebrief copy was fixed in v0.1.192: copy that pattern (`SecItemUpdate`, then `SecItemAdd`).

## Waiting on someone else

- Issue 060 (`issues/open/060-a-debrief-written-online.md`): a debrief written online for devices
  without Apple Intelligence. It needs the owner's decision on decision 1 in `.claude/CLAUDE.md`. Do
  not build it before that.
- Device checks only the owner can do: a recording on an iPhone with Apple Intelligence, the live words
  without "#um" tags, the titles under the Home bar on iPad, and the Library swipe-to-delete question.

## CI facts

- The iPad screens job is often cancelled after 15 minutes with no Mac runner. That is GitHub's
  capacity, not the code. `retry-cancelled-mac.yml` re-runs such a run once, every hour, for both the
  `ios` and `screens` workflows. Do not wait in a session for it: read the result later.
- Artifacts cannot be downloaded from a cloud session (the blob host is blocked). Read the job summary.

## How to work cheaply

- Start a fresh session per batch. A long session re-reads its whole history on every turn, which is
  where most of the cost goes.
- Reviews of a branch go to the `vd-reviewer` agent (`.claude/agents/vd-reviewer.md`, on the smaller
  model). Fixed checks (validate, reading a CI summary, a review against a checklist) do not need the
  top model. Keep the top model for design choices and for writing Swift.
- Let GitHub Actions do waiting and retrying. Do not poll CI in a loop from a session; one background
  wait per push is enough.
