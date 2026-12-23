# Open a note: listen, send, save

A note opens with its title, where it is kept and its debrief, then the recording and the transcript in paragraphs. Share and the three dots menu are at the top. The pictures here show an earlier layout.

[Every guide](../index.md) · [Ideas and where they stand](../../ideas/index.md)

## 1. The top of a finished note.

A note opens on its one-sentence summary, then what has happened to it. This is the screen to check that a note was kept, sent or saved, and to listen to it again.

![The top of a finished note. Numbered arrows mark the parts described below.](../img/note-1.jpg)

1. The note in one sentence, from its debrief.
2. What happened to it: kept on this device, sent to whom and when, saved to which vault.
3. Play the recording. Tapping a phrase of the transcript plays from that moment.
4. Share or save the recording, for example to Files. It leaves the device unencrypted.
5. Send it: one button per recipient, encrypted to their key on this device.

## 2. The end of the same note.

The things you do less often are now in the three dots menu at the top: the clean-text experiment, saving to a vault, running the note again in another language, and deleting it.

![The end of the same note. Numbered arrows mark the parts described below.](../img/note-2.jpg)

1. Write a clean text: an experiment that rewrites the note as full sentences, using your own words from Settings.
2. Which vault to save into.
3. Save this note to the vault, encrypted, as one signed commit. Finished notes are saved on their own unless that is switched off in Settings.
4. Transcribe and debrief again, in the language chosen now.
5. Delete the note from this device. It asks first.

## Where this stands

- Play a recording, and show how long an interrupted one is: **Built, untried**. Done in the code, and the issue says: "Built (untried on a device): a player on every note with audio, length and size shown, a transcript line plays from its moment. Status: open. From review round..."
- The gist first on a note: **Built, untried**. Done in the code, and the issue says: "Built (untried on a device): the one sentence is the heading with the date beneath; it is not repeated at the end; the clean text section is below the..."
- A copy off the phone that anyone can make: **Built, untried**. The issue says: "Built (untried on a device): "Share or save the recording" on every note with audio, through the share sheet (Save to Files, AirDrop, any app); the footer says..."
- A send that can be seen, stopped and not lost: **Built, untried**. The issue says: "Built (untried on a device): pendingSend and sendProblem kept on the note on disk; waiting sends resumed at launch and when the note is ready; Do not send on..."
- Finishing saves to the vault; discarding is the awkward path: **In progress**. The issue says: "Built (untried on a device): the control that ends a recording is green with a tick and says the note is kept; Discard is a small red word at the top of the..."

*Pictures: VoiceDebrief: iPhone, light, from screens.yml run 43606968488 on work/sherpa at 0f2e6f8 (the same tree as dev, v0.1.74, 14 November 2026), after the design session's restyle.*
