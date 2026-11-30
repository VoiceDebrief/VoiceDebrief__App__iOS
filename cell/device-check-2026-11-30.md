# Device check, 30 November 2026, 18:29 UTC

Two screenshots of the home screen sent by Dinis from his iPhone (TestFlight build; the version is not on the screen).
The pictures are not committed: they show the names of his own vaults.

## What they show

- **Vaults on this device:** four vaults listed, each "Shared: you can add and change". Two are named as made on another
  device (a laptop), so adding a vault you were sent works on a device with real vaults, not samples.
- **Sections** in this order: Secrets, People, Who you trust, Questions for you, Guide and what is new; then Gallery and
  Settings; then Add a vault you were sent, Create a vault. A settings gear sits top right as well.
- The screen renders as designed: the section pictures, the short lines, the explanatory footers.

## What it proves, and what it does not

- Seen on a device: the home screen, the list of vaults on the device, and that shared vaults made elsewhere were added.
  This supports moving "Vaults on the device" towards built in `website/sgit-app/built/index.md`, once the version is known.
- Not shown: opening a vault, adding files, sync, Secrets, People, the Gallery. Each still needs its own look.

## For the sign-in work

GitHub and AWS fit as one new section, **Sign-ins** (or "Accounts"), in the second group beside Gallery and Settings:
what is held, its expiry, sign out; and from there the AWS wallet (design 12). For cl-1.design.

## Small things noticed

- Two ways to Settings (the gear and the row). Fine, or drop one.
- The footer paragraphs are long for a phone; one line each would read faster.

## Second look, 18:34 to 18:37 UTC

- **The build:** SGit Vaults 0.1.147 (164), released 18 November 2026, TestFlight, 78 days left.
- **A shared vault on the server opened natively:** "Everything here is on dev.send.sgraph.ai. Checked just now." Three
  folders with counts and sizes; 136 files, 1.30 GB in all, including two videos of 1.15 GB. Large files work end to end.
- **A folder of photos:** the grid with each photo's picture, name and size, and the cloud mark for files not yet on the
  device. One `.mov` showed the plain video placeholder, not a frame: video thumbnails are still to do (as the last
  session said).
- **The web Vault inside the app:** two vaults' own pages rendered, Read-only, with App and Files to switch. Both are
  web apps kept in vaults, opened first as the vault's own app.

Marked built on this evidence in `website/sgit-app/built/index.md`: Vaults on the device, Browsing, The web Vault inside
the app, A vault's own app first. Still unverified: adding files from the phone, sharing, sync, Secrets, People, the
Gallery, history, video playback.
