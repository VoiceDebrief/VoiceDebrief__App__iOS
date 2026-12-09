# What changed in v0.1.161

Released 9 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

The local model test, tightened: it always downloads the same files (one Hugging Face commit, with the weights and tokenizer checked against hashes written into the app, and every smaller file checked too), checks free memory again before every part, cannot be deleted while it is writing, keeps the screen on while it writes, stops as soon as the app leaves the screen (locked, another app, a call) instead of risking a crash, and never runs while you record: it waits for the recording to end, then carries on. On a device without Apple Intelligence the Record screen and a note now offer the optional local model instead of saying "no debriefs". On the Record screen, a note sent to Claude that has waited over an hour says "Sent 11 days ago, no answer yet" instead of counting "Waiting 16772m 16s" (issue 054).

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
