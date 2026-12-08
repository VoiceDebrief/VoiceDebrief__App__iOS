# Brief: uploading large files from the native app (Dinis, 8 December 2026)

Given by Dinis Cruz in cl-1.ios.sgit gen 2's session (https://claude.ai/code/session_018yvwtPgHi8SagU4ign1wRv), about 17:30 UTC. Close to his words; the session transcript is the record.

## What happened (three failures)

At Black Hat EU he recorded a video of himself with another speaker: about **3 GB**. He tried to send it to an agent that is waiting for it, and could not.

1. **Chrome on iOS.** He opened the website and added the file. His phone locks quickly; when the page went to sleep and he came back, Chrome did not resume the page but went back to an empty one. The session and the upload were lost. "We don't control the environment ... we cannot have backend process, so we don't control the process."
2. **Safari on iOS.** Choosing the movie triggered iOS's conversion (transcoding) step, which for 3 GB was slow and kept hanging; eventually it came through.
3. **Then the upload.** The page showed 3 GB; he pressed upload and it crashed on the upload screen and went back to the start.

"The difference between now and last time we tried to do this is that last time we didn't have a native iOS application, and now we do, and I think that's what's going to make the whole difference."

## What he asks

- **Research** the ways a native iOS app can upload very large files, including ones that need more permissions, background processing or extra set-up; **map them by maturity** (an evolution of features), pick the best, write a **strategy**, then **code it**.
- **Maximum visibility** for the user. Speed does not matter in itself, but it should go **as fast as the network allows, or as fast as the user wants** (the user controls it): dynamic, several parts in parallel (as S3 multipart allows).
- **Bring the file in first**, then work on it locally before sending:
  - **Should it be compressed?** "3 gigabytes, for me, this has too much quality." Lower resolution (480p, 720p) is often enough.
  - Split audio and video, compress, trim, analyse, let the user select parts to send, zoom or crop to the part that matters.
  - See what Apple gives us (AVFoundation and the rest), and whether **Apple Intelligence** helps; **transcribe the audio on the device** before upload.
  - Then upload as a file, or as an artifact (the transcript route).
- **Why it matters:** a killer use case. It is S3, so cheap for us; it can be charged against the £5 credit and top-ups. File upload goes with sharing secrets and with PKI (a device key; users bringing their own public keys, maybe private keys to sign as themselves; an identity tied to the signed-in user; the Google sign-in).
- **The agent waiting** for the video is the first customer: files are a way to communicate with agents, so they should be as small as possible at the quality needed. Experiment.
- **Side work, in parallel:** an agent looking at the Google sign-in ("we're doing some really cool Google signing in, and I think that might not be very hard to add"). Also ask for a briefing on the PKI work.
- Video post-processing needs mapping too.

## Addendum (Dinis, 8 December 2026, about 17:40 UTC)

- **Transfers first, vaults later**: "let's first do this using the SG/Send file, then we'll do the vaults ... the vault also going to complicate the whole thing."
- **The one-hour limit**: is it for the whole thing, or can we upload in bits? We can ask the SG/Send team for features that help, for example uploads that take **several hours**. "It's okay if the user is limited by their own bandwidth. What's not okay is for the thing to fail and have to start again." Hence visibility: how much is done, how much is missing, and never lose any of it.
- **Variants**: upload different versions of a video at different resolutions, or subsets (the first couple of minutes, a selected part).
- **The competitive advantage**: survive network changes, crashes, start, stop, start, resume; the integrity of the files is sacrosanct; never lose an upload, however long it takes and however the speed changes.
- **Network policy**: wait for Wi-Fi and then use all of it; on 4G (if the user chooses) start slow.
- **Parts on screen**: how many parts uploaded, how many missing; capture stats to show, **including all the hashes**.

## Second addendum (Dinis, 8 December 2026, about 17:50 UTC)

- **Encryption is mandatory**: uploading data that is not encrypted is forbidden; every byte that reaches a server is always encrypted. Encryption is a small part of the time, and it runs in parallel with the upload (encrypt bytes as they are read; do not finish encrypting before uploading).
- **Find the limits of what exists now**: try 50 MB, 500 MB, 1 GB with the current server.
- **Level-3 visibility in phase one**: "almost a mini dashboard that shows me all of this happening", so that (a) we understand it, (b) whoever debugs it can see, and (c) we develop it effectively.
- **Google sign-in is not the focus.** What would be good is signing files with it: a package of a file plus its signature, maybe a zip. **Another agent (a developer) does that**, not the one doing large-file upload. Do not work on the Google code here.

## Third addendum (Dinis, on the phone, 8 December 2026, 19:35 to 19:42 UTC, build 0.1.150 (184))

- POC 1 worked (see README findings). POC 2 on a slow 5G link: create took 8.2 s, the small part 3 went in 2.5 s, then the two 10 MB parts showed no progress for minutes; after switching away from the app and back it looked stuck at 2%; Stop and try again stuck the same way, the log stopping at part 3.
- **Make the logs usable**: the top scrolls away, so it is hard to see what is going on.
- **A bandwidth tester** with several options, visual, "really cool tool to understand": known file sizes, upload and download tests, and where the time goes (handshake, upload, download). Ask a designer to help.

## Fourth addendum (Dinis, 8 December 2026, about 20:35 UTC)

- Work on the upload and download speed check (M-Lab, opt-in with the note) and the next POCs.
- For media files: see the file (a player), select a part of it to send (a basic trim, "it doesn't need to be too complicated"), and split the file into pieces.
