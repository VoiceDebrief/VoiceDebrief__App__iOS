# 058: The chosen addressee is remembered across launches, so tomorrow's note may go to yesterday's contact

**Built (untried on a device), 9 December 2026:** the option chosen is to reset after one recording and at launch. A contact chosen on Record is used for one recording (a discarded one does not count; a note a call cut off does, and is sent from the note), then the choice goes back to "Just me"; every launch starts with "Just me"; a Talk to Claude recording leaves a choice made on Record alone (`RootView`, `AddresseeChoice`).

**Status:** open until checked on a device.
From the Reviewer's audit of 9 December 2026 (audit L8). **Owner:** Joey (the product choice); then the main session
(`RecordView`, `RootView`).

`vd.addressee` (`RecordView.swift:82`) is kept in `@AppStorage`, and the Lab's "record for X" sets it permanently
(`RootView.swift:160`). A note recorded the next day goes to X unless the chip is changed. The record screen does say
who the note goes to, so this is not hidden, but it is easy to miss.

Options, for Joey to choose one:

1. Reset to "Just me" on each launch.
2. Reset after one send.
3. Keep it, but make the Lab's choice apply to that one recording only.

Done when: Joey has chosen one, and the choice is built and noted in `website/built/index.md`.
