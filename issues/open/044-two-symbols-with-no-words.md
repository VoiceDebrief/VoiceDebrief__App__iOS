# 044: Two symbols with no words at the top of the first screen

**Built (untried on a device): the counter and the badge are text ("Test credit £4.85", "v0.1.x"), not labels that the bar shows as symbols; Discard is on the right while recording, the language menu hidden then; since 8 December 2026 the counter and the badge are hidden while recording too, so Discard is alone at the top.**

**Status:** open. From review round 3 (14 November 2026, `website/reviews/round-3/index.md`). **Owner:** the main session (`RecordView`, `LibraryView`, `VersionBadge`); the credit session (`CreditCounter`).

New finding 4. Screens `record`, `record.recording`, `library`. Found by all five users.

`CreditCounter` is a label "Test credit £4.85" with a test-tubes symbol; `VersionBadge` is a label with the
version and a sparkle. In the navigation bar of an iPhone only the symbols are drawn, so the first screen has
test tubes and a sparkle with no words, and nobody knew what either does. While recording, "Discard" sits
between them and the title. On the library screen they are on the other side.

The amount that three users read as paying per memo (issue 032) is gone from the picture, which is why that
finding was not repeated; so is the sentence that explained it.

To do, one of: draw the title as well as the symbol (`.labelStyle(.titleAndIcon)`, if the bar has room beside
"Discard"); or take both out of the bar and give them a line of their own under the title, where "Test credit
£4.85" and "v0.1.36" can be read; or keep only one in the bar. While recording, show neither: the only thing
at the top should be "Discard".

## Left to do

- A device check only: whether the title and symbol read in the bar, or the text placed under the title.
