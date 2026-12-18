# 060: A debrief written online, for devices without Apple Intelligence

**Status:** proposed. Asked for by the owner on 18 December 2026, in a voice note recorded on an iPad (8th
generation, no Apple Intelligence): "can we get the debrief option online ... for devices that do not have
intelligence models like this one?" Nothing of it is built. It needs the owner's decision on rule 1 before any code.

## What a device without Apple Intelligence has today

- Every recording, kept on the device, and its transcript from Apple's speech model (which does not need Apple
  Intelligence).
- No debrief. Until v0.1.192 the note said "An online option is coming"; since 18 December 2026 it says only that
  a debrief needs Apple Intelligence, because the online option is not built.
- The optional local model (issue 054, Settings, Diagnostics). It asks for 1.5 GB of free memory before it loads.
  An iPad 8 has 3 GB in all, so it will probably refuse there; never tried on a device.

## Three ways, and what each costs

1. **Claude writes it, through the Agents vault (recommended to try first).** A finished note is already saved to
   the Agents vault ("Saved to Agents"), and the Inbox already reads Claude's answers back from that vault. An agent
   session that watches the vault reads the transcript, writes `debrief.md` next to it as a signed commit, and the
   app shows it on the note marked "Written by Claude, not on this device". No server of ours (the vault server
   stores ciphertext only), no API key in the app, opt-in per vault. It breaks **rule 1, "Apple's models only"**:
   the debrief comes from a model that is not Apple's, though outside the app and through a door the person chose.
   The owner decides; the wording could become "Apple's models in the app; an agent the person chose, through a vault".
2. **Apple's larger model on Private Cloud Compute (issue 015).** Apple's own model, so rule 1 holds. Blocked on the
   entitlement and the iOS 27 SDK in CI, and, as far as is known, it needs a device that has Apple Intelligence, so
   it would not help this iPad. To be checked against Apple's documentation before relying on that.
3. **A third-party inference API called from the app.** Needs an API key in the app or a server of ours. Against
   rules 1 and 2 and the "nothing in an app may be secret" rule. Not proposed.

## What a first step for way 1 would be

- On the note: "Ask Claude for a debrief" where Apple Intelligence is missing, which writes a small request file
  into the Agents vault beside the note (the note itself is already there).
- An agent session's instructions: read requests, write `debrief.md` in the app's debrief format, commit.
- The app: when it pulls the vault, a `debrief.md` for a note it holds becomes that note's debrief, marked as written
  by Claude, never silently in place of an Apple one.
- Tests that replay a real vault commit made by an agent, not an invented one.
