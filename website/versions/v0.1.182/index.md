# What changed in v0.1.182

Released 12 December 2026. Every push to the repository's `dev` branch is a release; this page was written by CI from the notes that came with it. [Every version](../index.md) · [What is built](../../built/index.md)

SGit Vaults: the freeze on "Encrypt and send" is fixed. Since v0.1.166 the transfer dashboard's clock started again on every redraw, and the speed it recorded each second caused a redraw, so as soon as a send had parts the app went round that loop and stopped answering. The clock now has a fixed start and the speed is recorded by its own once-a-second loop. Found with a new screen test that runs a simulated send of 23 parts (no network) and fails if the dashboard stops moving. Not yet tried on a device.

Pictures of the screens are added to this page when the screens workflow has taken them for this version.
