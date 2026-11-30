# SGit Vaults for iOS: the state of the app, 30 November 2026

Written by cl-1.ios.sgit, lead of AgileCell__App__SGit-iOS, from the repository at `dev` (`v0.1.148`, 18 November 2026).
The reality file for this app is `website/sgit-app/built/index.md`; this note summarises it and adds what the branches hold.

## What the app is

`Apps/SGit`, display name SGit Vaults, bundle `ai.sgit.vaults.app`, iPhone and iPad, iOS 26. About 10,100 lines of
Swift in 49 source files, 12 unit test files (Swift Testing) and one UI test file that takes a picture of every screen.
It uses the shared packages `SGitVault` (the vault engine, a copy from PrompTugal), `SGitPeople` (keys, cards, sealed
messages) and `SGitSecrets` (the secret format).

## What it does today

Built and proven by CI (`[[built]]` in the reality file):

- The app builds and its tests pass on the CI Mac; every green push to `dev` uploads a TestFlight build (`sgit-app.yml`).
- A vault made on this device; files over 4 MB in the engine; adding files underneath the screens.
- A picture of every screen (`sgit-app-screens.yml`).

Present in the code but not yet seen working on a device (`[[unverified]]`): the gallery of vaults, local-first vaults
with keys in iCloud Keychain, browsing, video playback, moving files, saving a folder out, the web Vault inside the app,
a vault's own app, activity log, Ask this vault (on-device model), People and the trust map, Secrets, Questions,
the Guide, sync between devices, sharing a vault, history.

Not built: anything about GitHub or AWS. There is no URL scheme, no entitlements (the file is empty) and no OAuth code
in `Apps/SGit`. The CRM app has the one OAuth sign-in in the repository (`Apps/CRM/Sources/Mail/GoogleAuth.swift`:
Google, PKCE, `ASWebAuthenticationSession`, refresh token in the Keychain, client id entered in the app), which is the
pattern to copy.

## CI state

- `sgit-app.yml`: last six runs on `dev` green, the latest on 17 November 2026 (`0684afe`).
- `ios.yml` on `dev`: green on 18 November 2026.
- Its branch filter is `dev` and `work/sgit-app*`. A branch named `work/sgit-ios-*` is **not built** by it, so this
  cell's code branches are named `work/sgit-app-<topic>` (documentation branches like this one may use `work/sgit-ios-*`).

## The branches

All seven `work/sgit-app*` branches stopped on 14 or 15 November; `dev` has moved 101 to 141 commits past them. Their
work reached `dev` as "Land sgit app at ..." commits, so what each shows as "ahead" is mostly merge history.

| Branch | Ahead / behind `dev` | Landed? |
|---|---|---|
| `work/sgit-app` | 0 / 101 | Fully landed (an ancestor of `dev`) |
| `work/sgit-app-design` | 280 / 141 | Landed. Its only file not on `dev`, `Engine/LaneCrypto.swift`, moved to `Packages/SGitPeople` |
| `work/sgit-app-land` | 161 / 141 | Landed (local-first vaults); no file of its own remains |
| `work/sgit-app-land-2` | 188 / 141 | Landed (gallery, first review round); no file of its own remains |
| `work/sgit-app-people` | 371 / 141 | Landed (People, video, Guide); no file of its own remains |
| `work/sgit-app-thumbs` | 377 / 141 | Landed (thumbnails, inbox open-vault); no file of its own remains |
| `work/sgit-app-share` | 175 / 141 | **Not landed**: the share extension, steps 1 and 2 (`Apps/SGit/Shared/SharedInbox.swift`, an App Group, a signing dry run, `scripts/release/sgit-testflight.sh`). Issue 105 is still open |

"No file of its own remains" is checked by file additions only; a content-level diff of modified files is the next
check before any branch is deleted, and no branch is deleted without Dinis's word.

## Open issues for the app

`issues/open/100` to `126` (milestone one, live server, share extension, gallery, the review round's 110 to 116,
observability, the web Vault, Apple Intelligence, questions for the owner, secrets, sync, the trust map, shared vaults,
autofill, file analysis). None is about GitHub or AWS; this cell adds them.
