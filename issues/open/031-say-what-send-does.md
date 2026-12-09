# 031: Say what Send does, on the note

**Built (untried on a device): one line in the bar saying what goes and that the developer asks first; the built-in recipient named the developer of this test build, quieter and last; your own recipients first; the bar only on a note being made or a finished one with words.**

**Status:** open. From review round 1 (13 November 2026, `website/reviews/round-1/index.md`). **Owner:** the main session (`SendBar` in `RecipientsView.swift`).

Finding 3. Every note screen. Found by the privacy user (it decided them against the app), the driver and the
user who lost a recording.

The owner asked for the send bar (issue 026: sending is the point of a memo), and it stays. What the three users
could not tell from the screen: that pressing it asks first (it does), who "The developer" is, whether the audio
goes with the words, and where it goes. The bar is also shown on a note that was interrupted and on one with no
transcript. To a person who has not chosen a recipient, the largest control on a private note sends it to a
stranger.

To do, in order of cheapness: one line under or in the bar saying it asks first and what goes ("asks first;
sends the audio and the words, encrypted to their key"); name the built-in recipient as what it is on a test
build, in lower case ("the developer of this test build"); once a person has added a recipient of their own,
put that one first. Consider not offering the built-in recipient as the primary control until it has been used
once on purpose.

Round 2: fixed in the main (the name, the quieter look, the line saying what goes and that it asks first, not shown on an interrupted note). Left: the confirmation names the key but not the server, who the developer is, or how long a sent note is kept; the bar and its small print cover about a fifth of an iPhone screen; the "Add" control is cut off at the right edge; "The developer" has a capital in the queued-send line.

## Left to do (from round 2; Batch D checks each in the code)

- The confirmation names the key but not the server, who the developer is, or how long a sent note is kept.
- The bar and its small print cover about a fifth of an iPhone screen.
- The "Add" control is cut off at the right edge of Recipients on iPhone.
- "The developer" has a capital in the queued-send line.
