# 036: States that say what to do next

**Built (untried on a device): row states say what to do or why; an untranscribed note is "Voice note, not yet transcribed"; a cut title ends with an ellipsis; Recent says the day; Settings says "as you speak" and that an interrupted note is saved once run again; the promise is on the record screen before recording; the language is named; "1 line". Not done: Diagnostics' "Machine" line (check what a device shows). Designer pass, 8 December 2026: a recording's length is "00:49" in a row, a note and the player alike; a note with no words offers "Transcribe and debrief", not "again"; a note with no debrief because the device has no Apple Intelligence says so, on its row and on the note.**

**Status:** open. From review round 1 (13 November 2026, `website/reviews/round-1/index.md`). **Owner:** the main session (`NoteRow`, `RecordView`, `SettingsView`, `DiagnosticsView`).

Finding 8, with 13 and 14. Screens `record`, `library`, `settings`, `diagnostics`, note details.

Small things that left a user without a next step or with a wrong reading:

- "Not finished" and "Transcript only" on a row explain nothing. The first needs "interrupted: open to run it
  again"; the second needs to say the note was too short to summarise, or that the model was not available.
- "Recent" on the record screen shows a time and no day: yesterday's interrupted note reads as today's.
- An interrupted note is titled "Recording", which on the record screen reads as something happening now.
- A title is the first twelve words with nothing to mark the cut, and on an iPhone a row's title is cut mid-word
  and its state wraps onto a third line.
- "Save each finished note to a vault" is silent about a note that was interrupted.
- "Every recording is kept on this device the moment it stops" on Settings; the recording screen says "as you
  speak", which is the stronger and truer sentence.
- No promise before recording: "saved as you speak" appears only once a recording has started.
- The language is "en-GB" on Settings and in the toolbar, and "English (United Kingdom)" on a note.
- "1 lines" under Transcript. "Machine arm64" on Diagnostics is not a device model on a simulator; check what a
  device shows.

Round 2: fixed in the main. Left: a Library title cut in the middle of a word where Recent cuts at a word; a time just after midnight printed "0:03" beside a length; lengths as "49.0 s" in a row and "00:49" in the player; an interrupted row with no length; "Transcribe and debrief again" and the transcript hint on a note that has no transcript; nothing while recording that says how much is saved so far.

## Left to do (from round 2; Batch D checks each in the code)

- A Library title cut mid-word, where Recent cuts at a word.
- A time just after midnight printed "0:03" beside a length.
- An interrupted row with no length.
- Nothing while recording that says how much is saved so far.
- Diagnostics' "Machine" line (arm64 on a simulator): not done.

The lengths ("00:49" everywhere) and "Transcribe and debrief" on a note with no words are marked built in the designer pass above (v0.1.152); Batch D confirms them.
