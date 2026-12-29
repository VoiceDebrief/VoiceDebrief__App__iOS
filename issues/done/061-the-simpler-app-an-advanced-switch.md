# 061: the simpler app, an Advanced switch

**Idea status:** built-untried. Not tried on a device.

Built, not tried on a device; see `website/built/index.md`. A switch in Settings, "Show advanced features", hides the developer-facing parts of
VoiceDebrief. It hides and never deletes. It replaces the earlier choice to show every feature.

## Decided

- Claude (developer) is hidden when the switch is off: the Talk to Claude button, the contact, the note menu item.
- Play and Credit are hidden when it is off.
- New installs start with it off. Existing installs (the welcome sheet was dismissed, or there are notes)
  start with it on, so an update takes nothing away. A saved contact or a vault folder on the device counts
  too. Decided once, at the first launch of the new version.

## Always visible

Home, Library, Contacts, Vaults, Guide, Identity, Your words, Settings, More. In Settings: language, debriefs
online, library and vault saving, Identity, Recipients, Your words, Activity log and Share logs, Version.

## Hidden when off

- Tabs: Play, Credit, Your activity (its Settings row stays), Lab, What this build does.
- Inbox, Agents, messages to and from Claude, and Claude's cards on iPad, unless in use. In use means an
  agents vault has been chosen, or a note has been sent or is waiting to go to Claude.
- Settings: Credit, Lab, What this build does, every step the vault engine took. Diagnostics too, unless
  files of the local model are on the device, because that is where it is deleted.
- The test credit counter, Tune this screen, the vault engine's counters.
- Home's tiles and iPhone's More list follow the same rule.

## Must hold

- A recording in progress finishes as it was started, including a send to Claude, and its Talk button stays.
- Waiting and retrying sends complete. Notes keep their "Sent to" line.
- Switching off clears a chosen Claude contact, unless a recording is running.
- Switching off does not withdraw a vault already given to Claude, and the footer does not suggest it does.
- With the switch off, the picture sheet preselects only a person chosen on Home. Otherwise nobody is chosen,
  even with one contact, and Send waits until someone is. With the switch on it behaves as before
  (until 29 December 2026: since then nobody is chosen with the switch on either).
- The Lab's "Open a section" action refuses hidden parts. Guide and Help buttons that lead to a hidden part
  say to turn on advanced features in Settings.
- Help answers and the welcome page do not mention hidden parts as if they were on screen.
